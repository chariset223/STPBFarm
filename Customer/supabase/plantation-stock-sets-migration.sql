-- Add per-harvest expiry tracking for the existing plantation workflow.
-- Run this after plantation-cycle-migration.sql in the current Supabase project.

alter table public.farm_plantation_cycles
  add column if not exists shelf_life_days integer not null default 0
  check (shelf_life_days >= 0 and shelf_life_days <= 3650);

create table if not exists public.farm_product_stock_batches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id) on delete cascade,
  product_id uuid not null references public.farm_products(id) on delete cascade,
  cycle_number integer not null check (cycle_number > 0),
  quantity numeric(14,3) not null check (quantity > 0),
  harvested_at timestamptz not null,
  expires_at timestamptz not null,
  expired_at timestamptz,
  created_at timestamptz not null default now(),
  unique (product_id, cycle_number)
);
create index if not exists farm_product_stock_batches_expiry
  on public.farm_product_stock_batches (organization_id, expires_at)
  where expired_at is null;
alter table public.farm_product_stock_batches enable row level security;
drop policy if exists farm_product_stock_batches_employee_read on public.farm_product_stock_batches;
create policy farm_product_stock_batches_employee_read on public.farm_product_stock_batches
  for select to authenticated using (
    organization_id = (select public.farm_current_employee_organization())
    and public.farm_employee_role(array['staff','supervisor','administrator'])
  );
revoke all on public.farm_product_stock_batches from public, anon;
grant select on public.farm_product_stock_batches to authenticated;

create or replace function public.set_farm_plantation_shelf_life(target_product_id uuid, shelf_life_days integer)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid := public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['administrator']) then
    raise exception 'Administrator access is required to set crop shelf life';
  end if;
  if shelf_life_days is null or shelf_life_days < 1 or shelf_life_days > 3650 then
    raise exception 'Enter a shelf life between 1 and 3650 days';
  end if;
  update public.farm_plantation_cycles c
  set shelf_life_days = $2, updated_at = now()
  from public.farm_products p
  where c.product_id = target_product_id
    and p.id = c.product_id and p.organization_id = current_org and p.active;
  if not found then raise exception 'Active crop plantation was not found'; end if;
end $$;
revoke all on function public.set_farm_plantation_shelf_life(uuid,integer) from public, anon;
grant execute on function public.set_farm_plantation_shelf_life(uuid,integer) to authenticated;

-- System-managed cycle values: 600–800 of the crop's catalog unit and about 6–8 months shelf life.
-- Values are stable for each crop and cannot be edited from the employee portal.
update public.farm_plantation_cycles c
set harvest_quantity = 600 + (abs(hashtext(p.id::text)::bigint) % 201)::integer,
    shelf_life_days = 180 + (abs(hashtext(p.id::text || ':shelf-life')::bigint) % 61)::integer,
    updated_at = now()
from public.farm_products p
where p.id = c.product_id and p.active;

-- Remove the employee/admin RPCs that previously allowed these values to be changed.
drop function if exists public.set_farm_plantation_harvest_quantity(uuid,numeric);
drop function if exists public.set_farm_plantation_shelf_life(uuid,integer);

create or replace function public.create_farm_plantation_cycle_for_product()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare
  initial_harvest numeric(14,3) := 600 + (abs(hashtext(new.id::text)::bigint) % 201)::integer;
  initial_shelf_life integer := 180 + (abs(hashtext(new.id::text || ':shelf-life')::bigint) % 61)::integer;
begin
  insert into public.farm_plantation_cycles(
    organization_id, product_id, cycle_started_at, harvest_quantity, shelf_life_days
  ) values (
    new.organization_id, new.id, now(), initial_harvest, initial_shelf_life
  )
  on conflict(product_id) do nothing;
  return new;
end $$;
revoke all on function public.create_farm_plantation_cycle_for_product() from public,anon,authenticated;
notify pgrst,'reload schema';-- Convert harvests into manageable stock sets with set-level flags and disposal records.
alter table public.farm_product_stock_batches
  add column if not exists remaining_quantity numeric(14,3),
  add column if not exists flagged_at timestamptz,
  add column if not exists flagged_by uuid references auth.users(id),
  add column if not exists dumped_at timestamptz,
  add column if not exists dumped_by uuid references auth.users(id),
  add column if not exists set_label text;
update public.farm_product_stock_batches
set remaining_quantity = case when expired_at is null then quantity else 0 end
where remaining_quantity is null;
update public.farm_product_stock_batches
set set_label = case when cycle_number = 0 then 'Opening stock' else 'Harvest · Cycle ' || cycle_number::text end
where set_label is null;
alter table public.farm_product_stock_batches alter column remaining_quantity set default 0;
alter table public.farm_product_stock_batches alter column remaining_quantity set not null;
alter table public.farm_product_stock_batches alter column set_label set default 'Harvest set';
alter table public.farm_product_stock_batches alter column set_label set not null;
alter table public.farm_product_stock_batches drop constraint if exists farm_product_stock_batches_cycle_number_check;
alter table public.farm_product_stock_batches drop constraint if exists farm_product_stock_batches_product_id_cycle_number_key;
alter table public.farm_product_stock_batches drop constraint if exists farm_product_stock_batches_cycle_number_nonnegative;
alter table public.farm_product_stock_batches drop constraint if exists farm_product_stock_batches_remaining_nonnegative;
alter table public.farm_product_stock_batches add constraint farm_product_stock_batches_cycle_number_nonnegative check (cycle_number >= 0);
alter table public.farm_product_stock_batches add constraint farm_product_stock_batches_remaining_nonnegative check (remaining_quantity >= 0);
create index if not exists farm_product_stock_batches_product_expiry on public.farm_product_stock_batches(product_id,expires_at) where dumped_at is null;

-- Reconcile legacy aggregate stock against existing harvest rows, then make one dated opening set per crop for untracked stock.
do $reconcile_stock_sets$
declare
  crop record;
  stock_set record;
  tracked numeric(14,3);
  excess numeric(14,3);
  reduce_by numeric(14,3);
  opening_amount numeric(14,3);
  crop_shelf_life integer;
begin
  for crop in select p.id,p.organization_id,p.stock_quantity,c.shelf_life_days
    from public.farm_products p left join public.farm_plantation_cycles c on c.product_id=p.id
    where p.active order by p.id
  loop
    select coalesce(sum(b.remaining_quantity),0) into tracked
    from public.farm_product_stock_batches b
    where b.product_id=crop.id and b.dumped_at is null and b.expired_at is null;
    excess := greatest(tracked - crop.stock_quantity,0);
    if excess>0 then
      for stock_set in select b.id,b.remaining_quantity from public.farm_product_stock_batches b
        where b.product_id=crop.id and b.dumped_at is null and b.expired_at is null and b.remaining_quantity>0
        order by b.expires_at,b.harvested_at for update
      loop
        exit when excess<=0;
        reduce_by := least(excess,stock_set.remaining_quantity);
        update public.farm_product_stock_batches set remaining_quantity=remaining_quantity-reduce_by where id=stock_set.id;
        excess := excess-reduce_by;
      end loop;
    end if;
    select coalesce(sum(b.remaining_quantity),0) into tracked
    from public.farm_product_stock_batches b
    where b.product_id=crop.id and b.dumped_at is null and b.expired_at is null;
    opening_amount := greatest(crop.stock_quantity-tracked,0);
    if opening_amount>0 and not exists(select 1 from public.farm_product_stock_batches b where b.product_id=crop.id and b.cycle_number=0) then
      crop_shelf_life := coalesce(crop.shelf_life_days,210);
      insert into public.farm_product_stock_batches(organization_id,product_id,cycle_number,quantity,remaining_quantity,harvested_at,expires_at,set_label)
      values(crop.organization_id,crop.id,0,opening_amount,opening_amount,now(),now()+crop_shelf_life*interval '1 day','Opening stock');
    end if;
  end loop;
end $reconcile_stock_sets$;

create table if not exists public.farm_order_stock_allocations (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.farm_orders(id) on delete cascade,
  order_item_id uuid not null references public.farm_order_items(id) on delete cascade,
  stock_batch_id uuid not null references public.farm_product_stock_batches(id),
  quantity numeric(14,3) not null check(quantity>0),
  restored_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists farm_order_stock_allocations_order on public.farm_order_stock_allocations(order_id) where restored_at is null;
alter table public.farm_order_stock_allocations enable row level security;
revoke all on public.farm_order_stock_allocations from public,anon,authenticated;

-- A crop is sellable only when it has no expired undumped set and eligible sets remain beyond the 14-day cutoff.
create or replace function public.farm_product_available_quantity(target_product_id uuid)
returns numeric language sql security definer set search_path=public,pg_temp as $$
  select case when exists(
    select 1 from public.farm_product_stock_batches expired_set
    where expired_set.product_id=target_product_id and expired_set.dumped_at is null
      and expired_set.remaining_quantity>0 and expired_set.expires_at<=now()
  ) then 0::numeric else coalesce((
    select sum(b.remaining_quantity) from public.farm_product_stock_batches b
    where b.product_id=target_product_id and b.dumped_at is null and b.remaining_quantity>0
      and b.expires_at>now()+interval '14 days'
  ),0)::numeric end
$$;
revoke all on function public.farm_product_available_quantity(uuid) from public;
grant execute on function public.farm_product_available_quantity(uuid) to anon,authenticated;

create or replace function public.get_farm_customer_catalog()
returns setof jsonb language sql security definer set search_path=public,pg_temp as $$
  select to_jsonb(p) || jsonb_build_object('stock_quantity',public.farm_product_available_quantity(p.id))
  from public.farm_products p where p.active order by p.name
$$;
revoke all on function public.get_farm_customer_catalog() from public;
grant execute on function public.get_farm_customer_catalog() to anon,authenticated;

create or replace function public.flag_farm_stock_batch(target_batch_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization(); stock_set public.farm_product_stock_batches;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  select * into stock_set from public.farm_product_stock_batches b
    where b.id=target_batch_id and b.organization_id=current_org for update;
  if not found then raise exception 'Crop stock set was not found'; end if;
  if stock_set.dumped_at is not null then raise exception 'This crop set has already been dumped'; end if;
  if stock_set.expires_at>now()+interval '30 days' then raise exception 'Crop sets can be flagged within 30 days of expiry'; end if;
  update public.farm_product_stock_batches set flagged_at=coalesce(flagged_at,now()),flagged_by=coalesce(flagged_by,auth.uid()) where id=stock_set.id;
end $$;
revoke all on function public.flag_farm_stock_batch(uuid) from public,anon;
grant execute on function public.flag_farm_stock_batch(uuid) to authenticated;

create or replace function public.dump_farm_stock_batch(target_batch_id uuid)
returns numeric language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization(); stock_set public.farm_product_stock_batches; dumped_quantity numeric(14,3); current_product_id uuid;
begin
  if not public.farm_employee_role(array['administrator']) then raise exception 'Administrator access is required to dump stock'; end if;
  select b.product_id into current_product_id from public.farm_product_stock_batches b
    where b.id=target_batch_id and b.organization_id=current_org;
  if not found then raise exception 'Crop stock set was not found'; end if;
  perform p.id from public.farm_products p where p.id=current_product_id and p.organization_id=current_org for update;
  if not found then raise exception 'Crop product was not found'; end if;
  select * into stock_set from public.farm_product_stock_batches b
    where b.id=target_batch_id and b.organization_id=current_org for update;
  if not found then raise exception 'Crop stock set was not found'; end if;
  if stock_set.dumped_at is not null then raise exception 'This crop set has already been dumped'; end if;
  dumped_quantity:=stock_set.remaining_quantity;
  update public.farm_products set stock_quantity=greatest(0,stock_quantity-dumped_quantity)
    where id=stock_set.product_id and organization_id=current_org;
  update public.farm_product_stock_batches set remaining_quantity=0,dumped_at=now(),dumped_by=auth.uid()
    where id=stock_set.id;
  return dumped_quantity;
end $$;
revoke all on function public.dump_farm_stock_batch(uuid) from public,anon;
grant execute on function public.dump_farm_stock_batch(uuid) to authenticated;

-- Mark expired sets for staff visibility; keep their stock on hand until admin disposal.
create or replace function public.advance_farm_plantation_cycles(device_now timestamptz default now())
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare
  current_org uuid:=public.farm_current_employee_organization();
  crop_cycle public.farm_plantation_cycles;
  processed_count integer:=0;
  harvest_time timestamptz;
begin
  if not public.farm_employee_role(array['staff','supervisor','administrator']) then raise exception 'Farm employee access is required'; end if;
  if device_now is null then raise exception 'A device date is required'; end if;
  processed_count:=0;
  for crop_cycle in
    select c.* from public.farm_plantation_cycles c join public.farm_products p on p.id=c.product_id and p.active
    where c.organization_id=current_org order by c.product_id for update of c
  loop
    while device_now>=crop_cycle.cycle_started_at+interval '3 months' loop
      harvest_time:=crop_cycle.cycle_started_at+interval '3 months';
      if crop_cycle.harvest_quantity>0 and crop_cycle.shelf_life_days>0 and crop_cycle.harvested_cycle_number<crop_cycle.cycle_number then
        update public.farm_products set stock_quantity=stock_quantity+crop_cycle.harvest_quantity
          where id=crop_cycle.product_id and organization_id=current_org and active;
        if found then
          insert into public.farm_product_stock_batches(organization_id,product_id,cycle_number,quantity,remaining_quantity,harvested_at,expires_at,set_label)
          values(current_org,crop_cycle.product_id,crop_cycle.cycle_number,crop_cycle.harvest_quantity,crop_cycle.harvest_quantity,
            harvest_time,harvest_time+crop_cycle.shelf_life_days*interval '1 day','Harvest · Cycle '||crop_cycle.cycle_number::text);
          update public.farm_plantation_cycles set harvested_cycle_number=crop_cycle.cycle_number,last_harvested_at=harvest_time,updated_at=now()
            where id=crop_cycle.id returning * into crop_cycle;
          processed_count:=processed_count+1;
        end if;
      end if;
      exit when device_now<harvest_time+interval '5 days';
      update public.farm_plantation_cycles set cycle_started_at=harvest_time+interval '5 days',cycle_number=crop_cycle.cycle_number+1,harvested_cycle_number=0,updated_at=now()
        where id=crop_cycle.id returning * into crop_cycle;
    end loop;
  end loop;
  return processed_count;
end $$;
revoke all on function public.advance_farm_plantation_cycles(timestamptz) from public,anon;
grant execute on function public.advance_farm_plantation_cycles(timestamptz) to authenticated;

-- Attach each sold quantity to its source set so cancellation can restore that same set.
create or replace function public.restore_farm_stock_allocations_on_cancel()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare allocation record; source_set public.farm_product_stock_batches; product_lock record; missing_item record;
begin
  if old.status is distinct from new.status and new.status='Cancelled' then
    for product_lock in select distinct oi.product_id from public.farm_order_stock_allocations a join public.farm_order_items oi on oi.id=a.order_item_id where a.order_id=new.id and a.restored_at is null order by oi.product_id loop
      perform p.id from public.farm_products p where p.id=product_lock.product_id for update;
    end loop;
    for allocation in select a.* from public.farm_order_stock_allocations a where a.order_id=new.id and a.restored_at is null for update loop
      select * into source_set from public.farm_product_stock_batches b where b.id=allocation.stock_batch_id for update;
      if found then
        if source_set.dumped_at is null then
          update public.farm_product_stock_batches set remaining_quantity=remaining_quantity+allocation.quantity where id=source_set.id;
        else
          insert into public.farm_product_stock_batches(organization_id,product_id,cycle_number,quantity,remaining_quantity,harvested_at,expires_at,set_label)
          values(source_set.organization_id,source_set.product_id,source_set.cycle_number,allocation.quantity,allocation.quantity,now(),source_set.expires_at,'Returned · '||source_set.set_label);
        end if;
      end if;
      update public.farm_order_stock_allocations set restored_at=now() where id=allocation.id;
    end loop;
    -- Orders created before stock-set tracking have no source allocations. Keep their
    -- returned quantities sellable as dated sets when one of those orders is cancelled.
    for missing_item in
      select oi.product_id,oi.quantity,p.organization_id,coalesce(c.shelf_life_days,210) as shelf_life_days
      from public.farm_order_items oi
      join public.farm_products p on p.id=oi.product_id
      left join public.farm_plantation_cycles c on c.product_id=oi.product_id
      where oi.order_id=new.id
        and not exists(select 1 from public.farm_order_stock_allocations a where a.order_item_id=oi.id)
    loop
      insert into public.farm_product_stock_batches(organization_id,product_id,cycle_number,quantity,remaining_quantity,harvested_at,expires_at,set_label)
      values(missing_item.organization_id,missing_item.product_id,0,missing_item.quantity,missing_item.quantity,now(),
        now()+missing_item.shelf_life_days*interval '1 day','Returned · cancelled order');
    end loop;
  end if;
  return new;
end $$;
revoke all on function public.restore_farm_stock_allocations_on_cancel() from public,anon,authenticated;
drop trigger if exists farm_order_restore_stock_sets on public.farm_orders;
create trigger farm_order_restore_stock_sets after update of status on public.farm_orders
for each row execute function public.restore_farm_stock_allocations_on_cancel();

-- Replace checkout so availability and FIFO set deductions are enforced atomically in the database.
create or replace function public.place_farm_customer_order_v3(order_items jsonb,delivery_address_id uuid,payment_choice text,method_choice text default 'cod')
returns table(id uuid,order_number text,status text,total_amount numeric,delivery_fee numeric,payment_method text,payment_status text,created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  customer uuid:=auth.uid(); item jsonb; product public.farm_products; saved_address public.farm_customer_addresses; new_order public.farm_orders;
  qty numeric; qty_left numeric; take_qty numeric; subtotal numeric:=0; fee numeric:=100; method text; initial_status text; initial_payment_status text;
  order_org uuid; new_order_item_id uuid; stock_set public.farm_product_stock_batches; available_qty numeric;
begin
  if customer is null then raise exception 'Sign in before placing an order'; end if;
  if not exists(select 1 from public.farm_customers c where c.id=customer) then raise exception 'Customer profile is missing'; end if;
  select * into saved_address from public.farm_customer_addresses a where a.id=delivery_address_id and a.customer_id=customer for share;
  if not found then raise exception 'Choose a saved delivery address before placing an order'; end if;
  if jsonb_typeof(order_items)<>'array' or jsonb_array_length(order_items)=0 then raise exception 'Cart is empty'; end if;
  if payment_choice not in ('cod','online') then raise exception 'Choose cash on delivery or online payment'; end if;
  if payment_choice='online' and method_choice not in ('gcash','paymaya','card_debit','card_credit') then raise exception 'Choose GCash, Maya, debit card, or credit card'; end if;
  method:=case when payment_choice='cod' then 'cod' else method_choice end;
  initial_status:=case when payment_choice='cod' then 'Placed' else 'Awaiting payment' end;
  initial_payment_status:=case when payment_choice='cod' then 'cod_due' else 'pending' end;
  select p.organization_id into strict order_org from public.farm_products p
    where p.id=(select (value->>'product_id')::uuid from jsonb_array_elements(order_items) limit 1) and p.active;
  insert into public.farm_orders(organization_id,customer_id,status,total_amount,delivery_fee,payment_method,payment_status,delivery_address_label,delivery_address,
    delivery_province,delivery_city_municipality,delivery_barangay,delivery_street_subdivision,delivery_house_block_lot)
  values(order_org,customer,initial_status,0,fee,method,initial_payment_status,saved_address.label,
    concat_ws(', ',saved_address.delivery_house_block_lot,saved_address.delivery_street_subdivision,saved_address.delivery_barangay,saved_address.delivery_city_municipality,saved_address.delivery_province),
    saved_address.delivery_province,saved_address.delivery_city_municipality,saved_address.delivery_barangay,saved_address.delivery_street_subdivision,saved_address.delivery_house_block_lot)
  returning * into new_order;
  for item in select value from jsonb_array_elements(order_items) order by (value->>'product_id')::uuid,value->>'product_form' loop
    qty:=nullif(item->>'quantity','')::numeric;
    if qty is null or qty<=0 then raise exception 'Quantity must be positive'; end if;
    select * into product from public.farm_products fp where fp.id=(item->>'product_id')::uuid and fp.active for update;
    if not found or product.organization_id<>new_order.organization_id then raise exception 'A selected crop is unavailable'; end if;
    available_qty:=public.farm_product_available_quantity(product.id);
    if available_qty<qty or product.stock_quantity<qty then raise exception 'Not enough safe-to-sell stock for %',product.name; end if;
    update public.farm_products set stock_quantity=stock_quantity-qty where farm_products.id=product.id;
    insert into public.farm_order_items(order_id,product_id,product_form,quantity,unit_price)
      values(new_order.id,product.id,coalesce(item->>'product_form','raw'),qty,product.price) returning id into new_order_item_id;
    qty_left:=qty;
    for stock_set in select b.* from public.farm_product_stock_batches b
      where b.product_id=product.id and b.dumped_at is null and b.remaining_quantity>0 and b.expires_at>now()+interval '14 days'
      order by b.expires_at,b.harvested_at for update of b
    loop
      exit when qty_left<=0;
      take_qty:=least(qty_left,stock_set.remaining_quantity);
      update public.farm_product_stock_batches set remaining_quantity=remaining_quantity-take_qty where id=stock_set.id;
      insert into public.farm_order_stock_allocations(order_id,order_item_id,stock_batch_id,quantity)
        values(new_order.id,new_order_item_id,stock_set.id,take_qty);
      qty_left:=qty_left-take_qty;
    end loop;
    if qty_left>0 then raise exception 'Safe-to-sell crop sets changed. Refresh the catalog and try again.'; end if;
    subtotal:=subtotal+qty*product.price;
  end loop;
  update public.farm_orders set total_amount=subtotal+fee where farm_orders.id=new_order.id returning * into new_order;
  return query select new_order.id,new_order.order_number,new_order.status,new_order.total_amount,new_order.delivery_fee,new_order.payment_method,new_order.payment_status,new_order.created_at;
end $$;
revoke all on function public.place_farm_customer_order_v2(jsonb,uuid,text,text) from public,anon,authenticated;
revoke all on function public.place_farm_customer_order_v3(jsonb,uuid,text,text) from public,anon;
grant execute on function public.place_farm_customer_order_v3(jsonb,uuid,text,text) to authenticated;
notify pgrst,'reload schema';
