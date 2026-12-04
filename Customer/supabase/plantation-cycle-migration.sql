-- Retire supplier restocking and employee stock flagging without deleting old history.
do $retire_restocks$
declare job record;
begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    for job in execute 'select jobid from cron.job where jobname = $1' using 'farm-stock-restock-arrivals' loop
      execute 'select cron.unschedule($1)' using job.jobid;
    end loop;
  end if;
end $retire_restocks$;
drop function if exists public.request_farm_product_restock(uuid,numeric);
drop function if exists public.complete_due_farm_stock_restocks();
drop function if exists public.flag_farm_product_stock(uuid,boolean,text);

-- Plantation cycles for company-grown crops. Run once on an existing Supabase project.
-- Fresh installs already include this migration at the end of system4-setup.sql.
create table if not exists public.farm_plantation_cycles (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.farm_organizations(id) on delete cascade,
  product_id uuid not null unique references public.farm_products(id) on delete cascade,
  cycle_started_at timestamptz not null default now(),
  cycle_number integer not null default 1 check(cycle_number > 0),
  harvest_quantity numeric(14,3) not null default 0 check(harvest_quantity >= 0),
  harvested_cycle_number integer not null default 0 check(harvested_cycle_number >= 0),
  last_harvested_at timestamptz,
  updated_at timestamptz not null default now()
);
create index if not exists farm_plantation_cycles_org on public.farm_plantation_cycles(organization_id,product_id);
alter table public.farm_plantation_cycles enable row level security;
drop policy if exists farm_plantation_cycles_employee_read on public.farm_plantation_cycles;
create policy farm_plantation_cycles_employee_read on public.farm_plantation_cycles
  for select to authenticated using (
    organization_id=(select public.farm_current_employee_organization())
    and public.farm_employee_role(array['staff','supervisor','administrator'])
  );
revoke all on public.farm_plantation_cycles from public,anon;
grant select on public.farm_plantation_cycles to authenticated;
revoke insert,update,delete on public.farm_plantation_cycles from authenticated;

-- Spread existing crops through the first growing cycle so harvests are not all due together.
-- Expected yields start unset; an administrator records the farm's expected amount per crop.
insert into public.farm_plantation_cycles(organization_id,product_id,cycle_started_at,harvest_quantity)
select p.organization_id,p.id,now()-((abs(hashtext(p.id::text)::bigint)%90)::double precision*interval '1 day'),0
from public.farm_products p where p.active
on conflict(product_id) do nothing;

create or replace function public.create_farm_plantation_cycle_for_product()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
  insert into public.farm_plantation_cycles(organization_id,product_id,cycle_started_at,harvest_quantity)
  values(new.organization_id,new.id,now(),0)
  on conflict(product_id) do nothing;
  return new;
end $$;
revoke all on function public.create_farm_plantation_cycle_for_product() from public,anon,authenticated;
drop trigger if exists farm_product_create_plantation_cycle on public.farm_products;
create trigger farm_product_create_plantation_cycle after insert on public.farm_products
for each row execute function public.create_farm_plantation_cycle_for_product();

create or replace function public.set_farm_plantation_harvest_quantity(target_product_id uuid, harvest_quantity numeric)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare current_org uuid:=public.farm_current_employee_organization();
begin
  if not public.farm_employee_role(array['administrator']) then
    raise exception 'Administrator access is required to set harvest quantities';
  end if;
  if harvest_quantity is null or harvest_quantity<=0 or harvest_quantity>1000000000 then
    raise exception 'Enter an expected harvest quantity greater than zero';
  end if;
  update public.farm_plantation_cycles c set harvest_quantity=$2,updated_at=now()
  from public.farm_products p
  where c.product_id=target_product_id and p.id=c.product_id and p.organization_id=current_org and p.active;
  if not found then raise exception 'Active crop plantation was not found'; end if;
end $$;
revoke all on function public.set_farm_plantation_harvest_quantity(uuid,numeric) from public,anon;
grant execute on function public.set_farm_plantation_harvest_quantity(uuid,numeric) to authenticated;

-- Compare against the signed-in employee device calendar; row locks make each harvest run once.
-- Growth lasts three calendar months. Harvesting lasts 5 days, then the next cycle begins.
create or replace function public.advance_farm_plantation_cycles(device_now timestamptz default now())
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare
  current_org uuid:=public.farm_current_employee_organization();
  crop_cycle public.farm_plantation_cycles;
  harvested_count integer:=0;
begin
  if not public.farm_employee_role(array['staff','supervisor','administrator']) then
    raise exception 'Farm employee access is required';
  end if;
  if device_now is null then raise exception 'A device date is required'; end if;

  for crop_cycle in
    select c.* from public.farm_plantation_cycles c
    join public.farm_products p on p.id=c.product_id and p.active
    where c.organization_id=current_org
    order by c.product_id
    for update of c
  loop
    while device_now >= crop_cycle.cycle_started_at + interval '3 months' loop
      if crop_cycle.harvest_quantity>0 and crop_cycle.harvested_cycle_number<crop_cycle.cycle_number then
        update public.farm_products set stock_quantity=stock_quantity+crop_cycle.harvest_quantity
          where id=crop_cycle.product_id and organization_id=current_org and active;
        if found then
          update public.farm_plantation_cycles
          set harvested_cycle_number=crop_cycle.cycle_number,
              last_harvested_at=crop_cycle.cycle_started_at+interval '3 months',updated_at=now()
          where id=crop_cycle.id
          returning * into crop_cycle;
          harvested_count:=harvested_count+1;
        end if;
      end if;

      exit when device_now < crop_cycle.cycle_started_at+interval '3 months'+interval '5 days';
      update public.farm_plantation_cycles
      set cycle_started_at=crop_cycle.cycle_started_at+interval '3 months'+interval '5 days',
          cycle_number=crop_cycle.cycle_number+1,harvested_cycle_number=0,updated_at=now()
      where id=crop_cycle.id
      returning * into crop_cycle;
    end loop;
  end loop;
  return harvested_count;
end $$;
revoke all on function public.advance_farm_plantation_cycles(timestamptz) from public,anon;
grant execute on function public.advance_farm_plantation_cycles(timestamptz) to authenticated;
notify pgrst,'reload schema';
