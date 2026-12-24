-- A first name is what a match reads and a reviewer compares with an ID:
-- digits, emoji and symbols are not one. Its own trigger, so that the checks on
-- what else a profile says are left as they are.
create function public.is_name(p_text text) returns boolean
language sql immutable set search_path = '' as $$
  select p_text ~ '[[:alpha:]]'
     and p_text !~ '[[:digit:]]'
     -- Punctuation a name has no use for. Spaces, full stops, hyphens and
     -- apostrophes are left alone.
     and p_text !~ '[]!"#$%&()*+,/:;<=>?@[^_`{|}~\\]'
     -- Emoji and other signs. The joiners some Indian scripts need stay.
     and p_text !~ '[\u00A9\u00AE\u2122\u20E3\u2190-\u2BFF\uFE0F\U0001F000-\U0001FAFF]';
$$;

create function public.profiles_name_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- The member's own change; what is there already is left as it is.
  if auth.uid() = new.id and new.first_name is distinct from old.first_name
     and coalesce(new.first_name, '') <> '' and not public.is_name(new.first_name) then
    raise exception using errcode = 'P0001', message = 'invalid_name',
      detail = 'Use letters for your first name, without numbers or emoji.';
  end if;
  return new;
end $$;
create trigger profiles_name_guard before update of first_name on public.profiles
  for each row execute function public.profiles_name_guard();
