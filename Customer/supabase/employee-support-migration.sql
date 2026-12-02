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

