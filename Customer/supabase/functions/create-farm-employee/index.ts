import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const json = (body: unknown, status = 200, origin = '*') => new Response(JSON.stringify(body), {
  status,
  headers: {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
    'Content-Type': 'application/json',
  },
})

Deno.serve(async request => {
  const origin = request.headers.get('Origin') || '*'
  if (request.method === 'OPTIONS') return new Response('ok', {
    headers: {
      'Access-Control-Allow-Origin': origin,
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Vary': 'Origin',
    },
  })
  if (request.method !== 'POST') return json({ error: 'POST required.' }, 405, origin)

  try {
    const authorization = request.headers.get('Authorization')
    if (!authorization?.startsWith('Bearer ')) return json({ error: 'Sign in as an administrator first.' }, 401, origin)

    const url = Deno.env.get('SUPABASE_URL')
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY')
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
    const employeePortalUrl = Deno.env.get('EMPLOYEE_PORTAL_URL')
    if (!url || !anonKey || !serviceKey) return json({ error: 'Employee account service is not configured.' }, 503, origin)

    const caller = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false },
    })
    const { data: { user }, error: authError } = await caller.auth.getUser()
    if (authError || !user) return json({ error: 'Your sign-in expired. Sign in again.' }, 401, origin)

    const admin = createClient(url, serviceKey, { auth: { persistSession: false } })
    const { data: adminProfile, error: profileError } = await admin
      .from('user_profiles')
      .select('organization_id,role,is_active')
      .eq('id', user.id)
      .maybeSingle()
    if (profileError) throw profileError
    if (adminProfile?.role !== 'administrator' || !adminProfile.is_active || !adminProfile.organization_id) {
      return json({ error: 'Active administrator access is required to add staff.' }, 403, origin)
    }

    const body = await request.json()
    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : ''
    const displayName = typeof body.display_name === 'string' ? body.display_name.trim() : ''
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) return json({ error: 'Enter a valid work email.' }, 400, origin)
    if (!displayName || displayName.length > 120) return json({ error: 'Enter a name up to 120 characters.' }, 400, origin)

    let authUser = null
    for (let page = 1; page <= 100; page += 1) {
      const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 })
      if (error) throw error
      authUser = data.users.find(item => item.email?.toLowerCase() === email) || null
      if (authUser || data.users.length < 1000) break
    }

    let invitationSent = false
    if (!authUser) {
      if (!employeePortalUrl) return json({ error: 'Set EMPLOYEE_PORTAL_URL on the Supabase function before inviting staff.' }, 503, origin)
      const { data, error } = await admin.auth.admin.inviteUserByEmail(email, {
        data: { display_name: displayName },
        redirectTo: employeePortalUrl,
      })
      if (error || !data.user) {
        console.error('Could not invite farm employee', error)
        return json({ error: error?.message || 'Supabase could not send the staff invitation.' }, 502, origin)
      }
      authUser = data.user
      invitationSent = true
    }

    const { data: existingProfile, error: existingProfileError } = await admin
      .from('user_profiles')
      .select('id,organization_id')
      .eq('id', authUser.id)
      .maybeSingle()
    if (existingProfileError) {
      if (invitationSent) await admin.auth.admin.deleteUser(authUser.id)
      throw existingProfileError
    }
    if (existingProfile) {
      if (invitationSent) await admin.auth.admin.deleteUser(authUser.id)
      if (existingProfile.organization_id !== adminProfile.organization_id) {
        return json({ error: 'This login is already connected to another farm organization.' }, 409, origin)
      }
      return json({ error: 'This login already has farm access.' }, 409, origin)
    }

    const { error: insertError } = await admin.from('user_profiles').insert({
      id: authUser.id,
      organization_id: adminProfile.organization_id,
      display_name: displayName,
      email,
      role: 'staff',
      is_active: true,
      is_on_duty: false,
    })
    if (insertError) {
      if (invitationSent) await admin.auth.admin.deleteUser(authUser.id)
      throw insertError
    }

    return json({ success: true, invitation_sent: invitationSent }, 200, origin)
  } catch (error) {
    console.error('create-farm-employee failed', error)
    return json({ error: error instanceof Error ? error.message : 'Could not create the staff account.' }, 500, origin)
  }
})
