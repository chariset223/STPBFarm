-- Persist accumulated process time and stage on each order.
alter table public.farm_orders
  add column if not exists process_elapsed_seconds bigint,
  add column if not exists process_last_device_at timestamptz,
  add column if not exists process_last_server_at timestamptz;

update public.farm_orders
set process_elapsed_seconds = coalesce(process_elapsed_seconds,
      greatest(0, floor(extract(epoch from (clock_timestamp() - created_at)))::bigint)),
    process_last_device_at = coalesce(process_last_device_at, clock_timestamp()),
    process_last_server_at = coalesce(process_last_server_at, clock_timestamp());

alter table public.farm_orders drop constraint if exists farm_orders_process_elapsed_nonnegative;
alter table public.farm_orders
  alter column process_elapsed_seconds set default 0,
  alter column process_elapsed_seconds set not null,
  add constraint farm_orders_process_elapsed_nonnegative check (process_elapsed_seconds >= 0),
  alter column process_last_device_at set default clock_timestamp(),
  alter column process_last_device_at set not null,
  alter column process_last_server_at set default clock_timestamp(),
  alter column process_last_server_at set not null;

create or replace function public.start_farm_order_process_after_payment()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare started_at timestamptz := clock_timestamp();
begin
  if old.status = 'Awaiting payment' and new.status = 'Placed' then
    new.process_elapsed_seconds := 0;
    new.process_last_device_at := started_at;
    new.process_last_server_at := started_at;
  end if;
  return new;
end $$;

drop trigger if exists farm_order_process_after_payment on public.farm_orders;
create trigger farm_order_process_after_payment
before update of status on public.farm_orders
for each row execute function public.start_farm_order_process_after_payment();

create or replace function public.advance_farm_order_processes(target_order_ids uuid[], device_time timestamptz)
returns table(id uuid, status text, process_elapsed_seconds bigint,
  process_last_device_at timestamptz, process_last_server_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  actor_id uuid := auth.uid();
  employee boolean := false;
  employee_org uuid;
  order_row public.farm_orders%rowtype;
  server_time timestamptz;
  supplied_device_time timestamptz;
  device_delta numeric;
  server_delta numeric;
  next_elapsed bigint;
  calculated_status text;
  current_rank integer;
  calculated_rank integer;
begin
  if actor_id is null then raise exception 'Sign in to update order progress'; end if;
  employee := public.farm_employee_role(array['staff','supervisor','administrator']);
  if employee then
    employee_org := public.farm_current_employee_organization();
  elsif not exists(select 1 from public.farm_customers c where c.id = actor_id) then
    raise exception 'An active customer or employee account is required';
  end if;
  if target_order_ids is null or cardinality(target_order_ids) = 0 then return; end if;

  supplied_device_time := coalesce(device_time, clock_timestamp());
  for order_row in
    select o.* from public.farm_orders o
    where o.id = any(target_order_ids)
      and ((employee and o.organization_id = employee_org) or (not employee and o.customer_id = actor_id))
    order by o.id
    for update
  loop
    if order_row.status in ('Awaiting payment','Rejected','Cancelled','Received')
       or order_row.payment_status = 'pending' then
      id := order_row.id;
      status := order_row.status;
      process_elapsed_seconds := order_row.process_elapsed_seconds;
      process_last_device_at := order_row.process_last_device_at;
      process_last_server_at := order_row.process_last_server_at;
      return next;
      continue;
    end if;

    server_time := clock_timestamp();
    device_delta := greatest(0, extract(epoch from (supplied_device_time - order_row.process_last_device_at)));
    server_delta := greatest(0, extract(epoch from (server_time - order_row.process_last_server_at)));
    next_elapsed := order_row.process_elapsed_seconds + floor(greatest(device_delta, server_delta))::bigint;
    calculated_status := case
      when next_elapsed < 8 * 60 * 60 then 'Placed'
      when next_elapsed < 16 * 60 * 60 then 'Packed'
      when next_elapsed < 64 * 60 * 60 then 'Shipped'
      when next_elapsed < 88 * 60 * 60 then 'Out for delivery'
      else 'Received'
    end;
    current_rank := case order_row.status
      when 'Placed' then 0 when 'Packed' then 1 when 'Shipped' then 2
      when 'Out for delivery' then 3 when 'Received' then 4 else 0 end;
    calculated_rank := case calculated_status
      when 'Placed' then 0 when 'Packed' then 1 when 'Shipped' then 2
      when 'Out for delivery' then 3 else 4 end;
    if calculated_rank < current_rank then calculated_status := order_row.status; end if;

    update public.farm_orders o
      set status = calculated_status,
          process_elapsed_seconds = next_elapsed,
          process_last_device_at = greatest(order_row.process_last_device_at, supplied_device_time),
          process_last_server_at = server_time
      where o.id = order_row.id
      returning o.id, o.status, o.process_elapsed_seconds,
        o.process_last_device_at, o.process_last_server_at
      into id, status, process_elapsed_seconds, process_last_device_at, process_last_server_at;
    return next;
  end loop;
end $$;

revoke all on function public.advance_farm_order_processes(uuid[],timestamptz) from public, anon;
grant execute on function public.advance_farm_order_processes(uuid[],timestamptz) to authenticated;

-- Remove the previous staff-controlled stage update RPC. Rejections/refunds use separate actions.
revoke all on function public.update_farm_order_status(uuid,text) from public, anon, authenticated;
comment on function public.update_farm_order_status(uuid,text) is
  'Disabled: farm order stages are advanced by the persistent monotonic process timer.';

-- Make the newly installed RPC visible to Supabase's PostgREST API immediately.
notify pgrst, 'reload schema';
