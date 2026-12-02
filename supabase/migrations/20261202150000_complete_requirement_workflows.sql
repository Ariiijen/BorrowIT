alter table public.borrowing_requests
  add column if not exists due_at timestamptz,
  add column if not exists due_soon_notified_at timestamptz,
  add column if not exists overdue_notified_at timestamptz;

create or replace function public.rental_day_deadline(p_date date)
returns timestamptz
language sql
immutable
set search_path = public
as $$
  select ((p_date + 1)::timestamp at time zone 'Asia/Manila') - interval '1 microsecond';
$$;

update public.borrowing_requests
set due_at = public.rental_day_deadline(end_date),
    due_date = public.rental_day_deadline(end_date)
where status = 'Borrowed'
  and due_at is null;

create index if not exists borrowing_requests_equipment_period_idx
  on public.borrowing_requests (equipment_id, start_date, end_date)
  where status in ('Pending', 'Borrowed');

create index if not exists late_return_flags_borrower_period_idx
  on public.late_return_flags (borrower_id, flagged_at desc);

create unique index if not exists late_return_flags_request_unique_idx
  on public.late_return_flags (borrowing_request_id)
  where borrowing_request_id is not null;

create unique index if not exists rental_extensions_one_pending_per_request_idx
  on public.rental_extensions (borrowing_request_id)
  where status = 'Pending';

create or replace function public.prevent_double_booking()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_equipment public.equipment%rowtype;
  v_reserved integer;
begin
  if new.status not in ('Pending', 'Borrowed') then
    return new;
  end if;

  select * into v_equipment
  from public.equipment
  where id = new.equipment_id
  for update;
  if v_equipment.id is null then raise exception 'Equipment not found'; end if;

  select count(*) into v_reserved
  from public.borrowing_requests br
  where br.equipment_id = new.equipment_id
    and br.id is distinct from new.id
    and (
      br.status = 'Borrowed'
      or (
        br.status = 'Pending'
        and (
          tg_op = 'INSERT'
          or old.status is distinct from 'Pending'
          or br.requested_at < new.requested_at
        )
      )
    )
    and (
      (br.start_date <= new.end_date and br.end_date >= new.start_date)
      or (
        br.status = 'Borrowed'
        and br.returned_at is null
        and br.end_date < new.start_date
      )
    );

  if v_reserved >= v_equipment.total_stock then
    raise exception 'No units are available for the selected dates';
  end if;
  return new;
end;
$$;

grant select on public.late_return_flags to authenticated;

drop policy if exists "late_flags_visible_to_owner_or_admin" on public.late_return_flags;
create policy "late_flags_visible_to_owner_or_admin"
  on public.late_return_flags
  for select
  to anon, authenticated
  using (borrower_id = public.firebase_uid() or public.is_admin());

create or replace function public.get_equipment_availability(
  p_equipment_id uuid,
  p_start_date date,
  p_end_date date
)
returns integer
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_equipment public.equipment%rowtype;
  v_reserved integer;
begin
  if public.firebase_uid() is null then
    raise exception 'Authentication required';
  end if;
  if p_start_date is null or p_end_date is null or p_end_date < p_start_date then
    raise exception 'Choose a valid borrowing period';
  end if;

  select * into v_equipment
  from public.equipment
  where id = p_equipment_id;
  if v_equipment.id is null then
    raise exception 'Equipment not found';
  end if;
  if v_equipment.review_status <> 'Approved' then
    return 0;
  end if;

  select count(*) into v_reserved
  from public.borrowing_requests br
  where br.equipment_id = p_equipment_id
    and br.status in ('Pending', 'Borrowed')
    and (
      (br.start_date <= p_end_date and br.end_date >= p_start_date)
      or (
        br.status = 'Borrowed'
        and br.returned_at is null
        and br.end_date < p_start_date
      )
    );

  return greatest(v_equipment.total_stock - v_reserved, 0);
end;
$$;

revoke all on function public.get_equipment_availability(uuid, date, date) from public;
grant execute on function public.get_equipment_availability(uuid, date, date) to anon, authenticated;

create or replace function public.create_borrow_request(
  p_equipment_id uuid,
  p_start_date date,
  p_end_date date,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_equipment public.equipment%rowtype;
  v_uid text := public.firebase_uid();
  v_request_id uuid;
  v_reserved integer;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;
  if p_start_date is null or p_end_date is null
     or p_start_date < (now() at time zone 'Asia/Manila')::date then
    raise exception 'Choose a valid borrowing period starting today or later';
  end if;
  if p_end_date < p_start_date then
    raise exception 'Return date must be on or after the start date';
  end if;

  select * into v_equipment
  from public.equipment
  where id = p_equipment_id
  for update;

  if v_equipment.id is null then raise exception 'Equipment not found'; end if;
  if v_equipment.owner_id = v_uid then raise exception 'You cannot borrow your own equipment'; end if;
  if v_equipment.review_status <> 'Approved' then raise exception 'This equipment has not been approved yet'; end if;

  select count(*) into v_reserved
  from public.borrowing_requests br
  where br.equipment_id = p_equipment_id
    and br.status in ('Pending', 'Borrowed')
    and (
      (br.start_date <= p_end_date and br.end_date >= p_start_date)
      or (
        br.status = 'Borrowed'
        and br.returned_at is null
        and br.end_date < p_start_date
      )
    );
  if v_reserved >= v_equipment.total_stock then
    raise exception 'No units are available for the selected dates';
  end if;

  insert into public.borrowing_requests (
    equipment_id, borrower_id, lender_id,
    start_date, end_date, notes, status
  )
  values (
    p_equipment_id, v_uid, v_equipment.owner_id,
    p_start_date, p_end_date, p_notes, 'Pending'
  )
  returning id into v_request_id;

  return v_request_id;
end;
$$;

revoke all on function public.create_borrow_request(uuid, date, date, text) from public;
grant execute on function public.create_borrow_request(uuid, date, date, text) to anon, authenticated;

create or replace function public.approve_borrowing_request(p_request_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.borrowing_requests%rowtype;
  v_equipment public.equipment%rowtype;
  v_reserved integer;
begin
  select * into target
  from public.borrowing_requests
  where id = p_request_id
  for update;
  if target.id is null then raise exception 'Borrowing request not found'; end if;
  if target.status <> 'Pending' then raise exception 'Only pending requests can be approved'; end if;
  if target.requested_at <= now() - interval '24 hours' then
    raise exception 'The 24-hour response deadline has passed';
  end if;
  if not public.is_admin() and not exists (
    select 1 from public.equipment e
    where e.id = target.equipment_id and e.owner_id = public.firebase_uid()
  ) then
    raise exception 'You cannot approve this request';
  end if;

  select * into v_equipment
  from public.equipment
  where id = target.equipment_id
  for update;
  if v_equipment.review_status <> 'Approved' then raise exception 'Equipment is not approved'; end if;

  select count(*) into v_reserved
  from public.borrowing_requests br
  where br.equipment_id = target.equipment_id
    and br.id <> target.id
    and (
      br.status = 'Borrowed'
      or (br.status = 'Pending' and br.requested_at < target.requested_at)
    )
    and (
      (br.start_date <= target.end_date and br.end_date >= target.start_date)
      or (
        br.status = 'Borrowed'
        and br.returned_at is null
        and br.end_date < target.start_date
      )
    );
  if v_reserved >= v_equipment.total_stock then
    raise exception 'No units are available for the selected dates';
  end if;

  update public.borrowing_requests
  set status = 'Borrowed',
      lender_id = v_equipment.owner_id,
      approved_at = now(),
      due_at = public.rental_day_deadline(target.end_date),
      due_date = public.rental_day_deadline(target.end_date),
      due_soon_notified_at = null,
      overdue_notified_at = null
  where id = p_request_id;

  update public.equipment
  set available_stock = greatest(available_stock - 1, 0),
      status = case
        when greatest(available_stock - 1, 0) = 0 then 'Borrowed'::public.equipment_status
        else 'Available'::public.equipment_status
      end,
      updated_at = now()
  where id = target.equipment_id;

  insert into public.notifications (user_id, type, message)
  values (target.borrower_id, 'RequestApproved', 'Your borrowing request has been approved.');
end;
$$;

revoke all on function public.approve_borrowing_request(uuid) from public;
grant execute on function public.approve_borrowing_request(uuid) to anon, authenticated;

create or replace function public.reject_borrowing_request(
  p_request_id uuid,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.borrowing_requests%rowtype;
begin
  select * into target
  from public.borrowing_requests
  where id = p_request_id
  for update;
  if target.id is null then raise exception 'Borrowing request not found'; end if;
  if target.status <> 'Pending' then raise exception 'Only pending requests can be rejected'; end if;
  if target.requested_at <= now() - interval '24 hours' then
    raise exception 'The 24-hour response deadline has passed';
  end if;
  if not public.is_admin() and not exists (
    select 1 from public.equipment e
    where e.id = target.equipment_id and e.owner_id = public.firebase_uid()
  ) then
    raise exception 'You cannot reject this request';
  end if;

  update public.borrowing_requests
  set status = 'Cancelled',
      reviewed_at = now(),
      rejection_reason = nullif(btrim(coalesce(p_reason, '')), '')
  where id = p_request_id;

  insert into public.notifications (user_id, type, message)
  values (
    target.borrower_id,
    'RequestRejected',
    coalesce(
      'Your borrowing request was rejected. Reason: ' || nullif(btrim(p_reason), ''),
      'Your borrowing request was rejected.'
    )
  );
end;
$$;

revoke all on function public.reject_borrowing_request(uuid, text) from public;
grant execute on function public.reject_borrowing_request(uuid, text) to anon, authenticated;

create or replace function public.cancel_accepted_request(
  p_request_id uuid,
  p_reason text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.borrowing_requests%rowtype;
  v_uid text := public.firebase_uid();
begin
  select * into target
  from public.borrowing_requests
  where id = p_request_id
  for update;
  if target.id is null then raise exception 'Borrowing request not found'; end if;

  if target.status = 'Pending' then
    if v_uid is distinct from target.borrower_id and not public.is_admin() then
      raise exception 'Only the borrower can cancel a pending request';
    end if;
  elsif target.status = 'Borrowed' then
    if target.picked_up_at is not null then
      raise exception 'An accepted request cannot be cancelled after pickup';
    end if;
    if v_uid is distinct from target.lender_id and not public.is_admin() then
      raise exception 'Only the lender can cancel an accepted request before pickup';
    end if;
  else
    raise exception 'This request cannot be cancelled';
  end if;

  update public.borrowing_requests
  set status = 'Cancelled',
      cancellation_reason = nullif(btrim(coalesce(p_reason, '')), '')
  where id = p_request_id;

  if target.status = 'Borrowed' then
    insert into public.notifications (user_id, type, message)
    values (target.borrower_id, 'RequestRejected', 'The lender cancelled the request before pickup.');
  end if;
end;
$$;

revoke all on function public.cancel_accepted_request(uuid, text) from public;
grant execute on function public.cancel_accepted_request(uuid, text) to anon, authenticated;

create or replace function public.mark_request_picked_up(p_request_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.borrowing_requests%rowtype;
begin
  select * into target
  from public.borrowing_requests
  where id = p_request_id
  for update;
  if target.id is null then raise exception 'Borrowing request not found'; end if;
  if target.status <> 'Borrowed' then raise exception 'Request is not approved'; end if;
  if target.picked_up_at is not null then raise exception 'Pickup has already been recorded'; end if;
  if not public.is_admin() and target.lender_id is distinct from public.firebase_uid() then
    raise exception 'Only the lender can record pickup';
  end if;

  update public.borrowing_requests
  set picked_up_at = now()
  where id = p_request_id;
end;
$$;

revoke all on function public.mark_request_picked_up(uuid) from public;
grant execute on function public.mark_request_picked_up(uuid) to authenticated;

create or replace function public.record_lender_return(
  p_request_id uuid,
  p_condition public.equipment_condition,
  p_notes text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.borrowing_requests%rowtype;
  lending_id_value uuid;
begin
  select * into target
  from public.borrowing_requests
  where id = p_request_id
  for update;
  if target.id is null then raise exception 'Borrowing request not found'; end if;
  if target.status <> 'Borrowed' then raise exception 'Request is not currently borrowed'; end if;
  if target.picked_up_at is null then raise exception 'Pickup must be recorded before return'; end if;
  if not public.is_admin() and target.lender_id is distinct from public.firebase_uid() then
    raise exception 'Only the lender can record this return';
  end if;

  select id into lending_id_value
  from public.lending
  where borrowing_request_id = p_request_id
  limit 1;
  if lending_id_value is null then raise exception 'Lending record not found'; end if;

  insert into public.return_record (
    lending_id, borrowing_request_id, equipment_id, borrower_id, condition, notes
  )
  values (
    lending_id_value, p_request_id, target.equipment_id, target.borrower_id,
    p_condition, nullif(btrim(coalesce(p_notes, '')), '')
  );

  insert into public.notifications (user_id, type, message)
  values (target.borrower_id, 'ReturnRecorded', 'The equipment return has been recorded.');
end;
$$;

revoke all on function public.record_lender_return(uuid, public.equipment_condition, text) from public;
grant execute on function public.record_lender_return(uuid, public.equipment_condition, text) to authenticated;

create or replace function public.request_rental_extension(
  p_request_id uuid,
  p_requested_due_date date,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.borrowing_requests%rowtype;
  v_extension_id uuid;
  v_due_at timestamptz;
  v_requested_due_at timestamptz;
begin
  select * into target
  from public.borrowing_requests
  where id = p_request_id
  for update;
  if target.id is null then raise exception 'Borrowing request not found'; end if;
  if target.borrower_id is distinct from public.firebase_uid() then
    raise exception 'Only the borrower can request an extension';
  end if;
  if target.status <> 'Borrowed' then raise exception 'Only active rentals can be extended'; end if;

  v_due_at := coalesce(target.due_at, public.rental_day_deadline(target.end_date));
  v_requested_due_at := public.rental_day_deadline(p_requested_due_date);
  if now() > v_due_at then raise exception 'Extensions must be requested before the current due date'; end if;
  if v_requested_due_at <= v_due_at then raise exception 'Choose a later return date'; end if;

  insert into public.rental_extensions (
    borrowing_request_id, requester_id, original_due_at, requested_due_at, reason
  )
  values (
    p_request_id, public.firebase_uid(), v_due_at, v_requested_due_at,
    nullif(btrim(coalesce(p_reason, '')), '')
  )
  returning id into v_extension_id;

  return v_extension_id;
end;
$$;

revoke all on function public.request_rental_extension(uuid, date, text) from public;
grant execute on function public.request_rental_extension(uuid, date, text) to anon, authenticated;

create or replace function public.review_rental_extension(
  p_extension_id uuid,
  p_approve boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_extension public.rental_extensions%rowtype;
  v_request public.borrowing_requests%rowtype;
begin
  select * into v_extension
  from public.rental_extensions
  where id = p_extension_id
  for update;
  if v_extension.id is null then raise exception 'Extension request not found'; end if;
  if v_extension.status <> 'Pending' then raise exception 'Extension request has already been reviewed'; end if;

  select * into v_request
  from public.borrowing_requests
  where id = v_extension.borrowing_request_id
  for update;
  if v_request.status <> 'Borrowed' then raise exception 'The rental is no longer active'; end if;
  if not public.is_admin() and not exists (
    select 1 from public.equipment e
    where e.id = v_request.equipment_id and e.owner_id = public.firebase_uid()
  ) then
    raise exception 'Only the lender can review this extension';
  end if;
  if now() > v_extension.original_due_at then
    raise exception 'The extension must be reviewed before the current due date';
  end if;

  update public.rental_extensions
  set status = case when p_approve then 'Approved' else 'Rejected' end,
      approved_by = public.firebase_uid(),
      reviewed_at = now()
  where id = p_extension_id;

  if p_approve then
    update public.borrowing_requests
    set due_at = v_extension.requested_due_at,
        due_date = v_extension.requested_due_at,
        end_date = (v_extension.requested_due_at at time zone 'Asia/Manila')::date,
        due_soon_notified_at = null,
        overdue_notified_at = null
    where id = v_request.id;

    update public.lending
    set end_date = (v_extension.requested_due_at at time zone 'Asia/Manila')::date,
        updated_at = now()
    where borrowing_request_id = v_request.id;

    insert into public.notifications (user_id, type, message)
    values (v_request.borrower_id, 'RequestApproved', 'Your rental extension was approved.');
  else
    insert into public.notifications (user_id, type, message)
    values (v_request.borrower_id, 'RequestRejected', 'Your rental extension was not approved.');
  end if;
end;
$$;

revoke all on function public.review_rental_extension(uuid, boolean) from public;
grant execute on function public.review_rental_extension(uuid, boolean) to anon, authenticated;

create or replace function public._register_late_return_flag(
  p_request_id uuid,
  p_returned_at timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request public.borrowing_requests%rowtype;
  v_due_at timestamptz;
  v_flag_id uuid;
  v_rolling_count integer;
begin
  select * into v_request
  from public.borrowing_requests
  where id = p_request_id;
  if v_request.id is null then return false; end if;

  v_due_at := coalesce(v_request.due_at, public.rental_day_deadline(v_request.end_date));
  if p_returned_at <= v_due_at + interval '24 hours' then
    return false;
  end if;

  insert into public.late_return_flags (
    borrowing_request_id, borrower_id, reason, flagged_at
  )
  values (
    v_request.id,
    v_request.borrower_id,
    'Returned more than 24 hours after the approved due date',
    p_returned_at
  )
  on conflict (borrowing_request_id) where borrowing_request_id is not null do nothing
  returning id into v_flag_id;

  if v_flag_id is null then return false; end if;

  perform set_config('borrowit.internal_profile_update', 'true', true);
  update public.profiles
  set late_return_count = late_return_count + 1,
      updated_at = now()
  where id = v_request.borrower_id;

  select count(*) into v_rolling_count
  from public.late_return_flags
  where borrower_id = v_request.borrower_id
    and flagged_at > p_returned_at - interval '6 months'
    and flagged_at <= p_returned_at;

  if v_rolling_count >= 3 then
    update public.profiles
    set is_restricted = true,
        restriction_until = case
          when is_restricted and restriction_until > p_returned_at then restriction_until
          else p_returned_at + interval '30 days'
        end,
        updated_at = now()
    where id = v_request.borrower_id;
  end if;

  insert into public.notifications (user_id, type, message)
  values (
    v_request.borrower_id,
    'Overdue',
    case
      when v_rolling_count >= 3 then
        'A late-return flag was recorded. You have ' || v_rolling_count::text ||
        ' flags in the last six months; borrowing is restricted for 30 days.'
      else
        'A late-return flag was recorded. You have ' || v_rolling_count::text ||
        ' of 3 flags in the last six months.'
    end
  );

  return true;
end;
$$;

revoke all on function public._register_late_return_flag(uuid, timestamptz) from public;

create or replace function public.record_late_return_event()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public._register_late_return_flag(new.borrowing_request_id, new.returned_at);
  return new;
end;
$$;

drop trigger if exists record_late_return_event_trigger on public.return_record;
create trigger record_late_return_event_trigger
after insert on public.return_record
for each row execute function public.record_late_return_event();

create or replace function public._process_expired_requests()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request record;
  v_processed integer := 0;
begin
  for v_request in
    update public.borrowing_requests
    set status = 'Cancelled',
        cancellation_reason = 'Automatically cancelled after the 24-hour lender response deadline'
    where status = 'Pending'
      and requested_at <= now() - interval '24 hours'
    returning id, borrower_id
  loop
    insert into public.notifications (user_id, type, message)
    values (v_request.borrower_id, 'RequestRejected', 'Your request expired because the lender did not respond within 24 hours.');
    v_processed := v_processed + 1;
  end loop;
  return v_processed;
end;
$$;

revoke all on function public._process_expired_requests() from public;

create or replace function public._process_due_soon_notifications()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request record;
  v_processed integer := 0;
begin
  for v_request in
    select id, borrower_id, due_at
    from public.borrowing_requests
    where status = 'Borrowed'
      and due_at > now() + interval '23 hours 59 minutes'
      and due_at <= now() + interval '24 hours'
      and due_soon_notified_at is null
    for update skip locked
  loop
    update public.borrowing_requests
    set due_soon_notified_at = now()
    where id = v_request.id;

    insert into public.notifications (user_id, type, message)
    values (
      v_request.borrower_id,
      'DueSoon',
      'Your borrowed equipment is due within 24 hours.'
    );
    v_processed := v_processed + 1;
  end loop;
  return v_processed;
end;
$$;

revoke all on function public._process_due_soon_notifications() from public;

create or replace function public._process_overdue_notifications()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_request record;
  v_processed integer := 0;
begin
  for v_request in
    select id, borrower_id
    from public.borrowing_requests
    where status = 'Borrowed'
      and due_at <= now()
      and overdue_notified_at is null
    for update skip locked
  loop
    update public.borrowing_requests
    set overdue_notified_at = now()
    where id = v_request.id;

    insert into public.notifications (user_id, type, message)
    values (v_request.borrower_id, 'Overdue', 'Your equipment return is overdue. Please return it as soon as possible.');
    v_processed := v_processed + 1;
  end loop;
  return v_processed;
end;
$$;

revoke all on function public._process_overdue_notifications() from public;

create or replace function public.process_overdue_rentals()
returns integer
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Only administrators can process overdue rentals';
  end if;
  return public._process_overdue_notifications();
end;
$$;

revoke all on function public.process_overdue_rentals() from public;
grant execute on function public.process_overdue_rentals() to anon, authenticated;

create or replace function public.run_rental_automation()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  perform set_config('borrowit.internal_profile_update', 'true', true);
  update public.profiles
  set is_restricted = false,
      restriction_until = null,
      updated_at = now()
  where is_restricted = true
    and restriction_until is not null
    and restriction_until <= now();

  perform public._process_expired_requests();
  perform public._process_due_soon_notifications();
  perform public._process_overdue_notifications();
end;
$$;

revoke all on function public.run_rental_automation() from public;
grant execute on function public.run_rental_automation() to service_role;

create extension if not exists pg_cron with schema pg_catalog;

do $$
declare
  v_job_id bigint;
begin
  for v_job_id in
    select jobid from cron.job where jobname = 'borrowit-rental-automation'
  loop
    perform cron.unschedule(v_job_id);
  end loop;

  perform cron.schedule(
    'borrowit-rental-automation',
    '* * * * *',
    'select public.run_rental_automation();'
  );
end;
$$;
