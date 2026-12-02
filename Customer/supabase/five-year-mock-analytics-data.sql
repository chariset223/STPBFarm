-- SAMPLE DATA ONLY: 40 synthetic customer profiles and 1,000 orders spread
-- across the last five years, with order items and online payment history.
-- Uses the existing farm tables; no staging tables are created and stock is not changed.
-- The synthetic example.invalid customers have no password/Auth identity and cannot sign in.
-- Run this whole script in the Supabase SQL Editor as postgres.
do $$
declare
  org_id uuid;
  customer_id uuid;
  sample_order_id uuid;
  product_id uuid;
  first_names text[] := array['Ana','Ramon','Liza','Marco','Teresa','Noel','Mika','Paolo','Rosa','Daniel','Grace','Carlo','Mila','Jose','Nina','Andres','Lourdes','Emilio','Bea','Arturo'];
  surnames text[] := array['Santos','Reyes','Cruz','Garcia','Mendoza','Dela Cruz','Bautista','Ramos','Castillo','Flores','Navarro','Villanueva','Aquino','Lim','Rivera','Torres','Gonzales','Diaz','Mercado','Fernandez'];
  provinces text[] := array['Benguet','Nueva Vizcaya','Ifugao','Pangasinan','La Union','Ilocos Sur','Mountain Province','Cagayan'];
  cities text[] := array['Baguio City','Bayombong','Lagawe','Urdaneta City','San Fernando City','Vigan City','Bontoc','Tuguegarao City'];
  barangays text[] := array['Bakakeng Central','Don Domingo Maddela','Poblacion North','Nancayasan','Catbangen','Pantay Daya','Poblacion','Caritan Centro'];
  customer_number integer;
  order_number_index integer;
  item_number integer;
  item_count integer;
  customer_email text;
  customer_name text;
  customer_phone text;
  delivery_province text;
  delivery_city text;
  delivery_barangay text;
  delivery_street text;
  delivery_house text;
  order_created timestamptz;
  order_status text;
  order_payment_method text;
  order_payment_status text;
  stored_payment_method text;
  stored_payment_status text;
  stored_order_status text;
  status_roll double precision;
  method_roll double precision;
  product_price numeric;
  order_total numeric;
  quantity numeric;
  product_form text;
begin
  select id into org_id from public.farm_organizations order by created_at,id limit 1;
  if org_id is null then raise exception 'Create the farm organization before adding sample data'; end if;
  if not exists(select 1 from public.farm_products where organization_id=org_id and active) then
    raise exception 'Add active products before adding sample orders';
  end if;

  -- Create synthetic Auth parent rows so customer foreign keys remain valid.
  -- These profiles appear in customer lists but cannot sign in.
  for customer_number in 1..40 loop
    customer_id:=md5('stpb-five-year-sample-customer-'||customer_number::text)::uuid;
    customer_email:='sample.customer.'||lpad(customer_number::text,4,'0')||'@example.invalid';
    customer_name:=first_names[((customer_number-1)%array_length(first_names,1))+1]||' '||surnames[((customer_number*7-1)%array_length(surnames,1))+1];
    customer_phone:='09'||lpad((170000000+customer_number*137)::text,9,'0');
    delivery_province:=provinces[((customer_number-1)%array_length(provinces,1))+1];
    delivery_city:=cities[((customer_number-1)%array_length(cities,1))+1];
    delivery_barangay:=barangays[((customer_number-1)%array_length(barangays,1))+1];
    delivery_street:='Farm Market Road '||(customer_number*3)::text;
    delivery_house:='Block '||(((customer_number-1)%12)+1)::text||', Lot '||(customer_number*2)::text;

    insert into auth.users(id,aud,role,email,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,is_anonymous)
      values(customer_id,'authenticated','authenticated',customer_email,
        jsonb_build_object('provider','email','providers',jsonb_build_array('email')),
        jsonb_build_object('display_name',customer_name,'phone',customer_phone),now(),now(),false)
      on conflict(id) do nothing;

    insert into public.farm_customers(id,organization_id,display_name,email,phone)
      values(customer_id,org_id,customer_name,customer_email,customer_phone)
      on conflict(id) do update set organization_id=excluded.organization_id,
        display_name=excluded.display_name,email=excluded.email,phone=excluded.phone;

    insert into public.farm_customer_addresses(
      id,customer_id,label,delivery_province,delivery_city_municipality,
      delivery_barangay,delivery_street_subdivision,delivery_house_block_lot
    ) values(
      md5('stpb-five-year-sample-address-'||customer_number::text)::uuid,
      customer_id,'Home',delivery_province,delivery_city,delivery_barangay,delivery_street,delivery_house
    ) on conflict(id) do nothing;
  end loop;

  for order_number_index in 1..1000 loop
    sample_order_id:=md5('stpb-five-year-sample-order-'||order_number_index::text)::uuid;
    customer_number:=((order_number_index-1)%40)+1;
    customer_id:=md5('stpb-five-year-sample-customer-'||customer_number::text)::uuid;
    order_created:=now()-random()*interval '5 years';
    status_roll:=random();
    method_roll:=random();

    if order_created<now()-interval '7 days' and status_roll<0.04 then order_status:='Cancelled';
    elsif order_created<now()-interval '7 days' and status_roll<0.07 then order_status:='Rejected';
    elsif order_created<now()-interval '7 days' then order_status:='Received';
    elsif order_created<now()-interval '3 days' and status_roll<0.76 then order_status:='Received';
    elsif order_created<now()-interval '3 days' and status_roll<0.90 then order_status:='Out for delivery';
    elsif order_created<now()-interval '3 days' and status_roll<0.97 then order_status:='Shipped';
    elsif order_created<now()-interval '3 days' then order_status:='Cancelled';
    elsif order_created<now()-interval '1 day' and status_roll<0.48 then order_status:='Received';
    elsif order_created<now()-interval '1 day' and status_roll<0.68 then order_status:='Out for delivery';
    elsif order_created<now()-interval '1 day' and status_roll<0.86 then order_status:='Shipped';
    elsif order_created<now()-interval '1 day' and status_roll<0.96 then order_status:='Packed';
    elsif order_created<now()-interval '1 day' then order_status:='Cancelled';
    elsif status_roll<0.12 then order_status:='Awaiting payment';
    elsif status_roll<0.40 then order_status:='Placed';
    elsif status_roll<0.62 then order_status:='Packed';
    elsif status_roll<0.82 then order_status:='Shipped';
    elsif status_roll<0.94 then order_status:='Out for delivery';
    else order_status:='Received';
    end if;

    if order_status='Awaiting payment' or method_roll>=0.38 then
      if method_roll<0.62 then order_payment_method:='gcash';
      elsif method_roll<0.78 then order_payment_method:='paymaya';
      elsif method_roll<0.90 then order_payment_method:='card_debit';
      else order_payment_method:='card_credit'; end if;
    else order_payment_method:='cod';
    end if;

    if order_status='Awaiting payment' then order_payment_status:='pending';
    elsif order_status in ('Cancelled','Rejected') and order_payment_method='cod' then order_payment_status:='cod_cancelled';
    elsif order_status in ('Cancelled','Rejected') then order_payment_status:='refunded';
    elsif order_payment_method='cod' then order_payment_status:='cod_due';
    else order_payment_status:='paid'; end if;

    delivery_province:=provinces[((customer_number-1)%array_length(provinces,1))+1];
    delivery_city:=cities[((customer_number-1)%array_length(cities,1))+1];
    delivery_barangay:=barangays[((customer_number-1)%array_length(barangays,1))+1];
    delivery_street:='Farm Market Road '||(customer_number*3)::text;
    delivery_house:='Block '||(((customer_number-1)%12)+1)::text||', Lot '||(customer_number*2)::text;

    insert into public.farm_orders(
      id,order_number,organization_id,customer_id,status,total_amount,delivery_fee,
      payment_method,payment_status,delivery_address_label,delivery_address,
      delivery_province,delivery_city_municipality,delivery_barangay,
      delivery_street_subdivision,delivery_house_block_lot,created_at
    ) values(
      sample_order_id,'F-SAMPLE5Y-'||lpad(order_number_index::text,4,'0'),org_id,customer_id,
      order_status,100,100,order_payment_method,order_payment_status,'Home',
      concat_ws(', ',delivery_house,delivery_street,delivery_barangay,delivery_city,delivery_province),
      delivery_province,delivery_city,delivery_barangay,delivery_street,delivery_house,order_created
    ) on conflict(id) do nothing;

    -- A fixed line count and IDs keep reruns from duplicating order items.
    item_count:=(order_number_index%3)+1;
    for item_number in 1..item_count loop
      select p.id,p.price into product_id,product_price
      from public.farm_products p where p.organization_id=org_id and p.active
      order by random() limit 1;
      if product_id is null then raise exception 'No active product is available for sample orders'; end if;

      if random()<0.16 then product_form:='seeds'; quantity:=1+floor(random()*4);
      else product_form:='raw'; quantity:=1+floor(random()*12); end if;

      insert into public.farm_order_items(id,order_id,product_id,product_form,quantity,unit_price)
      values(
        md5('stpb-five-year-sample-line-'||order_number_index::text||'-'||item_number::text)::uuid,
        sample_order_id,product_id,product_form,quantity,
        round((product_price*(0.82+(extract(epoch from (order_created-(now()-interval '5 years')))/(5*365.25*86400))*0.22+random()*0.12))::numeric,2)
      ) on conflict(id) do nothing;
    end loop;

    update public.farm_orders o set total_amount=coalesce(lines.subtotal,0)+o.delivery_fee
    from (select coalesce(sum(i.quantity*i.unit_price),0)::numeric(14,2) as subtotal
          from public.farm_order_items i where i.order_id=sample_order_id) lines
    where o.id=sample_order_id;

    select o.status,o.payment_method,o.payment_status,o.total_amount,o.created_at
      into stored_order_status,stored_payment_method,stored_payment_status,order_total,order_created
    from public.farm_orders o where o.id=sample_order_id;

    if stored_payment_method<>'cod' then
      if stored_payment_status in ('paid','refunded') then
        insert into public.farm_payment_transactions(id,order_id,customer_id,amount,provider,payment_method,status,provider_reference,created_at)
        values(md5('stpb-five-year-sample-payment-'||order_number_index::text)::uuid,sample_order_id,customer_id,order_total,
          'simulation',stored_payment_method,'succeeded','SAMPLE-PAY-'||replace(sample_order_id::text,'-',''),least(now(),order_created+interval '12 minutes'))
        on conflict(id) do nothing;
      end if;
      if stored_payment_status='refunded' then
        insert into public.farm_payment_transactions(id,order_id,customer_id,amount,provider,payment_method,status,provider_reference,created_at)
        values(md5('stpb-five-year-sample-refund-'||order_number_index::text)::uuid,sample_order_id,customer_id,order_total,
          'simulation',stored_payment_method,'refunded','SAMPLE-REFUND-'||replace(sample_order_id::text,'-',''),least(now(),order_created+interval '6 hours'))
        on conflict(id) do nothing;
      elsif stored_payment_status='pending' and mod(order_number_index,5)=0 then
        insert into public.farm_payment_transactions(id,order_id,customer_id,amount,provider,payment_method,status,provider_reference,created_at)
        values(md5('stpb-five-year-sample-failed-'||order_number_index::text)::uuid,sample_order_id,customer_id,order_total,
          'simulation',stored_payment_method,'failed','SAMPLE-FAILED-'||replace(sample_order_id::text,'-',''),least(now(),order_created+interval '12 minutes'))
        on conflict(id) do nothing;
      end if;
    end if;
  end loop;
end $$;
