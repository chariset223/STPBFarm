# S.T.P.B Crop & Plant Farm

Charise contains two independent Vite portals that share one Supabase project:

- `Customer` is the crop catalog, customer account, cart, checkout, and order-history portal.
- `Administrator` is the employee portal with three role levels: Administrator (employee access and analytics), Data Analyst (read-only farm and sales analysis), and Farm Staff (production stages, order handling, and customer service).

## Install from this folder

Run `npm install` in the Charise folder. Each portal installs its dependencies independently.

## Run locally

- `npm run dev:customer` starts the customer portal at `http://127.0.0.1:5173`.
- `npm run dev:employee` starts the employee portal at `http://127.0.0.1:5174`.

## Build

- `npm run build:customer`
- `npm run build:employee`
- `npm run build` builds both portals.

Each portal has its own `.env.local`. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` to the same intended Charise Supabase project in both. Never use a Supabase secret/service role key in browser environment variables.

Apply `Customer/supabase/system4-setup.sql` once to a new Supabase project before expecting live data. It includes the employee-role, support-inbox, stock-flag, sales checkout, and payment columns. If the earlier setup and employee-support migration have already been applied, run `Customer/supabase/sales-stock-payments-migration.sql` once. If you already applied an earlier version, you can rerun the updated file; it stops the unused stock-history trigger without deleting any existing history.

Create the first administrator's login in Supabase Authentication, then run this once in the SQL Editor, replacing the email with that Auth user's email (the employee portal cannot create Auth users with a public browser key):

```sql
insert into public.user_profiles (id, organization_id, display_name, email, role, is_active)
select u.id, o.id, coalesce(u.raw_user_meta_data->>'display_name', split_part(u.email, '@', 1)), u.email, 'administrator', true
from auth.users u
cross join lateral (select id from public.farm_organizations order by created_at limit 1) o
where lower(u.email) = lower('REPLACE_WITH_ADMIN_EMAIL')
  and not exists (select 1 from public.user_profiles where role = 'administrator')
on conflict (id) do update set role = 'administrator', is_active = true;
```

After that bootstrap, administrators can add **Farm Staff** directly in **Users & Account**. New employees receive an invitation email to set their password. If an Auth login already exists without farm access, the portal can assign it directly. Existing employee roles remain read-only in the portal.

### Employee account invitations

Deploy the employee invitation function once after the first administrator is set up:

```powershell
supabase functions deploy create-farm-employee
supabase secrets set EMPLOYEE_PORTAL_URL=https://YOUR_DOMAIN/employee/
```

In Supabase Authentication URL Configuration, add the employee portal URL to the allowed redirect URLs (for example `https://YOUR_DOMAIN/employee/**` and your local employee URL). Configure Auth email delivery/SMTP so invitation messages reach staff. These are one-time deployment settings; admins can then create staff accounts from the portal without opening Supabase for each employee. The service role key stays in the Supabase function environment and is never sent to the browser.

Customer service conversations are assigned automatically in round-robin order to active Farm Staff who are on duty. When no staff are on duty, new concerns are queued and assigned when a staff member goes on duty. Customers can only message their own conversations; staff can only access conversations assigned to them.

## PayMongo checkout deployment

Customer online payments use PayMongo Hosted Checkout; the portal does not collect or store card or e-wallet credentials. The customer selects GCash, Maya, debit card, credit card, or cash on delivery. The payment provider handles payment authorization and any checks required by the payment method. The checkout currently adds a fixed **₱100 delivery fee per order**.

Deploy these Supabase Edge Functions after applying the SQL:

```powershell
supabase functions deploy create-paymongo-checkout
supabase functions deploy refund-farm-order
supabase functions deploy paymongo-webhook
supabase secrets set PAYMONGO_SECRET_KEY=YOUR_PAYMONGO_SECRET_KEY CUSTOMER_PORTAL_URL=https://YOUR_DOMAIN/customer
supabase secrets set PAYMONGO_WEBHOOK_SECRET=YOUR_PAYMONGO_WEBHOOK_SIGNING_SECRET
```

Set the PayMongo test secret first, then the live secret when the merchant is ready. Link the Supabase CLI to the project before deploying. In PayMongo, register the webhook URL `https://YOUR_PROJECT_REF.supabase.co/functions/v1/paymongo-webhook` for `checkout_session.payment.paid` and `payment.refund.updated`. Keep the webhook signing secret and PayMongo secret key in Supabase Edge Function secrets only—never in `VITE_*` variables or browser code. Enable GCash, Maya, and card payment methods in the PayMongo merchant account before offering them. Test hosted checkout and refunds in PayMongo test mode before accepting live payments.

The provider’s own payment authorization steps cannot be disabled by the portal. A successful redirect is not treated as proof of payment; the signed PayMongo webhook updates the order status.

Production and harvest pages were removed from the employee UI because the farm sells stocked crops. Existing production/harvest tables remain in the database so applying the migration does not delete existing records.

Configure one Vercel project with the two public Supabase environment variables; the customer and employee systems are served from `/customer/` and `/employee/`.
