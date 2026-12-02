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