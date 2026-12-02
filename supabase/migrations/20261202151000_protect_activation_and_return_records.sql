create or replace function public.protect_profile_fields()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin()
     and current_setting('borrowit.internal_profile_update', true) is distinct from 'true' then
    new.role := old.role;
    new.is_restricted := old.is_restricted;
    new.restriction_until := old.restriction_until;
    new.late_return_count := old.late_return_count;
    new.is_activated := old.is_activated;
    new.activation_status := old.activation_status;
    new.activated_at := old.activated_at;
    new.activated_by := old.activated_by;
    new.rejection_reason := old.rejection_reason;
  end if;
  return new;
end;
$$;

create or replace function public.prevent_borrowing_from_restricted_profile()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_restricted boolean;
  v_until timestamptz;
begin
  select is_restricted, restriction_until
  into v_restricted, v_until
  from public.profiles
  where id = new.borrower_id;

  if v_restricted and (v_until is null or v_until > now()) then
    raise exception 'Your account is restricted until %', v_until;
  end if;

  if v_restricted and v_until <= now() then
    perform set_config('borrowit.internal_profile_update', 'true', true);
    update public.profiles
    set is_restricted = false,
        restriction_until = null,
        updated_at = now()
    where id = new.borrower_id;
  end if;
  return new;
end;
$$;

drop policy if exists "borrowers_can_record_their_own_returns" on public.return_record;
revoke insert, update, delete on public.return_record from anon, authenticated;
