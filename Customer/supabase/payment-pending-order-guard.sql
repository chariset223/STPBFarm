create or replace function public.update_farm_order_status(target_order_id uuid, next_status text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_order public.farm_orders;
begin
  if not public.farm_employee_role(array['staff']) then raise exception 'Farm staff access is required'; end if;
  if next_status not in ('Placed','Packed','Shipped','Out for delivery','Received','Cancelled') then raise exception 'Choose a valid order status'; end if;
  select * into current_order
  from public.farm_orders o
  where o.id=target_order_id
    and o.organization_id=(select p.organization_id from public.user_profiles p where p.id=(select auth.uid()))
  for update;
  if not found then raise exception 'Order not found'; end if;
  if current_order.status='Awaiting payment' then
    raise exception 'Online payment must be confirmed before staff can process this order';
  end if;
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