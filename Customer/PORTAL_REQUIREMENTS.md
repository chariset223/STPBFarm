# Craft Paper & Co. Customer Portal Requirements

Planning brief for the customer-facing web portal. This document records the requirements discussed before implementation; it is not a final database schema or price list.

## Purpose and access

- Customers use a separate customer portal to browse premade products, request custom packaging, view quotes, and manage their orders.
- Customers register and sign in with an email and password created for Craft Paper & Co. Google sign-in is intentionally not supported.
- Staff accounts are managed through the internal administration hierarchy. Customer registration is separate from staff account creation.
- Customers can view only their own profile, quotes, designs, and orders.

## Product choices and dimensions

- Premade products can be purchased directly through the portal.
- Each product offers four preset size choices: Small, Medium, Large, and Extra Large. The exact dimensions for these presets will be decided later; do not invent or publish preset measurements as confirmed specifications.
- A customer can choose custom dimensions for any product, including products that also offer preset sizes. Dimensions are entered in centimeters.
- For flat products, such as wrapping paper, collect length and width.
- For boxes and other three-dimensional packaging, collect length, width, and height.
- Validate that required dimensions are positive and show the customer which measurements apply to the selected product.

## Custom design and packaging requests

- Customers may provide their own design file or describe the design they want.
- Custom packaging may include a customer message, a design, or both, where appropriate for the product.
- A staff member prepares the design proposal for the customer to review.
- The customer can approve the proposal or request a revision. Revisions return to staff for another design proposal and customer review.
- Keep uploaded artwork, design descriptions, and order-specific messages attached to the relevant quote or order, with access limited to the customer and authorized staff.

## Quotes and pricing

- Custom orders begin as quote requests; the customer does not place a confirmed custom order until they accept the quote.
- Staff create quotes using the established pricing criteria.
- If a request falls outside those criteria, staff escalate it to a supervisor. The supervisor sets a price based on raw materials, labor, and other costs.
- The customer must be able to review the quote and accept or decline it before production proceeds. If the design requires customer approval, that approval is also required before production proceeds.
- Show the customer the quote total and relevant quote details without exposing internal cost breakdowns, pricing rules, staff-only notes, or escalation discussions.
- The exact preset dimensions and the detailed pricing criteria remain future decisions and should be configurable rather than hard-coded as settled policy.

## Orders, tracking, and reorders

- Customers can view their order history and reorder a previous product/order.
- Customer-facing delivery tracking uses only these stages, in order:
  1. Placed
  2. Packed
  3. Shipped
  4. Out for delivery
  5. Received
- Do not show customers internal production stages such as Queued, In production, Quality check, or Ready to pack. Those stages are for staff workflows.
- Show the current delivery stage and relevant order summary in the customer portal. Tracking should stay high-level rather than expose detailed staff operations.

## Data and reporting boundary

- The overall system will send sales and trend data through an ETL process to the connected superadmin / business-intelligence system for the school project.
- Structured sales and customer information may be included in that reporting flow as discussed.
- Exclude order-specific customer requests from the ETL/reporting dataset, including design descriptions, uploaded artwork, and customer messages tied to a specific order.
- Preserve customer privacy in portal queries and database policies; reporting access does not grant customers access to other customers' records.

## Implementation and deployment notes

- Customer and Administrator are separate React/Vite repositories that share one Supabase project.
- Customer-specific order functions are in this repository's `supabase/` folder; the shared schema and security policies are in the Administrator repository's Supabase migrations.
- Product photos are included in this repository under `images/`.
- Customer profile, quote, and order access is enforced by Supabase Row Level Security and role-checked functions.
- Keep catalog prices and specifications clearly identified as sample values until approved pricing and dimensions are supplied.
