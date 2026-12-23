-- Enum types and small helpers shared by later migrations.

create type public.gender as enum ('woman', 'man', 'nonbinary');
create type public.onboarding_state as enum (
  'new', 'phone_verified', 'id_verified', 'interview_done', 'profile_submitted',
  'approved', 'rejected', 'active', 'paused', 'banned', 'deleted');
create type public.verification_status as enum ('pending', 'passed', 'failed', 'expired');
create type public.moderation_status as enum ('pending', 'approved', 'rejected');
create type public.importance as enum ('must', 'nice', 'none');
create type public.intent as enum ('serious', 'marriage_1_2y', 'marriage_open', 'not_sure');
create type public.intro_status as enum (
  'proposed', 'approved', 'held', 'sent', 'mutual', 'closed', 'expired', 'cancelled');
create type public.response_kind as enum ('yes', 'pass');
create type public.yes_target as enum ('profile', 'photo', 'prompt');
create type public.pass_reason as enum (
  'values', 'distance', 'attraction', 'timing', 'other', 'prefer_not');
create type public.date_status as enum (
  'pending_slot', 'pending_payment', 'booked', 'cancelled', 'completed', 'no_show');
create type public.payment_status as enum (
  'created', 'authorized', 'captured', 'failed', 'refunded', 'partially_refunded');
create type public.report_status as enum ('open', 'in_review', 'actioned', 'dismissed');
create type public.report_priority as enum ('p0', 'p1', 'p2');
create type public.staff_role as enum ('owner', 'reviewer', 'safety', 'support', 'analyst');
create type public.partner_kind as enum (
  'event_host', 'run_club', 'matchmaker', 'cafe', 'community');
create type public.data_request_kind as enum ('export', 'delete');
create type public.notif_channel as enum ('push', 'sms', 'email', 'in_app');

create function public.set_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- URL-safe base64. Used wherever a token ends up in a link or a QR code.
create function public.random_token(p_bytes int) returns text
language sql volatile set search_path = '' as $$
  select translate(encode(extensions.gen_random_bytes(p_bytes), 'base64'), '+/=', '-_');
$$;

-- Human-typed codes: no 0/O, 1/I/L. Rejection sampling keeps characters uniform.
create function public.random_code(p_length int) returns text
language plpgsql volatile set search_path = '' as $$
declare
  alphabet constant text := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';  -- 31 characters
  result text := '';
  b int;
begin
  while length(result) < p_length loop
    b := get_byte(extensions.gen_random_bytes(1), 0);
    if b < 248 then  -- 248 = 31 * 8
      result := result || substr(alphabet, (b % 31) + 1, 1);
    end if;
  end loop;
  return result;
end $$;
