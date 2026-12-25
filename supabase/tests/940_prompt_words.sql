-- The listed words are looked for in prompt answers too.
begin;
select no_plan();

select set_config('t.asha', tests.create_member('919800009401', 'approved')::text, true);
select set_config('t.p', (select id from public.prompts order by sort limit 1), true);
select set_config('t.q', (select id from public.prompts order by sort offset 1 limit 1), true);
select tests.authenticate(current_setting('t.asha')::uuid);

select throws_ok(
  format($$ select public.save_prompt(0::smallint, %L, 'Not looking for a Hookup here') $$,
    current_setting('t.p')),
  'P0001', 'contains_blocked_words', 'a listed word is refused in a prompt');
select throws_like(
  format($$ select public.save_prompt(0::smallint, %L, 'Not looking for a Hookup here') $$,
    current_setting('t.p')),
  '%contains_blocked_words%', 'whatever the case it is written in');
do $$
declare v_detail text;
begin
  begin
    perform public.save_prompt(0::smallint, current_setting('t.p'), 'Very sexy Sundays at home');
  exception when sqlstate 'P0001' then
    get stacked diagnostics v_detail = pg_exception_detail;
    perform set_config('t.detail', v_detail, true);
  end;
end $$;
select is(current_setting('t.detail'), 'Please put that another way. Take out "sexy".',
  'and the answer names the word, so it can be put right');
select lives_ok(
  format($$ select public.save_prompt(0::smallint, %L, 'Essex, sextants and Sussex walks') $$,
    current_setting('t.p')),
  'a word inside another word is not one of them');

-- An answer from before the word was listed stays, and can be saved again.
select tests.as_postgres();
update public.app_config set value = value || '["kettle"]'::jsonb
where key = 'note_review_terms';
select tests.authenticate(current_setting('t.asha')::uuid);
select lives_ok(
  format($$ select public.save_prompt(1::smallint, %L, 'I like a good cup of tea') $$,
    current_setting('t.q')),
  'ordinary words pass');
select tests.as_postgres();
update public.profile_prompts set answer = 'The kettle is always on'
where user_id = current_setting('t.asha')::uuid and position = 1;
select tests.authenticate(current_setting('t.asha')::uuid);
select lives_ok(
  format($$ select public.save_prompt(1::smallint, %L, 'The kettle is always on') $$,
    current_setting('t.q')),
  'an unchanged answer is left alone');
select throws_ok(
  format($$ select public.save_prompt(1::smallint, %L, 'The kettle is always off') $$,
    current_setting('t.q')),
  'P0001', 'contains_blocked_words', 'a changed one is read again');

select * from finish();
rollback;
