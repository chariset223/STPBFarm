-- S.T.P.B Crop & Plant Farm: fresh-project schema for both Charise portals.
-- Run this once in a NEW Supabase project's SQL Editor. Do not run Craft Paper SQL files.
create extension if not exists pgcrypto;

create table public.farm_organizations (
  id uuid primary key default gen_random_uuid(), name text not null,
  created_at timestamptz not null default now()
);
insert into public.farm_organizations(name) values ('S.T.P.B Crop & Plant Farm');

create table public.user_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  organization_id uuid not null references public.farm_organizations(id),
  display_name text not null, email text not null,
  role text not null check(role in ('staff','supervisor','administrator')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.farm_customers (
  id uuid primary key references auth.users(id) on delete cascade,
  organization_id uuid not null references public.farm_organizations(id),
  display_name text not null, email text not null, phone text, delivery_address text,
  delivery_province text, delivery_city_municipality text, delivery_barangay text,
  delivery_street_subdivision text, delivery_house_block_lot text,
  created_at timestamptz not null default now()
);
create table public.farm_customer_addresses (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.farm_customers(id) on delete cascade,
  label text not null check(btrim(label) <> ''),
  delivery_province text not null check(btrim(delivery_province) <> ''),
  delivery_city_municipality text not null check(btrim(delivery_city_municipality) <> ''),
  delivery_barangay text not null check(btrim(delivery_barangay) <> ''),
  delivery_street_subdivision text not null check(btrim(delivery_street_subdivision) <> ''),
  delivery_house_block_lot text not null check(btrim(delivery_house_block_lot) <> ''),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.farm_products (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id),
  name text not null, category text not null default 'Crop', variety text,
  unit text not null, price numeric(12,2) not null check(price >= 0),
  stock_quantity numeric(14,3) not null default 0 check(stock_quantity >= 0),
  active boolean not null default true, created_at timestamptz not null default now()
);
create table public.farm_production_batches (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id),
  product_id uuid not null references public.farm_products(id),
  field_name text not null, planting_date date not null,
  expected_harvest_date date, expected_yield numeric(14,3) not null default 0,
  status text not null default 'Planning', assigned_staff_id uuid references public.user_profiles(id),
  created_at timestamptz not null default now()
);
create table public.farm_harvests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id),
  product_id uuid not null references public.farm_products(id),
  batch_id uuid references public.farm_production_batches(id),
  harvest_date date not null, quantity numeric(14,3) not null check(quantity > 0),
  status text not null default 'Completed', recorded_by uuid references public.user_profiles(id),
  created_at timestamptz not null default now()
);
create table public.farm_orders (
  id uuid primary key default gen_random_uuid(),
  order_number text unique not null default ('F-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,10))),
  organization_id uuid not null references public.farm_organizations(id),
  customer_id uuid not null references public.farm_customers(id),
  status text not null default 'Placed' check(status in ('Placed','Packed','Shipped','Out for delivery','Received','Cancelled')),
  total_amount numeric(14,2) not null default 0,
  delivery_address_label text, delivery_address text, delivery_province text,
  delivery_city_municipality text, delivery_barangay text,
  delivery_street_subdivision text, delivery_house_block_lot text,
  created_at timestamptz not null default now()
);
create table public.farm_order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.farm_orders(id) on delete cascade,
  product_id uuid not null references public.farm_products(id),
  product_form text not null default 'raw' check(product_form in ('raw','seeds')),
  quantity numeric(14,3) not null check(quantity > 0), unit_price numeric(12,2) not null check(unit_price >= 0),
  subtotal numeric(14,2) generated always as (quantity * unit_price) stored
);

create or replace function public.farm_employee_role(allowed text[])
returns boolean language sql stable security definer set search_path=public,pg_temp as $$
 select exists(select 1 from public.user_profiles p where p.id=(select auth.uid()) and p.is_active and p.role=any(allowed))
$$;
revoke all on function public.farm_employee_role(text[]) from public;
grant execute on function public.farm_employee_role(text[]) to authenticated;

alter table public.user_profiles enable row level security;
alter table public.farm_customers enable row level security;
alter table public.farm_customer_addresses enable row level security;
alter table public.farm_products enable row level security;
alter table public.farm_production_batches enable row level security;
alter table public.farm_harvests enable row level security;
alter table public.farm_orders enable row level security;
alter table public.farm_order_items enable row level security;

create policy profile_self_read on public.user_profiles for select to authenticated using(id=(select auth.uid()));
create policy customer_profile_self_read on public.farm_customers for select to authenticated using(id=(select auth.uid()));
create policy customer_profile_self_insert on public.farm_customers for insert to authenticated with check(id=(select auth.uid()));
create policy customer_profile_self_update on public.farm_customers for update to authenticated using(id=(select auth.uid())) with check(id=(select auth.uid()));
create policy customer_addresses_self_read on public.farm_customer_addresses for select to authenticated using(customer_id=(select auth.uid()));
create policy customer_addresses_self_insert on public.farm_customer_addresses for insert to authenticated with check(customer_id=(select auth.uid()));
create policy customer_addresses_self_update on public.farm_customer_addresses for update to authenticated using(customer_id=(select auth.uid())) with check(customer_id=(select auth.uid()));
create policy customer_addresses_self_delete on public.farm_customer_addresses for delete to authenticated using(customer_id=(select auth.uid()));
create policy employee_customer_read on public.farm_customers for select to authenticated using(organization_id=(select p.organization_id from public.user_profiles p where p.id=(select auth.uid())) and public.farm_employee_role(array['staff','supervisor','administrator']));
create policy catalog_read_active_anon on public.farm_products for select to anon using(active);
create policy catalog_read_active_authenticated on public.farm_products for select to authenticated using(active or public.farm_employee_role(array['staff','supervisor','administrator']));
create policy crop_admin_manage on public.farm_products for all to authenticated using(public.farm_employee_role(array['administrator','supervisor'])) with check(public.farm_employee_role(array['administrator','supervisor']));
create policy batch_employee_read on public.farm_production_batches for select to authenticated using(assigned_staff_id=(select auth.uid()) or public.farm_employee_role(array['supervisor','administrator']));
create policy batch_supervisor_insert on public.farm_production_batches for insert to authenticated with check(public.farm_employee_role(array['supervisor','administrator']));
create policy batch_supervisor_update on public.farm_production_batches for update to authenticated using(public.farm_employee_role(array['supervisor','administrator'])) with check(public.farm_employee_role(array['supervisor','administrator']));
create policy harvest_employee_read on public.farm_harvests for select to authenticated using(recorded_by=(select auth.uid()) or public.farm_employee_role(array['supervisor','administrator']));
create policy harvest_employee_insert on public.farm_harvests for insert to authenticated with check(public.farm_employee_role(array['staff','supervisor','administrator']) and recorded_by=(select auth.uid()));
create policy harvest_supervisor_update on public.farm_harvests for update to authenticated using(public.farm_employee_role(array['supervisor','administrator'])) with check(public.farm_employee_role(array['supervisor','administrator']));
create policy orders_customer_read on public.farm_orders for select to authenticated using(customer_id=(select auth.uid()) or (organization_id=(select p.organization_id from public.user_profiles p where p.id=(select auth.uid())) and public.farm_employee_role(array['staff','supervisor','administrator'])));
create policy orders_employee_update on public.farm_orders for update to authenticated using(public.farm_employee_role(array['supervisor','administrator'])) with check(public.farm_employee_role(array['supervisor','administrator']));
create policy order_items_customer_employee_read on public.farm_order_items for select to authenticated using(exists(select 1 from public.farm_orders o where o.id=order_id and (o.customer_id=(select auth.uid()) or (public.farm_employee_role(array['staff','supervisor','administrator']) and o.organization_id=(select p.organization_id from public.user_profiles p where p.id=(select auth.uid()))))));

grant select on public.farm_products to anon,authenticated;
grant select on public.farm_customers,public.farm_production_batches,public.farm_harvests,public.farm_orders,public.farm_order_items,public.user_profiles to authenticated;
grant select,insert,update,delete on public.farm_customer_addresses to authenticated;
grant insert,update on public.farm_customers to authenticated;
grant insert,update on public.farm_products,public.farm_production_batches,public.farm_harvests to authenticated;
grant update on public.farm_orders to authenticated;

create or replace function public.create_farm_customer_profile()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare farm_org uuid;
begin
  select id into farm_org from public.farm_organizations order by created_at limit 1;
  if farm_org is null then
    insert into public.farm_organizations(name) values('S.T.P.B Crop & Plant Farm') returning id into farm_org;
  end if;
  insert into public.farm_customers(id,organization_id,display_name,email,phone)
  values(new.id,farm_org,coalesce(new.raw_user_meta_data->>'display_name',split_part(new.email,'@',1)),new.email,new.raw_user_meta_data->>'phone')
  on conflict(id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created_farm_customer after insert on auth.users
for each row execute function public.create_farm_customer_profile();

create or replace function public.place_farm_customer_order(order_items jsonb, delivery_address_id uuid)
returns table(id uuid,order_number text,status text,total_amount numeric,created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); item jsonb; product public.farm_products; saved_address public.farm_customer_addresses; new_order public.farm_orders; qty numeric; total numeric:=0;
begin
 if customer is null then raise exception 'Sign in before placing an order'; end if;
 if not exists(select 1 from public.farm_customers c where c.id=customer) then raise exception 'Customer profile is missing'; end if;
 select * into saved_address from public.farm_customer_addresses a where a.id=delivery_address_id and a.customer_id=customer for share;
 if not found then raise exception 'Choose a saved delivery address before placing an order'; end if;
 if jsonb_typeof(order_items)<>'array' or jsonb_array_length(order_items)=0 then raise exception 'Cart is empty'; end if;
 insert into public.farm_orders(organization_id,customer_id,delivery_address_label,delivery_address,delivery_province,delivery_city_municipality,delivery_barangay,delivery_street_subdivision,delivery_house_block_lot)
 select p.organization_id,customer,saved_address.label,concat_ws(', ',saved_address.delivery_house_block_lot,saved_address.delivery_street_subdivision,saved_address.delivery_barangay,saved_address.delivery_city_municipality,saved_address.delivery_province),saved_address.delivery_province,saved_address.delivery_city_municipality,saved_address.delivery_barangay,saved_address.delivery_street_subdivision,saved_address.delivery_house_block_lot
 from public.farm_products p where p.id=(select (value->>'product_id')::uuid from jsonb_array_elements(order_items) limit 1) returning * into new_order;
 if new_order.id is null then raise exception 'Selected crop is unavailable'; end if;
 for item in select value from jsonb_array_elements(order_items) loop
   qty:=(item->>'quantity')::numeric; if qty<=0 then raise exception 'Quantity must be positive'; end if;
   select * into product from public.farm_products as fp where fp.id=(item->>'product_id')::uuid and fp.active for update;
   if not found or product.organization_id<>new_order.organization_id then raise exception 'A selected crop is unavailable'; end if;
   if product.stock_quantity<qty then raise exception 'Not enough stock for %',product.name; end if;
   update public.farm_products set stock_quantity=stock_quantity-qty where farm_products.id=product.id;
   insert into public.farm_order_items(order_id,product_id,product_form,quantity,unit_price) values(new_order.id,product.id,coalesce(item->>'product_form','raw'),qty,product.price);
   total:=total+qty*product.price;
 end loop;
 update public.farm_orders set total_amount=total where farm_orders.id=new_order.id returning * into new_order;
 return query select new_order.id,new_order.order_number,new_order.status,new_order.total_amount,new_order.created_at;
end $$;
revoke all on function public.place_farm_customer_order(jsonb,uuid) from public;
grant execute on function public.place_farm_customer_order(jsonb,uuid) to authenticated;

-- Bootstrap the first administrator after creating its Auth login; later staff profiles can be managed from Users & Account.
-- Never grant a customer the staff roles. Keep the publishable key in VITE_*; never use service_role client-side.



-- Employee roles, production/order operations, and customer service inbox.
-- Safe to run after system4-setup.sql. Does not create Auth users or change farm data.

alter table public.user_profiles
  add column if not exists is_on_duty boolean not null default false;

create or replace function public.farm_current_employee_organization()
returns uuid language sql stable security definer set search_path=public,pg_temp as $$
  select p.organization_id from public.user_profiles p
  where p.id=(select auth.uid()) and p.is_active
$$;
revoke all on function public.farm_current_employee_organization() from public, anon;
grant execute on function public.farm_current_employee_organization() to authenticated;

drop policy if exists profile_admin_read on public.user_profiles;
create policy profile_admin_read on public.user_profiles for select to authenticated
  using (organization_id = (select public.farm_current_employee_organization())
    and public.farm_employee_role(array['administrator']));

drop policy if exists crop_admin_manage on public.farm_products;
create policy crop_admin_manage on public.farm_products for all to authenticated
  using (public.farm_employee_role(array['administrator']))
  with check (public.farm_employee_role(array['administrator']));

drop policy if exists batch_supervisor_insert on public.farm_production_batches;
drop policy if exists batch_supervisor_update on public.farm_production_batches;
create policy batch_staff_insert on public.farm_production_batches for insert to authenticated
  with check (assigned_staff_id = (select auth.uid())
    and organization_id = (select p.organization_id from public.user_profiles p where p.id = (select auth.uid()))
    and public.farm_employee_role(array['staff']));

drop policy if exists harvest_supervisor_update on public.farm_harvests;
drop policy if exists harvest_employee_insert on public.farm_harvests;
create policy harvest_employee_insert on public.farm_harvests for insert to authenticated
  with check (recorded_by = (select auth.uid())
    and organization_id = (select p.organization_id from public.user_profiles p where p.id = (select auth.uid()))
    and public.farm_employee_role(array['staff']));
drop policy if exists orders_employee_update on public.farm_orders;

revoke insert, update, delete on public.farm_products from authenticated;
grant insert, update on public.farm_products to authenticated;
revoke update on public.farm_production_batches, public.farm_harvests, public.farm_orders from authenticated;

create table if not exists public.farm_service_assignment_cursor (
  organization_id uuid primary key references public.farm_organizations(id) on delete cascade,
  last_staff_id uuid references public.user_profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);
revoke all on public.farm_service_assignment_cursor from anon, authenticated;

create table if not exists public.farm_customer_service_threads (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id),
  customer_id uuid not null references public.farm_customers(id) on delete cascade,
  assigned_staff_id uuid references public.user_profiles(id) on delete set null,
  order_id uuid references public.farm_orders(id) on delete set null,
  subject text not null check (length(btrim(subject)) between 1 and 120),
  category text not null check (category in ('Order','Account','Other')),
  status text not null default 'open' check (status in ('queued','open','in_progress','resolved')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_message_at timestamptz not null default now()
);
create index if not exists farm_customer_service_threads_customer_recent
  on public.farm_customer_service_threads(customer_id, last_message_at desc);
create index if not exists farm_customer_service_threads_staff_recent
  on public.farm_customer_service_threads(assigned_staff_id, last_message_at desc);

create table if not exists public.farm_customer_service_messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.farm_customer_service_threads(id) on delete cascade,
  sender_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (length(btrim(body)) between 1 and 4000),
  created_at timestamptz not null default now()
);
create index if not exists farm_customer_service_messages_thread_time
  on public.farm_customer_service_messages(thread_id, created_at);

alter table public.farm_customer_service_threads enable row level security;
alter table public.farm_customer_service_messages enable row level security;

drop policy if exists farm_service_thread_read on public.farm_customer_service_threads;
create policy farm_service_thread_read on public.farm_customer_service_threads for select to authenticated
  using (
    customer_id = (select auth.uid())
    or (assigned_staff_id = (select auth.uid()) and public.farm_employee_role(array['staff']))
  );
drop policy if exists farm_service_message_read on public.farm_customer_service_messages;
create policy farm_service_message_read on public.farm_customer_service_messages for select to authenticated
  using (exists (
    select 1 from public.farm_customer_service_threads t
    where t.id = thread_id and (
      t.customer_id = (select auth.uid())
      or (t.assigned_staff_id = (select auth.uid()) and public.farm_employee_role(array['staff']))
    )
  ));
grant select on public.farm_customer_service_threads, public.farm_customer_service_messages to authenticated;
revoke insert, update, delete on public.farm_customer_service_threads, public.farm_customer_service_messages from authenticated;

create or replace function public.assign_next_farm_service_staff(target_organization_id uuid)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare previous_staff uuid; next_staff uuid;
begin
  insert into public.farm_service_assignment_cursor(organization_id) values(target_organization_id)
  on conflict (organization_id) do nothing;
  select last_staff_id into previous_staff from public.farm_service_assignment_cursor
    where organization_id=target_organization_id for update;
  select p.id into next_staff from public.user_profiles p
    where p.organization_id=target_organization_id and p.role='staff' and p.is_active and p.is_on_duty
      and (previous_staff is null or p.id > previous_staff)
    order by p.id limit 1;
  if next_staff is null then
    select p.id into next_staff from public.user_profiles p
      where p.organization_id=target_organization_id and p.role='staff' and p.is_active and p.is_on_duty
      order by p.id limit 1;
  end if;
  if next_staff is not null then
    update public.farm_service_assignment_cursor set last_staff_id=next_staff, updated_at=now()
      where organization_id=target_organization_id;
  end if;
  return next_staff;
end $$;
revoke all on function public.assign_next_farm_service_staff(uuid) from public, anon, authenticated;

create or replace function public.create_farm_customer_service_thread(
  thread_subject text, thread_category text, first_message text, related_order_id uuid default null
) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); customer_org uuid; staff_id uuid; new_thread public.farm_customer_service_threads;
begin
  if customer is null then raise exception 'Sign in to contact customer service'; end if;
  if length(btrim(coalesce(thread_subject,''))) not between 1 and 120 then raise exception 'Enter a subject (up to 120 characters)'; end if;
  if length(btrim(coalesce(first_message,''))) not between 1 and 4000 then raise exception 'Enter a message (up to 4000 characters)'; end if;
  if thread_category not in ('Order','Account','Other') then raise exception 'Choose a valid concern type'; end if;
  select organization_id into customer_org from public.farm_customers where id=customer;
  if customer_org is null then raise exception 'Customer profile is missing'; end if;
  if related_order_id is not null and not exists(select 1 from public.farm_orders o where o.id=related_order_id and o.customer_id=customer) then
    raise exception 'The selected order does not belong to this account';
  end if;
  if thread_category <> 'Order' and related_order_id is not null then raise exception 'Only an order concern can include an order'; end if;
  staff_id:=public.assign_next_farm_service_staff(customer_org);
  insert into public.farm_customer_service_threads(organization_id,customer_id,assigned_staff_id,order_id,subject,category,status)
    values(customer_org,customer,staff_id,related_order_id,btrim(thread_subject),thread_category,case when staff_id is null then 'queued' else 'open' end)
    returning * into new_thread;
  insert into public.farm_customer_service_messages(thread_id,sender_id,body)
    values(new_thread.id,customer,btrim(first_message));
  return jsonb_build_object('id',new_thread.id,'customer_id',new_thread.customer_id,'assigned_staff_id',new_thread.assigned_staff_id,
    'order_id',new_thread.order_id,'subject',new_thread.subject,'category',new_thread.category,'status',new_thread.status,
    'created_at',new_thread.created_at,'last_message_at',new_thread.last_message_at);
end $$;
revoke all on function public.create_farm_customer_service_thread(text,text,text,uuid) from public, anon;
grant execute on function public.create_farm_customer_service_thread(text,text,text,uuid) to authenticated;

create or replace function public.send_farm_customer_service_message(target_thread_id uuid, message_body text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_thread public.farm_customer_service_threads; sender_role text;
begin
  if current_user_id is null then raise exception 'Sign in before sending a message'; end if;
  if length(btrim(coalesce(message_body,''))) not between 1 and 4000 then raise exception 'Enter a message (up to 4000 characters)'; end if;
  select * into current_thread from public.farm_customer_service_threads where id=target_thread_id for update;
  if not found then raise exception 'Conversation not found'; end if;
  if current_thread.status='resolved' then raise exception 'This conversation is resolved; start a new concern if you need more help'; end if;
  select role into sender_role from public.user_profiles where id=current_user_id and is_active;
  if current_thread.customer_id<>current_user_id and not coalesce(sender_role='staff' and current_thread.assigned_staff_id=current_user_id,false) then
    raise exception 'You are not allowed to reply to this conversation';
  end if;
  insert into public.farm_customer_service_messages(thread_id,sender_id,body) values(target_thread_id,current_user_id,btrim(message_body));
  update public.farm_customer_service_threads set last_message_at=now(),updated_at=now(),
    status=case when status='queued' and sender_role='staff' then 'in_progress' else status end
    where id=target_thread_id;
  return target_thread_id;
end $$;
revoke all on function public.send_farm_customer_service_message(uuid,text) from public, anon;
grant execute on function public.send_farm_customer_service_message(uuid,text) to authenticated;

create or replace function public.set_farm_customer_service_status(target_thread_id uuid, next_status text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_thread public.farm_customer_service_threads;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if next_status not in ('open','in_progress','resolved') then raise exception 'Choose a valid conversation status'; end if;
  select * into current_thread from public.farm_customer_service_threads where id=target_thread_id for update;
  if not found or current_thread.assigned_staff_id<>current_user_id then raise exception 'This conversation is not assigned to you'; end if;
  if current_thread.status='resolved' and next_status<>'resolved' then raise exception 'Resolved conversations cannot be reopened'; end if;
  update public.farm_customer_service_threads set status=next_status,updated_at=now() where id=target_thread_id;
end $$;
revoke all on function public.set_farm_customer_service_status(uuid,text) from public, anon;
grant execute on function public.set_farm_customer_service_status(uuid,text) to authenticated;

create or replace function public.set_farm_staff_duty(on_duty boolean)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_profile public.user_profiles; queued record; staff_id uuid;
begin
  select * into current_profile from public.user_profiles where id=current_user_id for update;
  if not found or not current_profile.is_active or current_profile.role<>'staff' then raise exception 'Active farm staff access is required'; end if;
  update public.user_profiles set is_on_duty=on_duty where id=current_user_id;
  if not on_duty then
    update public.farm_customer_service_threads set assigned_staff_id=null,status='queued',updated_at=now()
      where assigned_staff_id=current_user_id and status in ('open','in_progress');
  end if;
  for queued in select id from public.farm_customer_service_threads where organization_id=current_profile.organization_id and status='queued' and assigned_staff_id is null order by created_at for update loop
    staff_id:=public.assign_next_farm_service_staff(current_profile.organization_id);
    if staff_id is null then exit; end if;
    update public.farm_customer_service_threads set assigned_staff_id=staff_id,status='open',updated_at=now() where id=queued.id;
  end loop;
end $$;
revoke all on function public.set_farm_staff_duty(boolean) from public, anon;
grant execute on function public.set_farm_staff_duty(boolean) to authenticated;

create or replace function public.upsert_farm_employee_profile(employee_email text, employee_name text, employee_role text, employee_active boolean default true, employee_on_duty boolean default false)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); admin_org uuid; auth_user_id uuid; profile_id uuid; queued record; staff_id uuid;
begin
  select organization_id into admin_org from public.user_profiles where id=current_user_id and role='administrator' and is_active;
  if admin_org is null then raise exception 'Administrator access is required'; end if;
  if employee_role not in ('administrator','supervisor','staff') then raise exception 'Choose a valid employee role'; end if;
  if length(btrim(coalesce(employee_name,'')))=0 or length(btrim(coalesce(employee_email,'')))=0 then raise exception 'Name and email are required'; end if;
  select id into auth_user_id from auth.users where lower(email)=lower(btrim(employee_email)) limit 1;
  if auth_user_id is null then raise exception 'Create the login in Supabase Authentication first, then assign farm access here'; end if;
  if auth_user_id=current_user_id and (employee_role<>'administrator' or not employee_active) then raise exception 'You cannot remove your own administrator access'; end if;
  insert into public.user_profiles(id,organization_id,display_name,email,role,is_active,is_on_duty)
    values(auth_user_id,admin_org,btrim(employee_name),lower(btrim(employee_email)),employee_role,coalesce(employee_active,true),employee_role='staff' and coalesce(employee_active,true) and coalesce(employee_on_duty,false))
    on conflict(id) do update set display_name=excluded.display_name,email=excluded.email,role=excluded.role,is_active=excluded.is_active,
      is_on_duty=excluded.is_on_duty where user_profiles.organization_id=admin_org
    returning id into profile_id;
  if profile_id is null then raise exception 'This account belongs to another farm organization'; end if;
  if employee_role<>'staff' or not coalesce(employee_active,true) or not coalesce(employee_on_duty,false) then
    update public.farm_customer_service_threads set assigned_staff_id=null,status='queued',updated_at=now()
      where assigned_staff_id=profile_id and status in ('open','in_progress');
  end if;
  for queued in select id from public.farm_customer_service_threads where organization_id=admin_org and status='queued' and assigned_staff_id is null order by created_at for update loop
    staff_id:=public.assign_next_farm_service_staff(admin_org);
    if staff_id is null then exit; end if;
    update public.farm_customer_service_threads set assigned_staff_id=staff_id,status='open',updated_at=now() where id=queued.id;
  end loop;
  return profile_id;
end $$;
revoke all on function public.upsert_farm_employee_profile(text,text,text,boolean,boolean) from public, anon;
grant execute on function public.upsert_farm_employee_profile(text,text,text,boolean,boolean) to authenticated;

create or replace function public.update_farm_production_stage(target_batch_id uuid, next_stage text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_batch public.farm_production_batches; stages text[]:=array['Planning','Planted','Growing','Ready for harvest','Harvested','Completed'];
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if next_stage <> all(stages) and next_stage<>'Cancelled' then raise exception 'Choose a valid production stage'; end if;
  select * into current_batch from public.farm_production_batches where id=target_batch_id and assigned_staff_id=current_user_id for update;
  if not found then raise exception 'This batch is not assigned to you'; end if;
  if current_batch.status in ('Completed','Cancelled') then raise exception 'A completed or cancelled batch cannot be changed'; end if;
  if next_stage<>'Cancelled' and array_position(stages,next_stage)<array_position(stages,current_batch.status) then raise exception 'Production stages cannot move backwards'; end if;
  update public.farm_production_batches set status=next_stage where id=target_batch_id;
end $$;
revoke all on function public.update_farm_production_stage(uuid,text) from public, anon;
grant execute on function public.update_farm_production_stage(uuid,text) to authenticated;

create or replace function public.update_farm_order_status(target_order_id uuid, next_status text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_order public.farm_orders;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if next_status not in ('Placed','Packed','Shipped','Out for delivery','Received','Cancelled') then raise exception 'Choose a valid order status'; end if;
  select * into current_order from public.farm_orders o where o.id=target_order_id and o.organization_id=(select p.organization_id from public.user_profiles p where p.id=(select auth.uid())) for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status='Awaiting payment' then raise exception 'Online payment must be confirmed before staff can process this order'; end if;
  if current_order.status='Placed' and next_status not in ('Packed','Cancelled')
    or current_order.status='Packed' and next_status not in ('Shipped','Cancelled')
    or current_order.status='Shipped' and next_status<>'Out for delivery'
    or current_order.status='Out for delivery' and next_status<>'Received'
    or current_order.status in ('Received','Cancelled') and next_status<>current_order.status then
    raise exception 'That order status transition is not allowed';
  end if;
  update public.farm_orders set status=next_status where id=target_order_id;
end $$;
revoke all on function public.update_farm_order_status(uuid,text) from public, anon;
grant execute on function public.update_farm_order_status(uuid,text) to authenticated;

-- Sales-only stocks, shared staff flags, order rejection/refunds, delivery fee, and PayMongo checkout fields.
-- Run after system4-setup.sql and employee-support-migration.sql.

-- This is a sales portal; keep older production/harvest records but remove their staff write path.
drop policy if exists batch_staff_insert on public.farm_production_batches;
drop policy if exists harvest_employee_insert on public.farm_harvests;
revoke insert, update, delete on public.farm_production_batches, public.farm_harvests from authenticated;
drop function if exists public.update_farm_production_stage(uuid,text);

alter table public.farm_products
  add column if not exists low_stock_threshold numeric(14,3) not null default 20;

create table if not exists public.farm_product_stock_flags (
  product_id uuid primary key references public.farm_products(id) on delete cascade,
  organization_id uuid not null references public.farm_organizations(id) on delete cascade,
  flagged_by uuid not null references public.user_profiles(id),
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.farm_product_stock_flags enable row level security;
drop policy if exists farm_product_stock_flags_employee_read on public.farm_product_stock_flags;
create policy farm_product_stock_flags_employee_read on public.farm_product_stock_flags for select to authenticated
  using (organization_id=(select public.farm_current_employee_organization())
    and public.farm_employee_role(array['staff','supervisor','administrator']));
grant select on public.farm_product_stock_flags to authenticated;
revoke insert, update, delete on public.farm_product_stock_flags from authenticated;

create or replace function public.flag_farm_product_stock(target_product_id uuid, should_flag boolean, flag_note text default null)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_org uuid:=public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required to flag a stock item'; end if;
  if not exists(select 1 from public.farm_products p where p.id=target_product_id and p.organization_id=current_org and p.active) then raise exception 'Product not found'; end if;
  if should_flag then
    insert into public.farm_product_stock_flags(product_id,organization_id,flagged_by,note,updated_at)
      values(target_product_id,current_org,current_user_id,nullif(btrim(coalesce(flag_note,'')),''),now())
      on conflict(product_id) do update set flagged_by=excluded.flagged_by,note=excluded.note,updated_at=now();
  else
    delete from public.farm_product_stock_flags where product_id=target_product_id and organization_id=current_org;
  end if;
end $$;
revoke all on function public.flag_farm_product_stock(uuid,boolean,text) from public,anon;
grant execute on function public.flag_farm_product_stock(uuid,boolean,text) to authenticated;

alter table public.farm_orders
  add column if not exists delivery_fee numeric(12,2) not null default 100,
  add column if not exists payment_method text not null default 'cod',
  add column if not exists payment_status text not null default 'cod_due',
  add column if not exists paymongo_checkout_session_id text,
  add column if not exists paymongo_payment_id text,
  add column if not exists paymongo_refund_id text;
alter table public.farm_orders drop constraint if exists farm_orders_status_check;
alter table public.farm_orders add constraint farm_orders_status_check
  check(status in ('Placed','Awaiting payment','Packed','Shipped','Out for delivery','Received','Cancelled','Rejected'));
alter table public.farm_orders drop constraint if exists farm_orders_payment_method_check;
alter table public.farm_orders add constraint farm_orders_payment_method_check check(payment_method in ('cod','gcash','paymaya','card_debit','card_credit','card','mock'));
alter table public.farm_orders drop constraint if exists farm_orders_payment_status_check;
alter table public.farm_orders add constraint farm_orders_payment_status_check
  check(payment_status in ('pending','cod_due','paid','refund_pending','refund_failed','refunded','cod_cancelled','payment_failed'));
alter table public.farm_orders drop constraint if exists farm_orders_delivery_fee_check;
alter table public.farm_orders add constraint farm_orders_delivery_fee_check check(delivery_fee>=0);

create or replace function public.place_farm_customer_order_v2(order_items jsonb, delivery_address_id uuid, payment_choice text, method_choice text default 'cod')
returns table(id uuid,order_number text,status text,total_amount numeric,delivery_fee numeric,payment_method text,payment_status text,created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); item jsonb; product public.farm_products; saved_address public.farm_customer_addresses; new_order public.farm_orders; qty numeric; subtotal numeric:=0; fee numeric:=100; method text; initial_status text; initial_payment_status text; order_org uuid;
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
  insert into public.farm_orders(organization_id,customer_id,status,total_amount,delivery_fee,payment_method,payment_status,
    delivery_address_label,delivery_address,delivery_province,delivery_city_municipality,delivery_barangay,delivery_street_subdivision,delivery_house_block_lot)
    values(order_org,customer,initial_status,0,fee,method,initial_payment_status,saved_address.label,
      concat_ws(', ',saved_address.delivery_house_block_lot,saved_address.delivery_street_subdivision,saved_address.delivery_barangay,saved_address.delivery_city_municipality,saved_address.delivery_province),
      saved_address.delivery_province,saved_address.delivery_city_municipality,saved_address.delivery_barangay,saved_address.delivery_street_subdivision,saved_address.delivery_house_block_lot)
    returning * into new_order;
  for item in select value from jsonb_array_elements(order_items) loop
    qty:=(item->>'quantity')::numeric;
    if qty<=0 then raise exception 'Quantity must be positive'; end if;
    select * into product from public.farm_products as fp where fp.id=(item->>'product_id')::uuid and fp.active for update;
    if not found or product.organization_id<>new_order.organization_id then raise exception 'A selected crop is unavailable'; end if;
    if product.stock_quantity<qty then raise exception 'Not enough stock for %',product.name; end if;
    update public.farm_products set stock_quantity=stock_quantity-qty where farm_products.id=product.id;
    insert into public.farm_order_items(order_id,product_id,product_form,quantity,unit_price) values(new_order.id,product.id,coalesce(item->>'product_form','raw'),qty,product.price);
    subtotal:=subtotal+qty*product.price;
  end loop;
  update public.farm_orders set total_amount=subtotal+fee where farm_orders.id=new_order.id returning * into new_order;
  return query select new_order.id,new_order.order_number,new_order.status,new_order.total_amount,new_order.delivery_fee,new_order.payment_method,new_order.payment_status,new_order.created_at;
end $$;
revoke all on function public.place_farm_customer_order_v2(jsonb,uuid,text,text) from public,anon;
grant execute on function public.place_farm_customer_order_v2(jsonb,uuid,text,text) to authenticated;
revoke all on function public.place_farm_customer_order(jsonb,uuid) from public,anon,authenticated;

create or replace function public.reject_farm_order(target_order_id uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare current_order public.farm_orders; current_org uuid:=public.farm_current_employee_organization(); refund_required boolean;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  select * into current_order from public.farm_orders where id=target_order_id and organization_id=current_org for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status='Awaiting payment' then raise exception 'Online payment must be confirmed before staff can process this order'; end if;
  if current_order.status not in ('Placed','Packed') then raise exception 'Only unfulfilled orders can be rejected'; end if;
  if current_order.payment_status not in ('paid','cod_due') then raise exception 'Payment is still pending or already handled; refresh the order before rejecting it'; end if;
  refund_required:=current_order.payment_status='paid';
  update public.farm_orders set status='Rejected',payment_status=case when refund_required then 'refund_pending' else 'cod_cancelled' end where id=target_order_id;
  return jsonb_build_object('refund_required',refund_required,'order_number',current_order.order_number);
end $$;
revoke all on function public.reject_farm_order(uuid) from public,anon;
grant execute on function public.reject_farm_order(uuid) to authenticated;

-- Add fee and payment fields to the existing order history UI and return flow.

-- Disable stock-history capture if an earlier chart version installed it; preserve any existing history.
drop trigger if exists farm_products_stock_movement on public.farm_products;
drop function if exists public.log_farm_product_stock_movement();

-- Demonstration checkout only: records mock attempts, never contacts a payment provider.
alter table public.farm_orders drop constraint if exists farm_orders_payment_method_check;
alter table public.farm_orders add constraint farm_orders_payment_method_check check(payment_method in ('cod','gcash','paymaya','card_debit','card_credit','card','mock'));
alter table public.farm_orders drop constraint if exists farm_orders_payment_status_check;
alter table public.farm_orders add constraint farm_orders_payment_status_check check(payment_status in ('pending','cod_due','paid','refund_pending','refund_failed','refunded','cod_cancelled','payment_failed','demo_paid','demo_refunded'));

create or replace function public.place_farm_customer_order_v2(order_items jsonb, delivery_address_id uuid, payment_choice text, method_choice text default 'cod')
returns table(id uuid,order_number text,status text,total_amount numeric,delivery_fee numeric,payment_method text,payment_status text,created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); item jsonb; product public.farm_products; saved_address public.farm_customer_addresses; new_order public.farm_orders; qty numeric; subtotal numeric:=0; fee numeric:=100; method text; initial_status text; initial_payment_status text; order_org uuid;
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
  insert into public.farm_orders(organization_id,customer_id,status,total_amount,delivery_fee,payment_method,payment_status,
    delivery_address_label,delivery_address,delivery_province,delivery_city_municipality,delivery_barangay,delivery_street_subdivision,delivery_house_block_lot)
    values(order_org,customer,initial_status,0,fee,method,initial_payment_status,saved_address.label,
      concat_ws(', ',saved_address.delivery_house_block_lot,saved_address.delivery_street_subdivision,saved_address.delivery_barangay,saved_address.delivery_city_municipality,saved_address.delivery_province),
      saved_address.delivery_province,saved_address.delivery_city_municipality,saved_address.delivery_barangay,saved_address.delivery_street_subdivision,saved_address.delivery_house_block_lot)
    returning * into new_order;
  for item in select value from jsonb_array_elements(order_items) loop
    qty:=(item->>'quantity')::numeric;
    if qty<=0 then raise exception 'Quantity must be positive'; end if;
    select * into product from public.farm_products as fp where fp.id=(item->>'product_id')::uuid and fp.active for update;
    if not found or product.organization_id<>new_order.organization_id then raise exception 'A selected crop is unavailable'; end if;
    if product.stock_quantity<qty then raise exception 'Not enough stock for %',product.name; end if;
    update public.farm_products set stock_quantity=stock_quantity-qty where farm_products.id=product.id;
    insert into public.farm_order_items(order_id,product_id,product_form,quantity,unit_price) values(new_order.id,product.id,coalesce(item->>'product_form','raw'),qty,product.price);
    subtotal:=subtotal+qty*product.price;
  end loop;
  update public.farm_orders set total_amount=subtotal+fee where farm_orders.id=new_order.id returning * into new_order;
  return query select new_order.id,new_order.order_number,new_order.status,new_order.total_amount,new_order.delivery_fee,new_order.payment_method,new_order.payment_status,new_order.created_at;
end $$;
revoke all on function public.place_farm_customer_order_v2(jsonb,uuid,text,text) from public,anon;
grant execute on function public.place_farm_customer_order_v2(jsonb,uuid,text,text) to authenticated;
revoke all on function public.place_farm_customer_order(jsonb,uuid) from public,anon,authenticated;

create table if not exists public.farm_payment_transactions (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.farm_orders(id) on delete cascade,
  customer_id uuid not null references public.farm_customers(id) on delete cascade,
  amount numeric(12,2) not null check(amount>=0),
  provider text not null default 'simulation' check(provider='simulation'),
  payment_method text not null check(payment_method in ('gcash','paymaya','card_debit','card_credit')),
  status text not null check(status in ('succeeded','failed','cancelled')),
  provider_reference text not null unique default ('DEMO-'||replace(gen_random_uuid()::text,'-','')),
  created_at timestamptz not null default now()
);
-- Expand constraints from earlier demo versions without rewriting existing transaction rows.
alter table public.farm_payment_transactions alter column provider set default 'simulation';
alter table public.farm_payment_transactions alter column payment_method drop default;
alter table public.farm_payment_transactions drop constraint if exists farm_payment_transactions_provider_check;
alter table public.farm_payment_transactions add constraint farm_payment_transactions_provider_check
  check(provider in ('simulation','mock'));
alter table public.farm_payment_transactions drop constraint if exists farm_payment_transactions_payment_method_check;
alter table public.farm_payment_transactions add constraint farm_payment_transactions_payment_method_check
  check(payment_method in ('gcash','paymaya','card_debit','card_credit','mock'));
alter table public.farm_payment_transactions drop constraint if exists farm_payment_transactions_status_check;
alter table public.farm_payment_transactions add constraint farm_payment_transactions_status_check
  check(status in ('succeeded','failed','cancelled','refunded'));
alter table public.farm_payment_transactions enable row level security;
drop policy if exists farm_payment_transactions_customer_read on public.farm_payment_transactions;
create policy farm_payment_transactions_customer_read on public.farm_payment_transactions
  for select to authenticated using(customer_id=(select auth.uid()));
revoke all on public.farm_payment_transactions from public,anon;
grant select on public.farm_payment_transactions to authenticated;

create or replace function public.record_farm_mock_payment(target_order_id uuid, payment_result text, selected_method text)
returns table(payment_transaction_id uuid, order_number text, payment_status text, total_amount numeric)
language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); current_order public.farm_orders; new_transaction uuid;
begin
  if customer is null then raise exception 'Sign in before completing demo payment'; end if;
  if payment_result not in ('succeeded','failed','cancelled') then raise exception 'Choose a valid demo payment result'; end if;
  if selected_method not in ('gcash','paymaya','card_debit','card_credit') then raise exception 'Choose a supported payment method'; end if;
  select * into current_order from public.farm_orders o
    where o.id=target_order_id and o.customer_id=customer for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status<>'Awaiting payment' or current_order.payment_status<>'pending' or current_order.payment_method<>selected_method then
    raise exception 'This order is no longer awaiting demo payment';
  end if;
  insert into public.farm_payment_transactions(order_id,customer_id,amount,provider,payment_method,status)
    values(current_order.id,customer,current_order.total_amount,'simulation',selected_method,payment_result)
    returning id into new_transaction;
  if payment_result='succeeded' then
    update public.farm_orders set status='Placed',payment_status='demo_paid'
      where id=current_order.id;
  end if;
  return query select new_transaction,current_order.order_number,
    case when payment_result='succeeded' then 'demo_paid' else 'pending' end,
    current_order.total_amount;
end $$;
revoke all on function public.record_farm_mock_payment(uuid,text,text) from public,anon;
grant execute on function public.record_farm_mock_payment(uuid,text,text) to authenticated;

create or replace function public.update_farm_pending_payment(target_order_id uuid, payment_choice text, selected_method text default 'cod')
returns table(id uuid,order_number text,status text,total_amount numeric,payment_method text,payment_status text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); current_order public.farm_orders;
begin
  if customer is null then raise exception 'Sign in to update checkout'; end if;
  if payment_choice not in ('cod','online') then raise exception 'Choose a valid payment option'; end if;
  if payment_choice='online' and selected_method not in ('gcash','paymaya','card_debit','card_credit') then raise exception 'Choose a valid payment method'; end if;
  select * into current_order from public.farm_orders o where o.id=target_order_id and o.customer_id=customer for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status<>'Awaiting payment' or current_order.payment_status<>'pending' then raise exception 'This order is no longer waiting for payment'; end if;
  if payment_choice='cod' then
    update public.farm_orders set status='Placed',payment_status='cod_due',payment_method='cod'
      where farm_orders.id=current_order.id returning * into current_order;
  else
    update public.farm_orders set payment_method=selected_method where farm_orders.id=current_order.id returning * into current_order;
  end if;
  return query select current_order.id,current_order.order_number,current_order.status,current_order.total_amount,current_order.payment_method,current_order.payment_status;
end $$;
revoke all on function public.update_farm_pending_payment(uuid,text,text) from public,anon;
grant execute on function public.update_farm_pending_payment(uuid,text,text) to authenticated;

create or replace function public.update_farm_order_status(target_order_id uuid, next_status text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_order public.farm_orders;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if next_status not in ('Placed','Packed','Shipped','Out for delivery','Received','Cancelled') then raise exception 'Choose a valid order status'; end if;
  select * into current_order from public.farm_orders o
    where o.id=target_order_id and o.organization_id=(select p.organization_id from public.user_profiles p where p.id=(select auth.uid())) for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status='Awaiting payment' then raise exception 'Payment must be completed before staff can process this order'; end if;
  if current_order.status='Placed' and next_status not in ('Packed','Cancelled')
    or current_order.status='Packed' and next_status not in ('Shipped','Cancelled')
    or current_order.status='Shipped' and next_status<>'Out for delivery'
    or current_order.status='Out for delivery' and next_status<>'Received'
    or current_order.status in ('Received','Cancelled') and next_status<>current_order.status then
    raise exception 'That order status transition is not allowed';
  end if;
  update public.farm_orders set status=next_status where id=target_order_id;
end $$;
revoke all on function public.update_farm_order_status(uuid,text) from public,anon;
grant execute on function public.update_farm_order_status(uuid,text) to authenticated;

create or replace function public.reject_farm_order(target_order_id uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare current_order public.farm_orders; current_org uuid:=public.farm_current_employee_organization(); refund_required boolean;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  select * into current_order from public.farm_orders where id=target_order_id and organization_id=current_org for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status not in ('Placed','Packed') then raise exception 'Only unfulfilled orders can be rejected'; end if;
  if current_order.payment_status not in ('paid','cod_due','demo_paid') then raise exception 'Payment is still pending or already handled; refresh the order before rejecting it'; end if;
  refund_required:=current_order.payment_status='paid';
  update public.farm_orders set status='Rejected',payment_status=case when refund_required then 'refund_pending' when current_order.payment_status='demo_paid' then 'demo_refunded' else 'cod_cancelled' end where id=target_order_id;
  return jsonb_build_object('refund_required',refund_required,'order_number',current_order.order_number);
end $$;
revoke all on function public.reject_farm_order(uuid) from public,anon;
grant execute on function public.reject_farm_order(uuid) to authenticated;

-- Customer self-cancellation: customers can cancel their own confirmed orders before shipment.
-- Run once in the Supabase SQL Editor for existing projects. Included in system4-setup.sql for new projects.
create or replace function public.cancel_own_farm_order(target_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $
declare
  customer uuid:=auth.uid();
  current_order public.farm_orders;
  refund_transaction_id uuid;
  refund_pending boolean:=false;
  refund_recorded boolean:=false;
begin
  if customer is null then raise exception 'Sign in before cancelling an order'; end if;

  select * into current_order
  from public.farm_orders
  where id=target_order_id and customer_id=customer
  for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status not in ('Placed','Packed') then
    raise exception 'An order can only be cancelled before it ships';
  end if;
  if current_order.payment_status not in ('paid','demo_paid','cod_due') then
    raise exception 'This order payment has already been handled';
  end if;

  if current_order.payment_status='paid' then
    update public.farm_orders set status='Cancelled',payment_status='refund_pending'
      where id=current_order.id;
    refund_pending:=true;
  elsif current_order.payment_status='demo_paid' then
    insert into public.farm_payment_transactions(order_id,customer_id,amount,provider,payment_method,status)
    values(
      current_order.id,
      customer,
      current_order.total_amount,
      'simulation',
      case when current_order.payment_method in ('gcash','paymaya','card_debit','card_credit') then current_order.payment_method else 'card_credit' end,
      'refunded'
    ) returning id into refund_transaction_id;
    update public.farm_orders set status='Cancelled',payment_status='demo_refunded'
      where id=current_order.id;
    refund_recorded:=true;
  else
    update public.farm_orders set status='Cancelled',payment_status='cod_cancelled'
      where id=current_order.id;
  end if;

  update public.farm_products p
  set stock_quantity=p.stock_quantity+items.quantity
  from (
    select product_id,sum(quantity) as quantity
    from public.farm_order_items
    where order_id=current_order.id
    group by product_id
  ) items
  where p.id=items.product_id and p.organization_id=current_order.organization_id;

  return jsonb_build_object(
    'order_number',current_order.order_number,
    'refund_pending',refund_pending,
    'refund_recorded',refund_recorded,
    'refund_transaction_id',refund_transaction_id
  );
end;
$;
revoke all on function public.cancel_own_farm_order(uuid) from public,anon;
grant execute on function public.cancel_own_farm_order(uuid) to authenticated;

-- Staff cancellation and refund records for placed, packed, shipped, out-for-delivery,
-- and payment-pending orders. Cancellation restores inventory exactly once.
alter table public.farm_payment_transactions drop constraint if exists farm_payment_transactions_status_check;
alter table public.farm_payment_transactions add constraint farm_payment_transactions_status_check
  check(status in ('succeeded','failed','cancelled','refunded'));

-- Staff cancellation, refund records, stock return, and customer inbox notice.
alter table public.farm_payment_transactions drop constraint if exists farm_payment_transactions_status_check;
alter table public.farm_payment_transactions add constraint farm_payment_transactions_status_check
  check(status in ('succeeded','failed','cancelled','refunded'));

drop function if exists public.cancel_farm_order(uuid);
create or replace function public.cancel_farm_order(target_order_id uuid, cancellation_reason text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare
  current_order public.farm_orders;
  current_org uuid:=public.farm_current_employee_organization();
  current_staff uuid:=auth.uid();
  demo_refund_id uuid;
  outcome jsonb;
  refund_note text;
  service_thread public.farm_customer_service_threads;
  service_message text;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if length(btrim(coalesce(cancellation_reason,''))) not between 5 and 1000 then
    raise exception 'Enter a cancellation reason between 5 and 1000 characters';
  end if;
  select * into current_order from public.farm_orders
    where id=target_order_id and organization_id=current_org for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status not in ('Awaiting payment','Placed','Packed','Shipped','Out for delivery') then
    raise exception 'Only undelivered orders can be cancelled';
  end if;
  if current_order.payment_status not in ('paid','demo_paid','cod_due','pending') then
    raise exception 'Order payment is already handled';
  end if;

  if current_order.payment_status='paid' then
    update public.farm_orders set status='Cancelled',payment_status='refund_pending' where id=current_order.id;
    outcome:=jsonb_build_object('refund_required',true,'demo_refund_issued',false);
    refund_note:='The payment refund is being processed.';
  elsif current_order.payment_status='demo_paid' then
    insert into public.farm_payment_transactions(order_id,customer_id,amount,provider,payment_method,status)
      values(current_order.id,current_order.customer_id,current_order.total_amount,'simulation',current_order.payment_method,'refunded')
      returning id into demo_refund_id;
    update public.farm_orders set status='Cancelled',payment_status='demo_refunded' where id=current_order.id;
    outcome:=jsonb_build_object('refund_required',false,'demo_refund_issued',true,'refund_transaction_id',demo_refund_id);
    refund_note:='A payment refund has been recorded.';
  elsif current_order.payment_status='cod_due' then
    update public.farm_orders set status='Cancelled',payment_status='cod_cancelled' where id=current_order.id;
    outcome:=jsonb_build_object('refund_required',false,'demo_refund_issued',false);
    refund_note:='No payment refund was due.';
  else
    update public.farm_orders set status='Cancelled',payment_status='payment_failed' where id=current_order.id;
    outcome:=jsonb_build_object('refund_required',false,'demo_refund_issued',false,'payment_cancelled',true);
    refund_note:='The pending payment was cancelled.';
  end if;

  update public.farm_products p
     set stock_quantity=p.stock_quantity+items.quantity
    from (select product_id,sum(quantity) as quantity from public.farm_order_items
           where order_id=current_order.id group by product_id) items
   where p.id=items.product_id;

  service_message:=format('Order %s was cancelled by farm staff.%sReason: %s%s%s',
    current_order.order_number,E'\n',btrim(cancellation_reason),E'\n',refund_note);
  select * into service_thread from public.farm_customer_service_threads t
    where t.order_id=current_order.id and t.status in ('queued','open','in_progress')
    order by t.last_message_at desc limit 1 for update;
  if found then
    insert into public.farm_customer_service_messages(thread_id,sender_id,body)
      values(service_thread.id,current_staff,service_message);
    update public.farm_customer_service_threads set last_message_at=now(),updated_at=now(),
      assigned_staff_id=coalesce(assigned_staff_id,current_staff),
      status=case when assigned_staff_id is null then 'open' else status end
      where id=service_thread.id;
  else
    insert into public.farm_customer_service_threads(organization_id,customer_id,assigned_staff_id,order_id,subject,category,status)
      values(current_order.organization_id,current_order.customer_id,current_staff,current_order.id,
        left('Order cancellation: '||current_order.order_number,120),'Order','open')
      returning * into service_thread;
    insert into public.farm_customer_service_messages(thread_id,sender_id,body)
      values(service_thread.id,current_staff,service_message);
    update public.farm_customer_service_threads set last_message_at=now(),updated_at=now() where id=service_thread.id;
  end if;

  return outcome||jsonb_build_object('order_number',current_order.order_number,'service_thread_id',service_thread.id);
end $$;
revoke all on function public.cancel_farm_order(uuid,text) from public,anon;
grant execute on function public.cancel_farm_order(uuid,text) to authenticated;

-- Updated conversation behavior; kept here for fresh installs.
-- Generic customer conversations and staff replies, including resolved threads.
-- Existing categories remain stored for compatibility, but new concerns are saved as Other.
create or replace function public.create_farm_customer_service_thread(
  thread_subject text, thread_category text, first_message text, related_order_id uuid default null
) returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); customer_org uuid; staff_id uuid; new_thread public.farm_customer_service_threads;
begin
  if customer is null then raise exception 'Sign in to contact customer service'; end if;
  if length(btrim(coalesce(thread_subject,''))) not between 1 and 120 then raise exception 'Enter a subject (up to 120 characters)'; end if;
  if length(btrim(coalesce(first_message,''))) not between 1 and 4000 then raise exception 'Enter a message (up to 4000 characters)'; end if;
  select organization_id into customer_org from public.farm_customers where id=customer;
  if customer_org is null then raise exception 'Customer profile is missing'; end if;
  if related_order_id is not null and not exists(select 1 from public.farm_orders o where o.id=related_order_id and o.customer_id=customer) then
    raise exception 'The selected order does not belong to this account';
  end if;
  staff_id:=public.assign_next_farm_service_staff(customer_org);
  insert into public.farm_customer_service_threads(organization_id,customer_id,assigned_staff_id,order_id,subject,category,status)
    values(customer_org,customer,staff_id,related_order_id,btrim(thread_subject),'Other',case when staff_id is null then 'queued' else 'open' end)
    returning * into new_thread;
  insert into public.farm_customer_service_messages(thread_id,sender_id,body)
    values(new_thread.id,customer,btrim(first_message));
  update public.farm_customer_service_threads set last_message_at=now(),updated_at=now() where id=new_thread.id;
  return jsonb_build_object('id',new_thread.id,'customer_id',new_thread.customer_id,'assigned_staff_id',new_thread.assigned_staff_id,
    'order_id',new_thread.order_id,'subject',new_thread.subject,'category',new_thread.category,'status',new_thread.status,
    'created_at',new_thread.created_at,'last_message_at',now());
end $$;
revoke all on function public.create_farm_customer_service_thread(text,text,text,uuid) from public,anon;
grant execute on function public.create_farm_customer_service_thread(text,text,text,uuid) to authenticated;

create or replace function public.send_farm_customer_service_message(target_thread_id uuid, message_body text)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_thread public.farm_customer_service_threads; sender_role text;
begin
  if current_user_id is null then raise exception 'Sign in before sending a message'; end if;
  if length(btrim(coalesce(message_body,''))) not between 1 and 4000 then raise exception 'Enter a message (up to 4000 characters)'; end if;
  select * into current_thread from public.farm_customer_service_threads where id=target_thread_id for update;
  if not found then raise exception 'Conversation not found'; end if;
  select role into sender_role from public.user_profiles where id=current_user_id and is_active;
  if current_thread.customer_id<>current_user_id and not coalesce(sender_role='staff' and current_thread.assigned_staff_id=current_user_id,false) then
    raise exception 'You are not allowed to reply to this conversation';
  end if;
  insert into public.farm_customer_service_messages(thread_id,sender_id,body) values(target_thread_id,current_user_id,btrim(message_body));
  update public.farm_customer_service_threads set last_message_at=now(),updated_at=now(),
    status=case when status='resolved' and sender_role='staff' then 'in_progress'
                when status='resolved' then 'open'
                when status='queued' and sender_role='staff' then 'in_progress'
                else status end
    where id=target_thread_id;
  return target_thread_id;
end $$;
revoke all on function public.send_farm_customer_service_message(uuid,text) from public,anon;
grant execute on function public.send_farm_customer_service_message(uuid,text) to authenticated;

create or replace function public.set_farm_customer_service_status(target_thread_id uuid, next_status text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_thread public.farm_customer_service_threads;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if next_status not in ('open','in_progress','resolved') then raise exception 'Choose a valid conversation status'; end if;
  select * into current_thread from public.farm_customer_service_threads where id=target_thread_id for update;
  if not found or current_thread.assigned_staff_id<>current_user_id then raise exception 'This conversation is not assigned to you'; end if;
  update public.farm_customer_service_threads set status=next_status,updated_at=now() where id=target_thread_id;
end $$;
revoke all on function public.set_farm_customer_service_status(uuid,text) from public,anon;
grant execute on function public.set_farm_customer_service_status(uuid,text) to authenticated;



-- Admin product/catalog/restock features for fresh installs.
-- Admin product catalog, product photos/facts, and calendar based restock arrivals.
alter table public.farm_products
  add column if not exists crop_facts text not null default '',
  add column if not exists seed_facts text not null default '',
  add column if not exists crop_photo_url text,
  add column if not exists seed_photo_url text;

create table if not exists public.farm_stock_restocks (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id),
  product_id uuid not null references public.farm_products(id),
  requested_by uuid not null references public.user_profiles(id),
  quantity numeric(14,3) not null check(quantity > 0),
  status text not null default 'in_transit' check(status in ('in_transit','received')),
  requested_at timestamptz not null default now(),
  expected_arrival_at timestamptz not null,
  received_at timestamptz
);
create index if not exists farm_stock_restocks_due
  on public.farm_stock_restocks(status,expected_arrival_at);
create index if not exists farm_stock_restocks_org_product
  on public.farm_stock_restocks(organization_id,product_id,status);
alter table public.farm_stock_restocks enable row level security;
drop policy if exists farm_stock_restocks_employee_read on public.farm_stock_restocks;
create policy farm_stock_restocks_employee_read on public.farm_stock_restocks for select to authenticated
  using (organization_id=(select public.farm_current_employee_organization())
    and public.farm_employee_role(array['staff','supervisor','administrator']));
grant select on public.farm_stock_restocks to authenticated;
revoke insert,update,delete on public.farm_stock_restocks from authenticated;

create or replace function public.create_farm_product(
  product_name text, product_price numeric, product_crop_facts text, product_seed_facts text,
  product_crop_photo_url text, product_seed_photo_url text, product_unit text default 'kg'
) returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization(); new_product uuid;
begin
  if not public.farm_employee_role(array['administrator']) then raise exception 'Administrator access is required to add products'; end if;
  if length(btrim(coalesce(product_name,''))) not between 1 and 120 then raise exception 'Enter a product name'; end if;
  if product_price is null or product_price < 0 then raise exception 'Enter a valid product price'; end if;
  if length(btrim(coalesce(product_crop_facts,''))) not between 5 and 4000 then raise exception 'Enter crop facts'; end if;
  if length(btrim(coalesce(product_seed_facts,''))) not between 5 and 4000 then raise exception 'Enter seed facts'; end if;
  if coalesce(product_crop_photo_url,'') not like 'https://%' or coalesce(product_seed_photo_url,'') not like 'https://%' then
    raise exception 'Upload both crop and seed photos';
  end if;
  if product_unit not in ('kg','piece','pack') then raise exception 'Choose a valid product unit'; end if;
  insert into public.farm_products(organization_id,name,category,unit,price,stock_quantity,active,crop_facts,seed_facts,crop_photo_url,seed_photo_url)
    values(current_org,btrim(product_name),'Crop',product_unit,product_price,0,true,btrim(product_crop_facts),btrim(product_seed_facts),product_crop_photo_url,product_seed_photo_url)
    returning id into new_product;
  return new_product;
end $$;
revoke all on function public.create_farm_product(text,numeric,text,text,text,text,text) from public,anon;
grant execute on function public.create_farm_product(text,numeric,text,text,text,text,text) to authenticated;

create or replace function public.request_farm_product_restock(target_product_id uuid, restock_quantity numeric)
returns uuid language plpgsql security definer set search_path=public,pg_temp as $$
declare current_user_id uuid:=auth.uid(); current_org uuid:=public.farm_current_employee_organization(); restock_id uuid;
begin
  if not public.farm_employee_role(array['administrator']) then raise exception 'Administrator access is required to restock products'; end if;
  if restock_quantity is null or restock_quantity<=0 then raise exception 'Enter a restock quantity greater than zero'; end if;
  if not exists(select 1 from public.farm_products p where p.id=target_product_id and p.organization_id=current_org and p.active) then
    raise exception 'Active product not found';
  end if;
  insert into public.farm_stock_restocks(organization_id,product_id,requested_by,quantity,expected_arrival_at)
    values(current_org,target_product_id,current_user_id,restock_quantity,now()+interval '1 day') returning id into restock_id;
  return restock_id;
end $$;
revoke all on function public.request_farm_product_restock(uuid,numeric) from public,anon;
grant execute on function public.request_farm_product_restock(uuid,numeric) to authenticated;

create or replace function public.complete_due_farm_stock_restocks()
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare due_restock public.farm_stock_restocks; received_count integer:=0; current_org uuid:=public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['staff','supervisor','administrator']) then raise exception 'Farm employee access is required'; end if;
  for due_restock in select * from public.farm_stock_restocks
    where organization_id=current_org and status='in_transit' and expected_arrival_at<=now()
    order by expected_arrival_at for update loop
    update public.farm_products set stock_quantity=stock_quantity+due_restock.quantity
      where id=due_restock.product_id and organization_id=current_org;
    update public.farm_stock_restocks set status='received',received_at=now() where id=due_restock.id;
    received_count:=received_count+1;
  end loop;
  return received_count;
end $$;
revoke all on function public.complete_due_farm_stock_restocks() from public,anon;
grant execute on function public.complete_due_farm_stock_restocks() to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
  values('farm-product-media','farm-product-media',true,10485760,array['image/jpeg','image/png','image/webp','image/avif'])
  on conflict(id) do update set public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
drop policy if exists farm_product_media_public_read on storage.objects;
create policy farm_product_media_public_read on storage.objects for select to public
  using(bucket_id='farm-product-media');
drop policy if exists farm_product_media_admin_insert on storage.objects;
create policy farm_product_media_admin_insert on storage.objects for insert to authenticated
  with check(bucket_id='farm-product-media' and public.farm_employee_role(array['administrator']));
drop policy if exists farm_product_media_admin_update on storage.objects;
create policy farm_product_media_admin_update on storage.objects for update to authenticated
  using(bucket_id='farm-product-media' and public.farm_employee_role(array['administrator']))
  with check(bucket_id='farm-product-media' and public.farm_employee_role(array['administrator']));
drop policy if exists farm_product_media_admin_delete on storage.objects;
create policy farm_product_media_admin_delete on storage.objects for delete to authenticated
  using(bucket_id='farm-product-media' and public.farm_employee_role(array['administrator']));


-- Allow customer catalog loads to process only restocks whose server arrival time has passed.
create or replace function public.complete_due_farm_stock_restocks()
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare due_restock public.farm_stock_restocks; received_count integer:=0;
begin
  for due_restock in select * from public.farm_stock_restocks
    where status='in_transit' and expected_arrival_at<=now()
    order by expected_arrival_at for update loop
    update public.farm_products set stock_quantity=stock_quantity+due_restock.quantity
      where id=due_restock.product_id and organization_id=due_restock.organization_id;
    update public.farm_stock_restocks set status='received',received_at=now() where id=due_restock.id;
    received_count:=received_count+1;
  end loop;
  return received_count;
end $$;
revoke all on function public.complete_due_farm_stock_restocks() from public;
grant execute on function public.complete_due_farm_stock_restocks() to anon,authenticated;

-- Schedule inventory receipt once the database arrival time is reached.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname='farm-stock-restock-arrivals';
select cron.schedule('farm-stock-restock-arrivals','* * * * *','select public.complete_due_farm_stock_restocks()');

notify pgrst, 'reload schema';


-- Admin catalog editing for fresh installs.
-- Allow administrators to update the catalog details shown in both portals.
create or replace function public.update_farm_product(
  target_product_id uuid,
  updated_name text,
  updated_price numeric,
  updated_crop_facts text,
  updated_seed_facts text,
  updated_crop_photo_url text,
  updated_seed_photo_url text,
  updated_unit text default 'kg'
) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['administrator']) then
    raise exception 'Administrator access is required to edit products';
  end if;
  if length(btrim(coalesce(updated_name,''))) not between 1 and 120 then raise exception 'Enter a product name'; end if;
  if updated_price is null or updated_price<0 then raise exception 'Enter a valid product price'; end if;
  if length(btrim(coalesce(updated_crop_facts,''))) not between 5 and 4000 then raise exception 'Enter crop facts'; end if;
  if length(btrim(coalesce(updated_seed_facts,''))) not between 5 and 4000 then raise exception 'Enter seed facts'; end if;
  if coalesce(updated_crop_photo_url,'') not like 'https://%' or coalesce(updated_seed_photo_url,'') not like 'https://%' then
    raise exception 'Both crop and seed photos are required';
  end if;
  if updated_unit not in ('kg','piece','pack') then raise exception 'Choose a valid product unit'; end if;
  update public.farm_products set
    name=btrim(updated_name),price=updated_price,crop_facts=btrim(updated_crop_facts),
    seed_facts=btrim(updated_seed_facts),crop_photo_url=updated_crop_photo_url,
    seed_photo_url=updated_seed_photo_url,unit=updated_unit
  where id=target_product_id and organization_id=current_org and active;
  if not found then raise exception 'Active product not found'; end if;
end $$;
revoke all on function public.update_farm_product(uuid,text,numeric,text,text,text,text,text) from public,anon;
grant execute on function public.update_farm_product(uuid,text,numeric,text,text,text,text,text) to authenticated;
notify pgrst,'reload schema';



-- Admin catalog edits, preserving legacy photo URLs when not replaced.
-- Allow administrators to update the catalog details shown in both portals.
create or replace function public.update_farm_product(
  target_product_id uuid,
  updated_name text,
  updated_price numeric,
  updated_crop_facts text,
  updated_seed_facts text,
  updated_crop_photo_url text,
  updated_seed_photo_url text,
  updated_unit text default 'kg'
) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['administrator']) then
    raise exception 'Administrator access is required to edit products';
  end if;
  if length(btrim(coalesce(updated_name,''))) not between 1 and 120 then raise exception 'Enter a product name'; end if;
  if updated_price is null or updated_price<0 then raise exception 'Enter a valid product price'; end if;
  if length(btrim(coalesce(updated_crop_facts,''))) not between 5 and 4000 then raise exception 'Enter crop facts'; end if;
  if length(btrim(coalesce(updated_seed_facts,''))) not between 5 and 4000 then raise exception 'Enter seed facts'; end if;
  if updated_crop_photo_url is not null and updated_crop_photo_url not like 'https://%' then raise exception 'Choose a valid crop photo'; end if;
  if updated_seed_photo_url is not null and updated_seed_photo_url not like 'https://%' then raise exception 'Choose a valid seed photo'; end if;
  if updated_unit not in ('kg','piece','pack') then raise exception 'Choose a valid product unit'; end if;
  update public.farm_products set
    name=btrim(updated_name),price=updated_price,crop_facts=btrim(updated_crop_facts),
    seed_facts=btrim(updated_seed_facts),crop_photo_url=coalesce(updated_crop_photo_url,crop_photo_url),
    seed_photo_url=coalesce(updated_seed_photo_url,seed_photo_url),unit=updated_unit
  where id=target_product_id and organization_id=current_org and active;
  if not found then raise exception 'Active product not found'; end if;
end $$;
revoke all on function public.update_farm_product(uuid,text,numeric,text,text,text,text,text) from public,anon;
grant execute on function public.update_farm_product(uuid,text,numeric,text,text,text,text,text) to authenticated;
notify pgrst,'reload schema';

