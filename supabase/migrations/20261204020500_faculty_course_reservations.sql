alter table public.equipment
  drop constraint if exists equipment_owner_type_check;

alter table public.equipment
  add constraint equipment_owner_type_check
  check (owner_type in ('Student', 'School'));

alter table public.borrowing_requests
  add column if not exists reservation_group_id uuid,
  add column if not exists course_name text,
  add column if not exists department text;

alter table public.borrowing_requests
  add constraint borrowing_requests_course_reservation_fields_check
  check (
    (
      reservation_group_id is null
      and course_name is null
      and department is null
    )
    or (
      reservation_group_id is not null
      and length(btrim(coalesce(course_name, ''))) >= 2
      and length(btrim(coalesce(department, ''))) >= 2
    )
  );

create index if not exists borrowing_requests_reservation_group_idx
  on public.borrowing_requests (reservation_group_id)
  where reservation_group_id is not null;

drop policy if exists "borrowers_can_create_pending_requests" on public.borrowing_requests;
drop policy if exists "firebase_anon_can_create_pending_requests" on public.borrowing_requests;
drop policy if exists "firebase_authenticated_can_create_pending_requests" on public.borrowing_requests;
revoke insert on public.borrowing_requests from anon, authenticated;

create or replace function public.current_user_can_lend()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = public.firebase_uid()
      and p.role = 'Lender'
      and p.is_activated = true
      and p.activation_status = 'Approved'
  );
$$;

revoke all on function public.current_user_can_lend() from public;
grant execute on function public.current_user_can_lend() to anon, authenticated;

drop policy if exists "lenders_and_admins_can_insert_equipment" on public.equipment;
create policy "lenders_and_admins_can_insert_equipment"
on public.equipment for insert
to anon, authenticated
with check (
  (
    public.firebase_uid() = owner_id
    and public.current_user_role() = 'Lender'
    and owner_type = 'Student'
  )
  or (public.is_admin() and owner_type = 'School')
);

drop policy if exists "owners_and_admins_can_update_equipment" on public.equipment;
create policy "owners_and_admins_can_update_equipment"
on public.equipment for update
to anon, authenticated
using (
  (public.firebase_uid() = owner_id and public.current_user_role() = 'Lender')
  or public.is_admin()
)
with check (
  (public.firebase_uid() = owner_id and public.current_user_role() = 'Lender')
  or public.is_admin()
);

drop policy if exists "owners_can_delete_available_equipment" on public.equipment;
create policy "owners_can_delete_available_equipment"
on public.equipment for delete
to anon, authenticated
using (
  (public.firebase_uid() = owner_id and public.current_user_role() = 'Lender' and status = 'Available')
  or public.is_admin()
);

drop policy if exists "equipment_images_upload_firebase" on storage.objects;
create policy "equipment_images_upload_firebase"
on storage.objects for insert
to anon, authenticated
with check (
  bucket_id = 'equipment-images'
  and public.firebase_uid() is not null
  and (public.is_admin() or public.current_user_can_lend())
  and (storage.foldername(name))[1] = public.firebase_uid()
);

drop policy if exists "equipment_images_manage_firebase" on storage.objects;
create policy "equipment_images_manage_firebase"
on storage.objects for update
to anon, authenticated
using (
  bucket_id = 'equipment-images'
  and public.firebase_uid() is not null
  and (public.is_admin() or public.current_user_can_lend())
  and (storage.foldername(name))[1] = public.firebase_uid()
)
with check (
  bucket_id = 'equipment-images'
  and public.firebase_uid() is not null
  and (public.is_admin() or public.current_user_can_lend())
  and (storage.foldername(name))[1] = public.firebase_uid()
);

drop policy if exists "equipment_images_delete_firebase" on storage.objects;
create policy "equipment_images_delete_firebase"
on storage.objects for delete
to anon, authenticated
using (
  bucket_id = 'equipment-images'
  and public.firebase_uid() is not null
  and (public.is_admin() or public.current_user_can_lend())
  and (storage.foldername(name))[1] = public.firebase_uid()
);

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
) to anon, authenticated;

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
  v_profile public.profiles%rowtype;
  v_uid text := public.firebase_uid();
  v_request_id uuid;
  v_reserved integer;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_uid;
  if v_profile.id is null
     or not v_profile.is_activated
     or v_profile.activation_status <> 'Approved'
     or v_profile.role is distinct from 'Borrower' then
    raise exception 'Only approved Borrower accounts can submit individual requests';
  end if;
  if v_profile.is_restricted and (v_profile.restriction_until is null or v_profile.restriction_until > now()) then
    raise exception 'Your account is restricted from borrowing';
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

revoke all on function public.create_borrow_request(uuid, date, date, text) from public;
grant execute on function public.create_borrow_request(uuid, date, date, text) to anon, authenticated;

create or replace function public.create_faculty_reservation(
  p_equipment_ids uuid[],
  p_start_date date,
  p_end_date date,
  p_course_name text,
  p_department text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid text := public.firebase_uid();
  v_profile public.profiles%rowtype;
  v_equipment public.equipment%rowtype;
  v_reservation_group_id uuid := gen_random_uuid();
  v_selected_count integer;
  v_unique_count integer;
  v_reserved integer;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;

  select * into v_profile
  from public.profiles
  where id = v_uid;
  if v_profile.id is null
     or v_profile.role <> 'Faculty'
     or not v_profile.is_activated
     or v_profile.activation_status <> 'Approved' then
    raise exception 'Only approved Faculty accounts can create course reservations';
  end if;
  if v_profile.is_restricted and (v_profile.restriction_until is null or v_profile.restriction_until > now()) then
    raise exception 'Your account is restricted from borrowing';
  end if;
  if p_equipment_ids is null then
    raise exception 'Select at least one equipment item';
  end if;

  select count(*), count(distinct item_id)
  into v_selected_count, v_unique_count
  from unnest(p_equipment_ids) as selected(item_id);
  if v_selected_count < 1 or v_selected_count > 20 or v_selected_count <> v_unique_count then
    raise exception 'Select between 1 and 20 different equipment items';
  end if;
  if p_start_date is null or p_end_date is null
     or p_start_date < (now() at time zone 'Asia/Manila')::date then
    raise exception 'Choose a valid borrowing period starting today or later';
  end if;
  if p_end_date < p_start_date then
    raise exception 'Return date must be on or after the start date';
  end if;
  if p_end_date - p_start_date > 30 then
    raise exception 'Faculty course reservations cannot exceed 30 days';
  end if;
  if length(btrim(coalesce(p_course_name, ''))) < 2 then
    raise exception 'Enter a course name';
  end if;
  if length(btrim(p_course_name)) > 120 then
    raise exception 'Course name cannot exceed 120 characters';
  end if;
  if length(btrim(coalesce(p_department, ''))) < 2 then
    raise exception 'Enter a department';
  end if;
  if length(btrim(p_department)) > 120 then
    raise exception 'Department cannot exceed 120 characters';
  end if;
  if length(coalesce(p_notes, '')) > 1000 then
    raise exception 'Notes cannot exceed 1000 characters';
  end if;

  if (
    select count(*)
    from public.equipment e
    where e.id = any(p_equipment_ids)
  ) <> v_selected_count then
    raise exception 'One or more selected equipment items could not be found';
  end if;

  for v_equipment in
    select *
    from public.equipment
    where id = any(p_equipment_ids)
    order by id
    for update
  loop
    if v_equipment.owner_id = v_uid then
      raise exception 'You cannot borrow your own equipment';
    end if;
    if v_equipment.review_status <> 'Approved' then
      raise exception 'All selected equipment must be approved';
    end if;
    if not v_equipment.is_available_for_lending then
      raise exception 'A lender is not currently accepting requests for a selected item';
    end if;

    select count(*) into v_reserved
    from public.borrowing_requests br
    where br.equipment_id = v_equipment.id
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
      raise exception 'No units are available for a selected item on those dates';
    end if;

    insert into public.borrowing_requests (
      equipment_id, borrower_id, lender_id,
      start_date, end_date, notes, status,
      reservation_group_id, course_name, department
    )
    values (
      v_equipment.id, v_uid, v_equipment.owner_id,
      p_start_date, p_end_date, nullif(btrim(coalesce(p_notes, '')), ''), 'Pending',
      v_reservation_group_id, btrim(p_course_name), btrim(p_department)
    );
  end loop;

  return v_reservation_group_id;
end;
$$;

revoke all on function public.create_faculty_reservation(uuid[], date, date, text, text, text) from public;
grant execute on function public.create_faculty_reservation(uuid[], date, date, text, text, text) to anon, authenticated;

create or replace function public.enforce_faculty_extension_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_start_date date;
  v_borrower_role public.user_role;
  v_requested_end_date date;
begin
  select br.start_date, p.role
  into v_start_date, v_borrower_role
  from public.borrowing_requests br
  join public.profiles p on p.id = br.borrower_id
  where br.id = new.borrowing_request_id;

  if v_borrower_role = 'Faculty' then
    v_requested_end_date := (new.requested_due_at at time zone 'Asia/Manila')::date;
    if v_requested_end_date - v_start_date > 30 then
      raise exception 'Faculty rentals cannot exceed 30 days, including extensions';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists enforce_faculty_extension_limit on public.rental_extensions;
create trigger enforce_faculty_extension_limit
before insert or update of borrowing_request_id, requested_due_at
on public.rental_extensions
for each row
execute function public.enforce_faculty_extension_limit();
