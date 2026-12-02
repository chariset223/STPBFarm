-- Run on an existing S.T.P.B Supabase project to add customer delivery addresses,
-- preserve raw/seeds order forms, and require an address before order placement.
-- Safe to re-run. Existing order lines are marked raw.
alter table public.farm_customers
  add column if not exists delivery_address text;
alter table public.farm_customers
  add column if not exists delivery_province text,
  add column if not exists delivery_city_municipality text,
  add column if not exists delivery_barangay text,
  add column if not exists delivery_street_subdivision text,
  add column if not exists delivery_house_block_lot text;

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

create or replace function public.place_farm_customer_order(order_items jsonb)
returns table(id uuid,order_number text,status text,total_amount numeric,created_at timestamptz)
language plpgsql security definer set search_path=public,pg_temp as $$
declare customer uuid:=auth.uid(); item jsonb; product public.farm_products; new_order public.farm_orders; qty numeric; total numeric:=0; product_form text;
begin
 if customer is null then raise exception 'Sign in before placing an order'; end if;
 if not exists(select 1 from public.farm_customers c where c.id=customer) then raise exception 'Customer profile is missing'; end if;
 if not exists(select 1 from public.farm_customers c where c.id=customer and nullif(btrim(c.delivery_province),'') is not null and nullif(btrim(c.delivery_city_municipality),'') is not null and nullif(btrim(c.delivery_barangay),'') is not null and nullif(btrim(c.delivery_street_subdivision),'') is not null and nullif(btrim(c.delivery_house_block_lot),'') is not null) then raise exception 'Complete your delivery address in your customer account before placing an order'; end if;
 if jsonb_typeof(order_items)<>'array' or jsonb_array_length(order_items)=0 then raise exception 'Cart is empty'; end if;
 insert into public.farm_orders(organization_id,customer_id) select p.organization_id,customer from public.farm_products p where p.id=(select (value->>'product_id')::uuid from jsonb_array_elements(order_items) limit 1) returning * into new_order;
 if new_order.id is null then raise exception 'Selected crop is unavailable'; end if;
 for item in select value from jsonb_array_elements(order_items) loop
   qty:=(item->>'quantity')::numeric; if qty<=0 then raise exception 'Quantity must be positive'; end if;
   product_form:=coalesce(item->>'product_form','raw');
   if product_form not in ('raw','seeds') then raise exception 'Choose raw crop or seeds'; end if;
   select * into product from public.farm_products as fp where fp.id=(item->>'product_id')::uuid and fp.active for update;
   if not found or product.organization_id<>new_order.organization_id then raise exception 'A selected crop is unavailable'; end if;
   if product.stock_quantity<qty then raise exception 'Not enough stock for %',product.name; end if;
   update public.farm_products set stock_quantity=stock_quantity-qty where farm_products.id=product.id;
   insert into public.farm_order_items(order_id,product_id,product_form,quantity,unit_price) values(new_order.id,product.id,product_form,qty,product.price);
   total:=total+qty*product.price;
 end loop;
 update public.farm_orders set total_amount=total where farm_orders.id=new_order.id returning * into new_order;
 return query select new_order.id,new_order.order_number,new_order.status,new_order.total_amount,new_order.created_at;
end $$;
revoke all on function public.place_farm_customer_order(jsonb) from public;
grant execute on function public.place_farm_customer_order(jsonb) to authenticated;
