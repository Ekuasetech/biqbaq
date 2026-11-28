-- Someone's first sign-in opens their account page at Apply for a role (owner's request,
-- 2026-11-28, Q-75). This records when that happened, so it happens once per account,
-- whatever device they use. Later sign-ins go where they did before.

alter table public.profiles add column first_signed_in_at timestamptz;

-- Accounts made before this change have already signed in, so nothing changes for them.
update public.profiles set first_signed_in_at = coalesce(created_at, now()) where first_signed_in_at is null;

-- True only the first time it is called for the signed-in person. People cannot set the
-- column themselves: their own profile updates are limited to name, language and theme.
create function public.claim_first_sign_in()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles set first_signed_in_at = now()
  where id = auth.uid() and first_signed_in_at is null and status = 'active';
  return found;
end;
$$;

revoke execute on function public.claim_first_sign_in() from public, anon;
grant execute on function public.claim_first_sign_in() to authenticated;
