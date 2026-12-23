-- What one member may see of another: only through an introduction, never when
-- blocked, banned or deleted.

create function public.can_see_profile(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
      select 1
      from public.introductions i
      join public.profiles p on p.id = target
      where i.status in ('sent', 'mutual', 'closed')
        and ((i.a_id = auth.uid() and i.b_id = target)
             or (i.b_id = auth.uid() and i.a_id = target))
        and p.deleted_at is null
        and p.onboarding_state not in ('banned', 'deleted'))
    and not exists (
      select 1 from public.blocks b
      where (b.blocker_id = auth.uid() and b.blocked_id = target)
         or (b.blocker_id = target and b.blocked_id = auth.uid()));
$$;
grant execute on function public.can_see_profile(uuid) to authenticated;

-- Photos add two rules on top: "private photos" members unlock only for people
-- they have said yes to, and the city may hide all photos until a mutual yes.
create function public.can_see_photos(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.can_see_profile(target)
    and exists (
      select 1
      from public.introductions i
      join public.profiles p on p.id = target
      where ((i.a_id = auth.uid() and i.b_id = target)
             or (i.b_id = auth.uid() and i.a_id = target))
        and i.status in ('sent', 'mutual', 'closed')
        and (i.status = 'mutual' or not public.flag('photos_hidden_until_mutual', i.city_code))
        and (not p.private_photos
             or i.status = 'mutual'
             or exists (select 1 from public.intro_responses r
                        where r.intro_id = i.id and r.user_id = target and r.kind = 'yes')));
$$;
grant execute on function public.can_see_photos(uuid) to authenticated;

-- Other members are read through this view, never the table. It runs with the
-- owner's rights on purpose; the where clause is the access check.
create view public.public_profiles with (security_barrier = true) as
  select p.id, p.first_name,
         date_part('year', age(p.birth_date))::int as age,
         a.name as area, p.intent, p.job_title, p.company, p.education, p.height_cm,
         p.languages, p.religion, p.diet, p.smoking, p.drinking, p.wants_children,
         p.private_photos,
         (p.onboarding_state in ('active', 'paused')) as verified
  from public.profiles p
  left join public.areas a on a.id = p.area_id
  where p.deleted_at is null
    and (p.id = auth.uid() or public.can_see_profile(p.id));
grant select on public.public_profiles to authenticated;

create policy photos_seen_read on public.photos for select to authenticated
  using (moderation = 'approved' and public.can_see_photos(user_id));

create policy profile_prompts_seen_read on public.profile_prompts for select to authenticated
  using (moderation = 'approved' and public.can_see_profile(user_id));
