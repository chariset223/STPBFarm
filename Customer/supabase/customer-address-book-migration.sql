-- Run on an existing S.T.P.B project to add saved customer addresses and
-- capture the selected address on every new order. Safe to re-run.

alter table public.farm_order_items
  add column if not exists product_form text not null default 'raw';
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'farm_order_items_product_form_check'
      and conrelid = 'public.farm_order_items'::regclass
  ) then
    alter table public.farm_order_items
      add constraint farm_order_items_product_form_check
      check (product_form in ('raw', 'seeds'));
  end if;
end $$;

alter table public.farm_customers
  add column if not exists delivery_address text,
  add column if not exists delivery_province text,
  add column if not exists delivery_city_municipality text,
  add column if not exists delivery_barangay text,
  add column if not exists delivery_street_subdivision text,
  add column if not exists delivery_house_block_lot text;

create table if not exists public.farm_customer_addresses (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.farm_customers(id) on delete cascade,
  label text not null check (btrim(label) <> ''),
  delivery_province text not null check (btrim(delivery_province) <> ''),
  delivery_city_municipality text not null check (btrim(delivery_city_municipality) <> ''),
  delivery_barangay text not null check (btrim(delivery_barangay) <> ''),
  delivery_street_subdivision text not null check (btrim(delivery_street_subdivision) <> ''),
  delivery_house_block_lot text not null check (btrim(delivery_house_block_lot) <> ''),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.farm_orders
  add column if not exists delivery_address_label text,
  add column if not exists delivery_address text,
  add column if not exists delivery_province text,
  add column if not exists delivery_city_municipality text,
  add column if not exists delivery_barangay text,
  add column if not exists delivery_street_subdivision text,
  add column if not exists delivery_house_block_lot text;

-- Preserve previously saved structured addresses from the earlier profile fields.
insert into public.farm_customer_addresses(
  customer_id,label,delivery_province,delivery_city_municipality,delivery_barangay,
  delivery_street_subdivision,delivery_house_block_lot
)
select c.id,'Saved address',c.delivery_province,c.delivery_city_municipality,c.delivery_barangay,
       c.delivery_street_subdivision,c.delivery_house_block_lot
from public.farm_customers c
where nullif(btrim(c.delivery_province),'') is not null
  and nullif(btrim(c.delivery_city_municipality),'') is not null
  and nullif(btrim(c.delivery_barangay),'') is not null
  and nullif(btrim(c.delivery_street_subdivision),'') is not null
  and nullif(btrim(c.delivery_house_block_lot),'') is not null
  and not exists (
    select 1 from public.farm_customer_addresses a
    where a.customer_id=c.id
      and a.delivery_province=c.delivery_province
      and a.delivery_city_municipality=c.delivery_city_municipality
      and a.delivery_barangay=c.delivery_barangay
      and a.delivery_street_subdivision=c.delivery_street_subdivision
      and a.delivery_house_block_lot=c.delivery_house_block_lot
  );

alter table public.farm_customer_addresses enable row level security;
drop policy if exists customer_addresses_self_read on public.farm_customer_addresses;
drop policy if exists customer_addresses_self_insert on public.farm_customer_addresses;
drop policy if exists customer_addresses_self_update on public.farm_customer_addresses;
drop policy if exists customer_addresses_self_delete on public.farm_customer_addresses;
create policy customer_addresses_self_read on public.farm_customer_addresses for select to authenticated using(customer_id=(select auth.uid()));
create policy customer_addresses_self_insert on public.farm_customer_addresses for insert to authenticated with check(customer_id=(select auth.uid()));
create policy customer_addresses_self_update on public.farm_customer_addresses for update to authenticated using(customer_id=(select auth.uid())) with check(customer_id=(select auth.uid()));
create policy customer_addresses_self_delete on public.farm_customer_addresses for delete to authenticated using(customer_id=(select auth.uid()));
grant select,insert,update,delete on public.farm_customer_addresses to authenticated;
grant select on public.farm_orders to authenticated;

drop function if exists public.place_farm_customer_order(jsonb);
create or replace function public.place_farm_customer_order(order_items jsonb, delivery_address_id uuid)
returns table(id uuid,order_number text,status text,total_amount numeric,created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare
  customer uuid := auth.uid();
  item jsonb;
  product public.farm_products;
  saved_address public.farm_customer_addresses;
  new_order public.farm_orders;
  qty numeric;
  total numeric := 0;
  product_form text;
begin
  if customer is null then raise exception 'Sign in before placing an order'; end if;
  if not exists(select 1 from public.farm_customers c where c.id=customer) then
    raise exception 'Customer profile is missing';
  end if;
  select * into saved_address
  from public.farm_customer_addresses a
  where a.id=delivery_address_id and a.customer_id=customer
  for share;
  if not found then raise exception 'Choose a saved delivery address before placing an order'; end if;
  if jsonb_typeof(order_items)<>'array' or jsonb_array_length(order_items)=0 then
    raise exception 'Cart is empty';
  end if;

  insert into public.farm_orders(
    organization_id,customer_id,delivery_address_label,delivery_address,
    delivery_province,delivery_city_municipality,delivery_barangay,
    delivery_street_subdivision,delivery_house_block_lot
  )
  select p.organization_id,customer,saved_address.label,
    concat_ws(', ',saved_address.delivery_house_block_lot,saved_address.delivery_street_subdivision,
      saved_address.delivery_barangay,saved_address.delivery_city_municipality,saved_address.delivery_province),
    saved_address.delivery_province,saved_address.delivery_city_municipality,
    saved_address.delivery_barangay,saved_address.delivery_street_subdivision,
    saved_address.delivery_house_block_lot
  from public.farm_products p
  where p.id=(select (value->>'product_id')::uuid from jsonb_array_elements(order_items) limit 1)
  returning * into new_order;
  if new_order.id is null then raise exception 'Selected crop is unavailable'; end if;

  for item in select value from jsonb_array_elements(order_items) loop
    qty := (item->>'quantity')::numeric;
    if qty<=0 then raise exception 'Quantity must be positive'; end if;
    product_form := coalesce(item->>'product_form','raw');
    if product_form not in ('raw','seeds') then raise exception 'Choose raw crop or seeds'; end if;
    select * into product
    from public.farm_products as fp
    where fp.id=(item->>'product_id')::uuid and fp.active
    for update;
    if not found or product.organization_id<>new_order.organization_id then
      raise exception 'A selected crop is unavailable';
    end if;
    if product.stock_quantity<qty then raise exception 'Not enough stock for %',product.name; end if;
    update public.farm_products set stock_quantity=stock_quantity-qty where farm_products.id=product.id;
    insert into public.farm_order_items(order_id,product_id,product_form,quantity,unit_price)
    values(new_order.id,product.id,product_form,qty,product.price);
    total := total+qty*product.price;
  end loop;

  update public.farm_orders set total_amount=total where farm_orders.id=new_order.id returning * into new_order;
  return query select new_order.id,new_order.order_number,new_order.status,new_order.total_amount,new_order.created_at;
end
$$;
revoke all on function public.place_farm_customer_order(jsonb,uuid) from public;
grant execute on function public.place_farm_customer_order(jsonb,uuid) to authenticated;
