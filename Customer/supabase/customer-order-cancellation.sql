-- Customer self-cancellation: customers can cancel their own confirmed orders before shipment.
-- Run once in the Supabase SQL Editor for existing projects. Included in system4-setup.sql for new projects.
create or replace function public.cancel_own_farm_order(target_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path=public,pg_temp
as $$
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
$$;
revoke all on function public.cancel_own_farm_order(uuid) from public,anon;
grant execute on function public.cancel_own_farm_order(uuid) to authenticated;
