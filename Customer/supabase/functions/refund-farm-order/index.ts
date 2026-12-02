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
    if (!authorization?.startsWith('Bearer ')) return json({ error: 'Sign in required.' }, 401)
    const url = Deno.env.get('SUPABASE_URL')!
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
    const secretKey = Deno.env.get('PAYMONGO_SECRET_KEY')
    if (!secretKey) return json({ error: 'PayMongo server settings are missing.' }, 503)
    const userClient = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false } })
    const { data: { user } } = await userClient.auth.getUser()
    if (!user) return json({ error: 'Your sign-in expired.' }, 401)
    const admin = createClient(url, serviceKey, { auth: { persistSession: false } })
    const { data: profile, error: profileError } = await admin.from('user_profiles').select('organization_id,role,is_active').eq('id', user.id).maybeSingle()
    if (profileError) throw profileError
    if (!profile?.is_active || profile.role !== 'staff') return json({ error: 'Active farm staff access is required.' }, 403)
    const { order_id: orderId } = await request.json()
    const { data: order, error: orderError } = await admin.from('farm_orders').select('id,organization_id,order_number,status,total_amount,payment_status,paymongo_payment_id,paymongo_refund_id').eq('id', orderId).eq('organization_id', profile.organization_id).maybeSingle()
    if (orderError) throw orderError
    if (!order || !['Rejected', 'Cancelled'].includes(order.status) || !['refund_pending', 'refund_failed'].includes(order.payment_status) || !order.paymongo_payment_id) return json({ error: 'This order is not eligible for a payment refund.' }, 409)
    if (order.payment_status === 'refund_pending' && order.paymongo_refund_id) return json({ status: 'refund_pending', refund_id: order.paymongo_refund_id })
    const idempotencyKey = order.paymongo_refund_id ? `farm-refund-${order.id}-retry-${order.paymongo_refund_id}` : `farm-refund-${order.id}`
    await admin.from('farm_orders').update({ payment_status: 'refund_pending' }).eq('id', order.id).eq('payment_status', 'refund_failed')
    const response = await fetch('https://api.paymongo.com/v1/refunds', {
      method: 'POST',
      headers: {
        Authorization: `Basic ${btoa(`${secretKey}:`)}`,
        'Content-Type': 'application/json',
        'Idempotency-Key': idempotencyKey,
      },
      body: JSON.stringify({ data: { attributes: {
        amount: Math.round(Number(order.total_amount) * 100),
        payment_id: order.paymongo_payment_id,
        reason: 'others',
        notes: `Farm order ${order.order_number} cancelled by staff`,
      } } }),
    })
    const gateway = await response.json()
    if (!response.ok) {
      await admin.from('farm_orders').update({ payment_status: 'refund_failed' }).eq('id', order.id).eq('payment_status', 'refund_pending')
      return json({ error: gateway.errors?.[0]?.detail || 'PayMongo could not issue the refund.' }, 502)
    }
    const refund = gateway.data
    const status = refund?.attributes?.status
    const paymentStatus = status === 'succeeded' ? 'refunded' : status === 'failed' ? 'refund_failed' : 'refund_pending'
    const { error: saveError } = await admin.from('farm_orders').update({ paymongo_refund_id: refund?.id, payment_status: paymentStatus }).eq('id', order.id).eq('payment_status', 'refund_pending')
    if (saveError) throw saveError
    return json({ status: paymentStatus, refund_id: refund?.id })
  } catch (error) {
    console.error('refund-farm-order failed', error)
    return json({ error: error instanceof Error ? error.message : 'Could not issue the refund.' }, 500)
  }
})
