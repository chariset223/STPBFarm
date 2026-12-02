# Craft Paper & Co. Administrator Portal

Standalone React and Vite portal for administrators, supervisors, and staff. It connects directly to the shared Supabase project; it does not need the parent project folder, PHP, or MariaDB.

## Run locally

Requirements: Node.js 18+ and access to the shared Supabase project.

1. Copy `.env.example` to `.env.local`.
2. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` to the values for the shared Supabase project.
3. Run `npm install`, then `npm run dev` from this repository. Open `http://127.0.0.1:5174`.
4. Build for production with `npm run build`; Vite writes the static site to `dist/`.

## Deploy on Vercel

Import this repository as its own Vercel project. Set the root directory to `.`, framework preset to Vite, build command to `npm run build`, and output directory to `dist`. Add the two `VITE_SUPABASE_*` environment variables for Production and any Preview environments, then deploy. Redeploy after changing environment variables.

The included `vercel.json` sets security headers and permits the portal's Supabase API and Google Fonts requests. Supabase's publishable key is intended for browser use; never put a secret or `service_role` key in this app or in a `VITE_*` variable.

## Shared database

Apply the migrations through `20261123090000_portal_cleanup_helpers.sql` in timestamp order. Run `Customer/supabase/customer-portal-setup.sql` next, then apply `20261123130000_admin_access_inventory_and_deletion.sql` as the final migration; that final migration tightens the customer workflow policies created by the Customer setup. For a previously configured project, apply the final migration directly after its existing Customer setup. Apply `20261123160000_staff_username_accounts.sql` after these migrations to enable username-based staff accounts.

Configure the Supabase Auth Site URL to the Customer production URL (for customer email confirmation links) and add both deployed portal URLs to the allowed redirect URLs. Ensure Row Level Security and the role-checked functions from the migrations remain enabled.

## Account management functions

The administrator portal can invite staff and supervisors by email, or create username-based accounts with a one-time temporary password. Those accounts must replace the temporary password at first sign-in. The portal can also block or restore customer sign-in. Run these commands from this folder after linking the Supabase project with the Supabase CLI:

```text
supabase functions deploy manage-accounts
supabase functions deploy delete-customer-account
```

Set `ALLOWED_ORIGINS` as a Supabase Function secret to a comma-separated list of the administrator and customer portal origins, including local development origins when needed (for example, `http://127.0.0.1:5174,http://127.0.0.1:5173,https://admin.example.com,https://shop.example.com`). Set `STAFF_INVITE_REDIRECT_URL` to the administrator portal URL, and add that URL to Supabase Auth's allowed redirect URLs. The service role key stays in Supabase's server environment; it must never be added to either portal's `.env.local`.

```text
supabase secrets set ALLOWED_ORIGINS="http://127.0.0.1:5174,http://127.0.0.1:5173,https://admin.example.com,https://shop.example.com"
supabase secrets set STAFF_INVITE_REDIRECT_URL="https://admin.example.com/"
```

Staff invitations require Supabase email delivery to be configured. After deploying a change to these functions, redeploy them with the same CLI commands.

## Files

- `src/`: portal source
- `supabase/migrations/`: shared database schema, policies, and RPCs
- `.env.example`: safe environment-variable template; it contains no credentials
- `vercel.json`: deployment security headers
