-- Where each place on the waiting list came from.
begin;
select no_plan();

create temp table t (name text primary key, id uuid);
insert into t values
  ('tag', tests.create_member('919800009441', 'phone_verified', 'man', null)),
  ('partner', tests.create_member('919800009442', 'phone_verified', 'man', null)),
  ('plain', tests.create_member('919800009443', 'phone_verified', 'man', null)),
  ('later', tests.create_member('919800009444', 'phone_verified', 'man', null)),
  ('junk', tests.create_member('919800009445', 'phone_verified', 'man', null));
create function pg_temp.t(p text) returns uuid language sql as
  'select id from t where name = p';
update public.cities set is_open = false where code = 'pnq';
insert into public.partners (id, name, kind, city_code, contact_email)
values ('00000000-0000-4000-8000-000000000944', 'Blue Kettle', 'cafe', 'pnq',
        'blue@example.test');
insert into public.partner_codes (code, partner_id)
values ('KETTLE', '00000000-0000-4000-8000-000000000944');

select tests.authenticate(pg_temp.t('tag'));
select public.join_waitlist('pnq', 'man', ' Insta-Asha ', 'kettle');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('partner'));
select public.join_waitlist('pnq', 'man', null, 'ket-tle');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('plain'));
select public.join_waitlist('pnq', 'man');
select tests.as_postgres();
select tests.authenticate(pg_temp.t('junk'));
select public.join_waitlist('pnq', 'man', 'partner:KETTLE is <b>here</b>', 'NOSUCHCODE');
select tests.as_postgres();

create function pg_temp.source(p text) returns text language sql as $$
  select w.source from public.waitlist w
  join public.private_details d on d.phone_e164 = w.phone_e164
  where d.user_id = pg_temp.t(p);
$$;
select is(pg_temp.source('tag'), 'insta-asha', 'the link''s tag, tidied');
select is(pg_temp.source('partner'), 'partner:KETTLE', 'else the partner code');
select is(pg_temp.source('plain'), 'organic', 'else nothing in particular');
select is(pg_temp.source('junk'), 'organic', 'anything else is not kept');

-- Someone waiting who is given a code later, and whose city then opens to it.
update public.cities set is_open = true where code = 'blr';
insert into public.invites (code, inviter_id)
values ('INVITE944', tests.create_member('919800009446', 'active', 'woman', 'blr'));
update public.cities set max_male_share = 0 where code = 'blr';
select tests.authenticate(pg_temp.t('later'));
select public.join_waitlist('blr', 'man');
select is(public.redeem_code('INVITE944') ->> 'kind', 'invite', 'they use an invite');
select tests.as_postgres();
select is(pg_temp.source('later'), 'invite', 'which then says where they came from');

-- A partner's code, used, names the partner to the app.
update public.partners set city_code = 'blr'
where id = '00000000-0000-4000-8000-000000000944';
select tests.authenticate(tests.create_member('919800009447', 'phone_verified', 'man', null));
select is(public.redeem_code('KETTLE') ->> 'partner_id',
  '00000000-0000-4000-8000-000000000944', 'a partner code answers with its partner');
select tests.as_postgres();

select tests.create_staff('owner@944.test', 'owner') as owner \gset
select tests.authenticate(:'owner');
create temp table list as select public.admin_waitlist('pnq') as data;
select is((select string_agg(s ->> 'source' || '=' || (s ->> 'joined'), ' ' order by s ->> 'source')
           from list, jsonb_array_elements(data -> 'sources') s),
  'insta-asha=1 organic=2 partner:KETTLE=1', 'staff see how many came from where');
select is((select s ->> 'partner' from list, jsonb_array_elements(data -> 'sources') s
           where s ->> 'source' = 'partner:KETTLE'), 'Blue Kettle', 'naming the partner');
select is((select w ->> 'partner' from list, jsonb_array_elements(data -> 'waiting') w
           where w ->> 'source' = 'partner:KETTLE'), 'Blue Kettle', 'on their line too');

select * from finish();
rollback;
