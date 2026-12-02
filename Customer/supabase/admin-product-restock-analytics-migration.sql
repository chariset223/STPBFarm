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

-- Finalize arrivals from the database calendar, even when no portal is open.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname='farm-stock-restock-arrivals';
select cron.schedule('farm-stock-restock-arrivals','* * * * *','select public.complete_due_farm_stock_restocks()');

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

notify pgrst, 'reload schema';
