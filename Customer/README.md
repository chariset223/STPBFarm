# Craft Paper & Co. Customer Portal

Standalone React and Vite customer portal. The product photos are included in `images/`; no assets from outside this repository are required. The portal connects directly to the shared Supabase project.

## Run locally

Requirements: Node.js 18+ and access to the shared Supabase project.

1. Copy `.env.example` to `.env.local`.
2. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` to the same Supabase project used by the Administrator portal.
3. Run `npm install`, then `npm run dev` from this repository. Open `http://127.0.0.1:5173`.
4. Build for production with `npm run build`; Vite writes the static site to `dist/`.

## Deploy on Vercel

Import this repository as a separate Vercel project. Set the root directory to `.`, framework preset to Vite, build command to `npm run build`, and output directory to `dist`. Add `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` for Production and any Preview environments, then deploy. Redeploy after changing environment variables.

The included `vercel.json` sets security headers and permits Supabase API/Storage requests and Google Fonts. The publishable key is intended for browser use; never use or commit a Supabase secret or `service_role` key. Customer data access must continue to be enforced by the shared database's Row Level Security policies and functions.

## Required shared database setup

The Customer portal requires the shared schema from the Administrator repository. For a fresh project, apply the Administrator migrations through `20261123090000_portal_cleanup_helpers.sql`, then run this repository's `supabase/customer-portal-setup.sql`, and finally apply Administrator migration `20261123130000_admin_access_inventory_and_deletion.sql`. For an existing project, run that final Administrator migration after Customer setup. The customer setup now includes stock-aware checkout; `supabase/inventory-stock-update.sql` reapplies the order function if you already installed the portal before stock tracking was added. To retain optional brand names on new orders, also run `supabase/optional-brand-name-order-update.sql` after the inventory update.

Set `products.stock_quantity` to the real available quantity for each premade product before accepting orders. It defaults to `0`, so a product without a recorded quantity stays out of stock. Successful checkout deducts stock atomically and the catalog disables ordering when the remaining quantity is zero or below the requested amount.

In Supabase Auth URL settings, set the Site URL to this portal's production URL so customer confirmation links return here. Add the Administrator and Customer production URLs (and any needed preview URLs) to the allowed redirect URL list.

## Demonstration payments

Online checkout is a demonstration flow. It does not contact a payment provider or charge a card or wallet. In an existing database, run `supabase/mock-payment-demo-migration.sql` after the payment schema migration. It creates the `farm_payment_transactions` table and the secured RPC that records the selected method, amount, reference, and successful, declined, or cancelled result. Enter sample details only; card and wallet details are never saved. A new database created from `supabase/system4-setup.sql` already includes these changes.

Staff cancellation is enabled by `supabase/staff-order-cancellation.sql`; run it after the mock-payment migration in an existing database. COD cancellations are recorded without a refund, demonstration payments create a refund transaction record, and legacy provider-paid orders use the configured refund function.

## Files

- `src/`: portal source
- `images/`: all product photos imported by the catalog
- `supabase/`: customer-specific order setup and optional brand-name update
- `.env.example`: safe environment-variable template; it contains no credentials
- `vercel.json`: deployment security headers
