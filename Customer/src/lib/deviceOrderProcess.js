export async function syncOrderProcesses(supabase, orders, deviceNow = new Date().toISOString()) {
  if (!supabase || !orders?.length) return orders || []
  const orderIds = orders.map((order) => order.id).filter(Boolean)
  if (!orderIds.length) return orders
  const { data, error } = await supabase.rpc('advance_farm_order_processes', {
    target_order_ids: orderIds,
    device_time: deviceNow,
  })
  if (error) throw error
  const updated = new Map((data || []).map((order) => [order.id, order]))
  return orders.map((order) => updated.has(order.id) ? { ...order, ...updated.get(order.id) } : order)
}
