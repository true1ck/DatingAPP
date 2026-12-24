-- "Never write down an Aadhaar or any other whole ID number" was only checked in
-- the last-four box. These triggers hold it for every text typed on an identity
-- check, whichever function writes it.

create function public.holds_id_number(p_text text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(
    -- Aadhaar as it is printed, or any run of twelve digits or more. A number
    -- that starts with + is a phone number.
    p_text ~ '(^|[^+0-9])([0-9]{4}[ -]?[0-9]{4}[ -]?[0-9]{4}($|[^0-9])|[0-9]{12,})'
    -- PAN.
    or p_text ~* '(^|[^a-z])[a-z]{5}[0-9]{4}[a-z]($|[^a-z0-9])'
    -- Passport, voter ID, driving licence.
    or p_text ~* '(^|[^a-z])([a-z][0-9]{7}|[a-z]{3}[0-9]{7}|[a-z]{2}[0-9]{2}[ -]?[0-9]{11})($|[^0-9])',
    false);
$$;

update public.private_details set legal_name = null where legal_name ~ '[[:digit:]]';
update public.verifications set review_note = '[note removed: it held an ID number]'
where public.holds_id_number(review_note);
update public.verifications set call_note = '[note removed: it held an ID number]'
where public.holds_id_number(call_note);

create function public.private_details_name_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.legal_name ~ '[[:digit:]]' then
    -- A person typing is told; a provider's result is kept without the name.
    if auth.uid() is not null then
      raise exception using errcode = 'P0001', message = 'name_digits',
        detail = 'A name has no digits. Never write an ID number there.';
    end if;
    new.legal_name := null;
  end if;
  return new;
end $$;
create trigger private_details_name_guard
  before insert or update of legal_name on public.private_details
  for each row execute function public.private_details_name_guard();

create function public.verifications_note_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if (new.review_note is distinct from old.review_note
        and public.holds_id_number(new.review_note))
     or (new.call_note is distinct from old.call_note
        and public.holds_id_number(new.call_note)) then
    raise exception using errcode = 'P0001', message = 'id_number',
      detail = 'That looks like a whole ID number. Leave it out.';
  end if;
  return new;
end $$;
create trigger verifications_note_guard
  before update of review_note, call_note on public.verifications
  for each row execute function public.verifications_note_guard();
