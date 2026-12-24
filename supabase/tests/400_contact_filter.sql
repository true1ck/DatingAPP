-- What counts as a contact detail, what is ordinary writing, and naming it.
begin;
select no_plan();

select is(public.contact_detail_in(said), null, 'ordinary writing: ' || said)
from unnest(array[
  'Tasting from 18.30 - 20.30. Come hungry.',
  'Open 10.00-22.00',
  'Doors 6.30pm – 9.30pm, 7:00 pm to 9:00 pm',
  'First one on 27.12.2026',
  'From 27.12.2026 - 03.01.2027, 18.30 to 20.30',
  '2026-12-27 is the first',
  'Running since 2019 - 2023',
  'Entry ₹1500 - 2000, or Rs. 2000-3000 with dinner',
  'Phones away please, no Instagram stories.',
  'I quit Instagram last year',
  'Meet at the side gate.In case of rain come inside.',
  'Please be on time.Me and my team will be there.',
  'B.Com, then work. I wake at 5 a.m.in winter.',
  'See you @ the gate @7pm',
  '5 km, 10 km and 2 dogs: 12 people at most'
]) said;

select is(public.contact_detail_in(said), words, 'found in: ' || said)
from (values
  ('Call me on 98765 43210 any evening', '98765 43210'),
  ('+91 98765-43210', '91 98765-43210'),
  ('98.76.54.32.10', '98.76.54.32.10'),
  ('Rs 98765 43210', '98765 43210'),
  ('Ping 9876543210', '9876543210'),
  ('Write to asha.rao@example.com please', 'asha.rao@example.com'),
  ('pay asha@okbank', 'asha@okbank'),
  ('My pictures are at www.example.in/asha', 'www.example.in/asha'),
  ('see https://example.org/a now', 'https://example.org/a'),
  ('asha.example.in', 'asha.example.in'),
  ('Book at Example.COM today', 'Example.COM'),
  ('join t.me/sundayrun', 't.me/sundayrun'),
  ('at instagram.com/x', 'instagram.com/x'),
  ('Find me at @asha_runs for more', '@asha_runs'),
  ('Easier to find me on insta honestly', 'me on insta'),
  ('Message me on whatsapp', 'me on whatsapp'),
  ('I''m on Telegram', 'I''m on Telegram'),
  ('my insta is where I live', 'my insta'),
  ('insta: asharao', 'insta: asharao'),
  ('insta asha_runs', 'insta asha_runs'),
  ('add me on snap', 'me on snap'),
  ('WhatsApp me', 'WhatsApp me')
) f(said, words);

select ok(public.has_contact_details('98765 43210') and not public.has_contact_details('18.30 - 20.30'),
  'has_contact_details asks the same question');
select ok(not public.has_contact_details(null), 'nothing holds nothing');

-- A member is told which words.
select set_config('t.asha', tests.create_member('919800004001', 'approved')::text, true);
select tests.authenticate(current_setting('t.asha')::uuid);
select throws_ok(format($$ select public.save_prompt(0::smallint, %L, 'Call me on 98765 43210') $$,
    (select id from public.prompts order by sort limit 1)),
  'P0001', 'contains_contact_details', 'a number is refused in a prompt');
select throws_ok($$ update public.profiles set job_title = 'dm @asha_runs' $$,
  'P0001', 'contains_contact_details', 'and in the profile text');

create function pg_temp.detail(p_sql text) returns text language plpgsql as $$
declare v_detail text;
begin
  execute p_sql;
  return null;
exception when sqlstate 'P0001' then
  get stacked diagnostics v_detail = pg_exception_detail;
  return v_detail;
end $$;

select is(pg_temp.detail($$ update public.profiles set job_title = 'dm @asha_runs' $$),
  'Leave out phone numbers, handles and links. Take out "@asha_runs".',
  'with the words to take out');

select * from finish();
rollback;
