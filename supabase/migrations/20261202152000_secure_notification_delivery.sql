alter table public.notification_delivery
  add column if not exists locked_at timestamptz;

create index if not exists notification_delivery_pending_idx
  on public.notification_delivery (created_at)
  where status = 'Pending';

revoke all on public.notification_delivery from anon, authenticated;
grant select, update on public.notification_delivery to service_role;

create or replace function public.claim_notification_deliveries(p_limit integer default 20)
returns table (
  delivery_id uuid,
  notification_id uuid,
  email text,
  attempts integer,
  notification_type public.notification_type,
  message text
)
language plpgsql
security definer
set search_path = public
as $$
begin
  return query
  with candidates as (
    select d.id
    from public.notification_delivery d
    where d.status = 'Pending'
      and d.attempts < 5
      and (d.locked_at is null or d.locked_at < now() - interval '2 minutes')
    order by d.created_at
    limit greatest(1, least(coalesce(p_limit, 20), 100))
    for update skip locked
  ),
  claimed as (
    update public.notification_delivery d
    set locked_at = now(),
        attempts = d.attempts + 1,
        last_attempt_at = now()
    from candidates c
    where d.id = c.id
    returning d.id, d.notification_id, d.email, d.attempts
  )
  select c.id, c.notification_id, c.email, c.attempts, n.type, n.message
  from claimed c
  join public.notifications n on n.id = c.notification_id;
end;
$$;

revoke all on function public.claim_notification_deliveries(integer) from public;
grant execute on function public.claim_notification_deliveries(integer) to service_role;
