-- Allow signed-out customers to read the active public crop catalog.
-- Keep the employee-role check in a separate authenticated-only policy:
-- anon does not have EXECUTE permission on farm_employee_role(text[]).
drop policy if exists catalog_read_active on public.farm_products;
drop policy if exists catalog_read_active_anon on public.farm_products;
drop policy if exists catalog_read_active_authenticated on public.farm_products;

create policy catalog_read_active_anon
  on public.farm_products
  for select
  to anon
  using (active);

create policy catalog_read_active_authenticated
  on public.farm_products
  for select
  to authenticated
  using (
    active
    or public.farm_employee_role(array['staff','supervisor','administrator'])
  );

grant select on public.farm_products to anon, authenticated;
