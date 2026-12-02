# Administrator Portal Specification

## Objective

One role-aware portal for administrators, supervisors, and staff. Administrators review sales, accounts, and second-level pricing escalations. Supervisors manage assignments, production queues, first-level pricing, and customer quotes. Staff see assigned work and update internal production stages. Customer-facing delivery stages remain separate.

## Technology and access

- React 19 and Vite 6, deployed as a static site.
- Supabase Auth, Postgres, Row Level Security, and role-checked database functions.
- Staff roles are `staff`, `supervisor`, and `administrator`; account access is controlled by active profiles in the shared organization.
- Customer and Administrator portals use the same Supabase project.

## Local run and deployment

Follow the standalone setup in this repository's [README](README.md). Configure `VITE_SUPABASE_URL` and `VITE_SUPABASE_PUBLISHABLE_KEY` in `.env.local` for local development or in the hosting provider for each deployment environment. Build output is `dist/`.

## Security boundaries

- Keep staff roles and organization membership in protected `user_profiles` rows; never trust editable user metadata for authorization.
- Keep Row Level Security and role-checked RPC authorization enabled.
- Keep quote artwork in the private Supabase Storage bucket and enforce customer ownership, organization access, or staff assignment.
- Never expose internal quote costs and notes in customer responses or analytics.
- Never expose a Supabase secret or `service_role` key in browser code or a `VITE_*` variable.
