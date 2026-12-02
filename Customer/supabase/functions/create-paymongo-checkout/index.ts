import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
}
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })

Deno.serve(async request => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })
  if (request.method !== 'POST') return json({ error: 'POST required' }, 405)
  try {
    const authorization = request.headers.get('Authorization')
    if (!authorization?.startsWith('Bearer ')) return json({ error: 'Sign in before starting checkout.' }, 401)
    const url = Deno.env.get('SUPABASE_URL')!
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    const secretKey = Deno.env.get('PAYMONGO_SECRET_KEY')
    const portalUrl = Deno.env.get('CUSTOMER_PORTAL_URL')
    if (!secretKey || !portalUrl) return json({ error: 'PayMongo or customer portal server settings are missing.' }, 503)

    const userClient = createClient(url, anonKey, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false } })
    const { data: { user }, error: authError } = await userClient.auth.getUser()
    if (authError || !user) return json({ error: 'Your sign-in expired. Sign in again before checkout.' }, 401)
    const { order_id: orderId } = await request.json()
    if (typeof orderId !== 'string') return json({ error: 'Order reference is required.' }, 400)

    const admin = createClient(url, serviceKey, { auth: { persistSession: false } })
    const { data: order, error: orderError } = await admin.from('farm_orders').select('id,order_number,customer_id,total_amount,delivery_fee,payment_method,payment_status,status,paymongo_checkout_session_id').eq('id', orderId).eq('customer_id', user.id).maybeSingle()
    if (orderError) throw orderError
    if (!order || order.status !== 'Awaiting payment' || order.payment_status !== 'pending') return json({ error: 'This order is not waiting for online payment.' }, 409)
    if (order.paymongo_checkout_session_id) {
      const existingResponse = await fetch(`https://api.paymongo.com/v2/checkout_sessions/${order.paymongo_checkout_session_id}`, {
        headers: { Authorization: `Basic ${btoa(`${secretKey}:`)}` },
      })
      const existing = await existingResponse.json()
      const existingUrl = existing.data?.attributes?.checkout_url
      if (existingResponse.ok && existing.data?.attributes?.status === 'active' && existingUrl) return json({ checkout_url: existingUrl })
      // Expired or cancelled sessions can be replaced while the order is still unpaid.
    }
    const { data: items, error: itemsError } = await admin.from('farm_order_items').select('quantity,unit_price,farm_products(name)').eq('order_id', order.id)
    if (itemsError) throw itemsError
    if (!items?.length) return json({ error: 'This order has no items.' }, 400)

    const method = order.payment_method === 'card_debit' || order.payment_method === 'card_credit' ? 'card' : order.payment_method
    if (!['gcash', 'paymaya', 'card'].includes(method)) return json({ error: 'This payment method is not supported.' }, 400)
    const lineItems = items.map((item: any) => ({
      name: `${item.farm_products?.name || 'Farm crop'} · ${Number(item.quantity).toLocaleString()} units`,
      amount: Math.round(Number(item.quantity) * Number(item.unit_price) * 100),
      currency: 'PHP',
      quantity: 1,
    }))
    lineItems.push({ name: 'Delivery fee', amount: Math.round(Number(order.delivery_fee) * 100), currency: 'PHP', quantity: 1 })
    const portal = portalUrl.replace(/\/$/, '')
    const payload = {
      data: { attributes: {
        line_items: lineItems,
        payment_method_types: [method],
        success_url: `${portal}/?payment=success&order=${encodeURIComponent(order.order_number)}`,
        cancel_url: `${portal}/?payment=cancelled&order=${encodeURIComponent(order.order_number)}`,
        reference_number: order.order_number,
        send_email_receipt: true,
        description: `S.T.P.B farm order ${order.order_number}`,
      } },
    }
    const gatewayResponse = await fetch('https://api.paymongo.com/v2/checkout_sessions', {
      method: 'POST',
      headers: {
        Authorization: `Basic ${btoa(`${secretKey}:`)}`,
        'Content-Type': 'application/json',
        'Idempotency-Key': `farm-order-${order.id}-${crypto.randomUUID()}`,
      },
      body: JSON.stringify(payload),
    })
    const gateway = await gatewayResponse.json()
    if (!gatewayResponse.ok) return json({ error: gateway.errors?.[0]?.detail || 'PayMongo could not start checkout.' }, 502)
    const sessionId = gateway.data?.id
    const checkoutUrl = gateway.data?.attributes?.checkout_url
    if (!sessionId || !checkoutUrl) return json({ error: 'PayMongo returned an incomplete checkout session.' }, 502)
    const { error: saveError } = await admin.from('farm_orders').update({ paymongo_checkout_session_id: sessionId }).eq('id', order.id).eq('payment_status', 'pending')
    if (saveError) throw saveError
    return json({ checkout_url: checkoutUrl })
  } catch (error) {
    console.error('create-paymongo-checkout failed', error)
    return json({ error: error instanceof Error ? error.message : 'Could not start online checkout.' }, 500)
  }
})
