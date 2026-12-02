-- Allow administrators to update the catalog details shown in both portals.
create or replace function public.update_farm_product(
  target_product_id uuid,
  updated_name text,
  updated_price numeric,
  updated_crop_facts text,
  updated_seed_facts text,
  updated_crop_photo_url text,
  updated_seed_photo_url text,
  updated_unit text default 'kg'
) returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['administrator']) then
    raise exception 'Administrator access is required to edit products';
  end if;
  if length(btrim(coalesce(updated_name,''))) not between 1 and 120 then raise exception 'Enter a product name'; end if;
  if updated_price is null or updated_price<0 then raise exception 'Enter a valid product price'; end if;
  if length(btrim(coalesce(updated_crop_facts,''))) not between 5 and 4000 then raise exception 'Enter crop facts'; end if;
  if length(btrim(coalesce(updated_seed_facts,''))) not between 5 and 4000 then raise exception 'Enter seed facts'; end if;
  if updated_crop_photo_url is not null and updated_crop_photo_url not like 'https://%' then raise exception 'Choose a valid crop photo'; end if;
  if updated_seed_photo_url is not null and updated_seed_photo_url not like 'https://%' then raise exception 'Choose a valid seed photo'; end if;
  if updated_unit not in ('kg','piece','pack') then raise exception 'Choose a valid product unit'; end if;
  update public.farm_products set
    name=btrim(updated_name),price=updated_price,crop_facts=btrim(updated_crop_facts),
    seed_facts=btrim(updated_seed_facts),crop_photo_url=coalesce(updated_crop_photo_url,crop_photo_url),
    seed_photo_url=coalesce(updated_seed_photo_url,seed_photo_url),unit=updated_unit
  where id=target_product_id and organization_id=current_org and active;
  if not found then raise exception 'Active product not found'; end if;
end $$;
revoke all on function public.update_farm_product(uuid,text,numeric,text,text,text,text,text) from public,anon;
grant execute on function public.update_farm_product(uuid,text,numeric,text,text,text,text,text) to authenticated;
notify pgrst,'reload schema';
