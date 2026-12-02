-- Apply once if customer signup fails because farm_customers.organization_id is null.
insert into public.farm_organizations(name)
select 'S.T.P.B Crop & Plant Farm'
where not exists(select 1 from public.farm_organizations);

create or replace function public.create_farm_customer_profile()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
declare farm_org uuid;
begin
  select id into farm_org from public.farm_organizations order by created_at limit 1;
  if farm_org is null then
    insert into public.farm_organizations(name)
    values('S.T.P.B Crop & Plant Farm') returning id into farm_org;
  end if;
  insert into public.farm_customers(id,organization_id,display_name,email,phone)
  values(new.id,farm_org,coalesce(new.raw_user_meta_data->>'display_name',split_part(new.email,'@',1)),new.email,new.raw_user_meta_data->>'phone')
  on conflict(id) do nothing;
  return new;
end $$;
