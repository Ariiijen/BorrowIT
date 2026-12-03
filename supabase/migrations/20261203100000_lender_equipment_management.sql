alter table public.equipment
  add column if not exists is_available_for_lending boolean not null default true;

update public.equipment
set is_available_for_lending = false
where status = 'Unavailable'::public.equipment_status
  and is_available_for_lending = true;

create or replace function public.update_lender_equipment(
  p_equipment_id uuid,
  p_name text,
  p_description text,
  p_category text,
  p_condition public.equipment_condition,
  p_total_stock integer,
  p_terms text,
  p_usage_instructions text,
  p_image_url text,
  p_is_available_for_lending boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.equipment%rowtype;
  v_borrowed integer;
begin
  if public.firebase_uid() is null then
    raise exception 'Authentication required';
  end if;

  select * into target
  from public.equipment
  where id = p_equipment_id
  for update;
  if target.id is null then
    raise exception 'Equipment not found';
  end if;
  if not public.is_admin()
     and (
       public.current_user_role() is distinct from 'Lender'
       or target.owner_id is distinct from public.firebase_uid()
     ) then
    raise exception 'Only the lender who owns this equipment can edit it';
  end if;
  if p_name is null or length(btrim(p_name)) < 2 then
    raise exception 'Equipment name must be at least 2 characters';
  end if;
  if p_category is null or length(btrim(p_category)) < 2 then
    raise exception 'Category must be at least 2 characters';
  end if;
  if p_description is null or length(btrim(p_description)) < 10 then
    raise exception 'Description must be at least 10 characters';
  end if;
  if p_total_stock is null or p_total_stock < 1 then
    raise exception 'Total stock must be at least one unit';
  end if;

  select count(*) into v_borrowed
  from public.borrowing_requests
  where equipment_id = p_equipment_id
    and status = 'Borrowed';
  if p_total_stock < v_borrowed then
    raise exception 'Total stock cannot be less than currently borrowed units (%)', v_borrowed;
  end if;

  update public.equipment
  set name = btrim(p_name),
      description = btrim(p_description),
      category = btrim(p_category),
      condition = p_condition,
      total_stock = p_total_stock,
      available_stock = greatest(p_total_stock - v_borrowed, 0),
      terms = nullif(btrim(coalesce(p_terms, '')), ''),
      usage_instructions = nullif(btrim(coalesce(p_usage_instructions, '')), ''),
      image_url = nullif(btrim(coalesce(p_image_url, '')), ''),
      is_available_for_lending = p_is_available_for_lending,
      status = case
        when target.review_status <> 'Approved' then target.status
        when p_total_stock = v_borrowed then 'Borrowed'::public.equipment_status
        else 'Available'::public.equipment_status
      end,
      updated_at = now()
  where id = p_equipment_id;
end;
$$;

revoke all on function public.update_lender_equipment(
  uuid, text, text, text, public.equipment_condition, integer, text, text, text, boolean
) from public;
grant execute on function public.update_lender_equipment(
  uuid, text, text, text, public.equipment_condition, integer, text, text, text, boolean
) to authenticated;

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
  if v_equipment.review_status <> 'Approved' or not v_equipment.is_available_for_lending then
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
  if not v_equipment.is_available_for_lending then raise exception 'The lender is not currently accepting requests for this equipment'; end if;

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
  if target.requested_at <= now() - interval '24 hours' then raise exception 'The 24-hour response deadline has passed'; end if;
  if not public.is_admin() and not exists (
    select 1 from public.equipment e
    where e.id = target.equipment_id and e.owner_id = public.firebase_uid()
  ) then raise exception 'You cannot approve this request'; end if;

  select * into v_equipment
  from public.equipment
  where id = target.equipment_id
  for update;
  if v_equipment.review_status <> 'Approved' then raise exception 'Equipment is not approved'; end if;
  if not v_equipment.is_available_for_lending then raise exception 'The lender is not currently accepting requests for this equipment'; end if;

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
  if v_reserved >= v_equipment.total_stock then raise exception 'No units are available for the selected dates'; end if;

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
