-- Auth refuses a banned account before it looks at the code, so a wrong code
-- would be answered differently for such a number than for one with no account.
-- auth-verify asks this to answer both alike (and still to tell the owner of
-- the number, who can type the code they were sent).

create function public.sign_in_code_matches(p_phone text, p_code text) returns boolean
language sql stable security definer set search_path = '' as $$
  -- Auth keeps a phone code as the SHA-224 of the number's digits and the code.
  with wanted as (
    select encode(sha224(convert_to(p_phone || p_code, 'utf8')), 'hex') as hash)
  select exists (select 1 from auth.one_time_tokens t, wanted w
                 where t.relates_to = p_phone and t.token_hash = w.hash)
      or exists (select 1 from auth.users u, wanted w
                 where u.phone = p_phone and u.confirmation_token = w.hash);
$$;
grant execute on function public.sign_in_code_matches(text, text) to service_role;
