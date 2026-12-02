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
