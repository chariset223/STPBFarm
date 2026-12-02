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