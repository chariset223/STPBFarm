import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

async function verifySignature(rawBody: string, header: string, secret: string, liveMode: boolean) {
  const parts = Object.fromEntries(header.split(',').map(part => part.trim().split('=')))
  const signature = liveMode ? parts.li : parts.te
  if (!parts.t || !signature) return false
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  const bytes = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`${parts.t}.${rawBody}`))
  const expected = [...new Uint8Array(bytes)].map(value => value.toString(16).padStart(2, '0')).join('')
  if (expected.length !== signature.length) return false
  let mismatch = 0
  for (let i = 0; i < expected.length; i++) mismatch |= expected.charCodeAt(i) ^ signature.charCodeAt(i)
  return mismatch === 0
}

Deno.serve(async request => {
  if (request.method !== 'POST') return new Response('POST required', { status: 405 })
  try {
    const rawBody = await request.text()
    const signature = request.headers.get('Paymongo-Signature') || request.headers.get('X-Paymongo-Signature') || ''
    const webhookSecret = Deno.env.get('PAYMONGO_WEBHOOK_SECRET')
    if (!webhookSecret) return new Response('Webhook secret is not configured', { status: 503 })
    const payload = JSON.parse(rawBody)
    const envelope = payload.data
    const event = envelope?.attributes
    if (!event || !await verifySignature(rawBody, signature, webhookSecret, Boolean(event.livemode))) return new Response('Invalid signature', { status: 401 })
    if (event.type === 'checkout_session.payment.paid') {
      const session = event.data
      const attributes = session?.attributes || {}
      const paidPayment = (attributes.payments || []).find((payment: any) => payment?.attributes?.status === 'paid')
      const orderNumber = attributes.reference_number
      if (!paidPayment || !orderNumber) return new Response(JSON.stringify({ received: true, skipped: true }), { status: 200, headers: { 'Content-Type': 'application/json' } })
      const paidAmount = Number(paidPayment.attributes.amount)
      const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } })
      const { data: order, error: orderError } = await admin.from('farm_orders').select('id,total_amount,status,payment_status,paymongo_checkout_session_id').eq('order_number', orderNumber).maybeSingle()
      if (orderError) throw orderError
      if (!order) return new Response(JSON.stringify({ received: true, reconciliation_required: true }), { status: 200, headers: { 'Content-Type': 'application/json' } })
      const expectedAmount = Math.round(Number(order.total_amount) * 100)
      if (paidAmount !== expectedAmount || order.paymongo_checkout_session_id !== session.id) {
        console.error('PayMongo paid event does not match farm order', orderNumber)
        return new Response(JSON.stringify({ received: true, reconciliation_required: true }), { status: 200, headers: { 'Content-Type': 'application/json' } })
      }
      if (order.status === 'Rejected') return new Response(JSON.stringify({ received: true, skipped: true }), { status: 200, headers: { 'Content-Type': 'application/json' } })
      if (order.payment_status !== 'paid') {
        const { error: updateError } = await admin.from('farm_orders').update({ status: 'Placed', payment_status: 'paid', paymongo_payment_id: paidPayment.id }).eq('id', order.id).eq('payment_status', 'pending')
        if (updateError) throw updateError
      }
    } else if (event.type === 'payment.refund.updated') {
      const refund = event.data
      const paymentId = refund?.attributes?.payment_id
      const refundStatus = refund?.attributes?.status
      if (paymentId && refund?.id && ['succeeded', 'failed', 'processing', 'pending'].includes(refundStatus)) {
        const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } })
        const paymentStatus = refundStatus === 'succeeded' ? 'refunded' : refundStatus === 'failed' ? 'refund_failed' : 'refund_pending'
        const { error: updateError } = await admin.from('farm_orders').update({ paymongo_refund_id: refund.id, payment_status: paymentStatus }).eq('paymongo_payment_id', paymentId).eq('payment_status', 'refund_pending')
        if (updateError) throw updateError
      }
    }
    return new Response(JSON.stringify({ received: true }), { status: 200, headers: { 'Content-Type': 'application/json' } })
  } catch (error) {
    console.error('paymongo-webhook failed', error)
    return new Response('Webhook processing failed', { status: 500 })
  }
})
