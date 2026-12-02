import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY
export const supabaseReady = Boolean(url && key)
export const supabase = supabaseReady ? createClient(url, key, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } }) : null

export async function loadFarmSession() {
  if (!supabase) return { user: null, products: [], orders: [], addresses: [], serviceThreads: [], serviceAvailable: false }
  const { error: stockArrivalError } = await supabase.rpc('complete_due_farm_stock_restocks')
  if (stockArrivalError && !['PGRST202', '42883'].includes(stockArrivalError.code)) throw stockArrivalError
  const { data: { user }, error } = await supabase.auth.getUser()
  if (error && error.name !== 'AuthSessionMissingError') throw error
  const products = await supabase.from('farm_products').select('*').eq('active', true).order('name')
  if (products.error) throw products.error
  if (!user) return { user: null, products: products.data || [], orders: [], addresses: [], serviceThreads: [], serviceAvailable: false }
  const [profile, orders, addresses, serviceThreads] = await Promise.all([
    supabase.from('farm_customers').select('*').eq('id', user.id).maybeSingle(),
    supabase.from('farm_orders').select('id,order_number,status,total_amount,delivery_fee,payment_method,payment_status,created_at,delivery_address_label,delivery_address,delivery_province,delivery_city_municipality,delivery_barangay,delivery_street_subdivision,delivery_house_block_lot,farm_order_items(id,product_form,quantity,unit_price,farm_products(name,unit))').order('created_at', { ascending: false }),
    supabase.from('farm_customer_addresses').select('*').order('created_at'),
    supabase.from('farm_customer_service_threads').select('id,customer_id,assigned_staff_id,order_id,subject,category,status,created_at,last_message_at').eq('customer_id', user.id).order('last_message_at', { ascending: false }),
  ])
  for (const result of [profile, orders, addresses]) if (result.error) throw result.error
  const serviceMissing = serviceThreads.error?.code === '42P01' || serviceThreads.error?.code === 'PGRST205'
  if (serviceThreads.error && !serviceMissing) throw serviceThreads.error
  return { user, profile: profile.data, products: products.data || [], orders: orders.data || [], addresses: addresses.data || [], serviceThreads: serviceThreads.data || [], serviceAvailable: !serviceMissing }
}

export async function loadFarmCustomerServiceMessages(threadId) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.from('farm_customer_service_messages').select('id,thread_id,sender_id,body,created_at').eq('thread_id', threadId).order('created_at')
  if (error) throw error
  return data || []
}

export async function createFarmCustomerServiceThread({ subject, message, orderId = null }) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.rpc('create_farm_customer_service_thread', { thread_subject: subject.trim(), thread_category: 'Other', first_message: message.trim(), related_order_id: orderId || null })
  if (error) throw error
  return data
}

export async function sendFarmCustomerServiceMessage(threadId, body) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.rpc('send_farm_customer_service_message', { target_thread_id: threadId, message_body: body.trim() })
  if (error) throw error
  return data
}

export async function signInFarm(email, password) {
  if (!supabase) throw new Error('Add the Supabase URL and publishable key to .env.local first.')
  const { data, error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
  if (error) throw error
  return data.user
}

export async function signUpFarm({ email, password, name, phone }) {
  if (!supabase) throw new Error('Add the Supabase URL and publishable key to .env.local first.')
  const { data, error } = await supabase.auth.signUp({ email: email.trim(), password, options: { data: { display_name: name, phone } } })
  if (error) throw error
  return data
}

export async function saveFarmCustomerAddress(addressParts, addressId = null) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data: { user }, error: userError } = await supabase.auth.getUser()
  if (userError) throw userError
  if (!user) throw new Error('Sign in to save your delivery address.')
  const payload = {
    customer_id: user.id,
    label: addressParts.label.trim(),
    delivery_province: addressParts.delivery_province.trim(),
    delivery_city_municipality: addressParts.delivery_city_municipality.trim(),
    delivery_barangay: addressParts.delivery_barangay.trim(),
    delivery_street_subdivision: addressParts.delivery_street_subdivision.trim(),
    delivery_house_block_lot: addressParts.delivery_house_block_lot.trim(),
  }
  const query = addressId
    ? supabase.from('farm_customer_addresses').update(payload).eq('id', addressId).eq('customer_id', user.id)
    : supabase.from('farm_customer_addresses').insert(payload)
  const { data, error } = await query.select('*').single()
  if (error) throw error
  return data
}

export async function deleteFarmCustomerAddress(addressId) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data: { user }, error: userError } = await supabase.auth.getUser()
  if (userError) throw userError
  if (!user) throw new Error('Sign in to remove a saved address.')
  const { error } = await supabase.from('farm_customer_addresses').delete().eq('id', addressId).eq('customer_id', user.id)
  if (error) throw error
}

export async function signOutFarm() { if (supabase) { const { error } = await supabase.auth.signOut(); if (error) throw error } }
export async function createFarmOrder(items, deliveryAddressId, paymentOption = 'cod', paymentMethod = 'cod') {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.rpc('place_farm_customer_order_v2', { order_items: items.map(item => ({ product_id: item.id, product_form: item.product_form || 'raw', quantity: Number(item.qty) })), delivery_address_id: deliveryAddressId, payment_choice: paymentOption, method_choice: paymentMethod })
  if (error) throw error
  return Array.isArray(data) ? data[0] : data
}
export async function recordFarmMockPayment(orderId, result, method) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.rpc('record_farm_mock_payment', { target_order_id: orderId, payment_result: result, selected_method: method })
  if (error) throw error
  return Array.isArray(data) ? data[0] : data
}
export async function updateFarmPendingPayment(orderId, paymentOption, method = 'cod') {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.rpc('update_farm_pending_payment', { target_order_id: orderId, payment_choice: paymentOption, selected_method: method })
  if (error) throw error
  return Array.isArray(data) ? data[0] : data
}

export async function cancelFarmCustomerOrder(orderId) {
  if (!supabase) throw new Error('Supabase is not configured.')
  const { data, error } = await supabase.rpc('cancel_own_farm_order', { target_order_id: orderId })
  if (error) throw error
  return data
}
