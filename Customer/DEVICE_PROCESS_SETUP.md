# Device-clock order process

Order delivery stages are persisted on the order in Supabase. The process starts when the order is placed (or when online payment is confirmed) and advances after:

- Placed: first 8 hours
- Packed: next 8 hours
- Shipped: next 2 days
- Out for delivery: next 1 day
- Received: permanent after 88 elapsed hours

The portals check for device-clock changes every second and synchronize accumulated elapsed time with Supabase at least every 15 seconds, when a tab regains focus, and when it becomes visible. Moving a device date/time forward can accelerate the persisted process. The database never subtracts elapsed time: moving a clock backward cannot reverse a stage, and server time keeps adding elapsed time while the customer is logged out or switches devices. After login, the portal catches up and all devices show the same saved status. Received is permanent in the database.

Apply `device-calendar-order-process.sql` last in the Supabase SQL editor, after the other setup files (`system4-setup.sql`, `employee-support-migration.sql`, `sales-stock-payments-migration.sql`, `mock-payment-demo-migration.sql`, and `payment-pending-order-guard.sql`). It adds process elapsed-time fields, installs the database progression function and payment-start trigger, and revokes authenticated access to the old `update_farm_order_status` RPC, so staff can no longer manually advance an order. It backfills existing order elapsed time from the server clock and each order's creation time.

Awaiting-payment orders remain there until payment is complete. Cancelled and rejected orders remain terminal and are not advanced by the timer. Staff's separate reject/refund actions are unchanged.
