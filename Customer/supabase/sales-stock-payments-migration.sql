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

-- Admin product/catalog/restock features for existing installs.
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


-- Admin catalog editing for existing installs.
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

