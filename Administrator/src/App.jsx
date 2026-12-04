import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { createClient } from '@supabase/supabase-js'
import EmployeeManager from './components/EmployeeManager.jsx'
import ServiceInbox from './components/ServiceInbox.jsx'
import AdminProductCatalog from './components/AdminProductCatalog.jsx'
import StockManager from './components/StockManager.jsx'
import Plantation from './components/Plantation.jsx'
import { syncOrderProcesses } from './lib/deviceOrderProcess.js'
import './index.css'

const url = import.meta.env.VITE_SUPABASE_URL
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY
const db = url && key ? createClient(url, key, { auth: { persistSession: true, autoRefreshToken: true } }) : null
const roleLabel = { staff: 'Farm Staff', supervisor: 'Data Analyst', administrator: 'Administrator' }
const rolePages = {
  administrator: ['Dashboard', 'Stocks', 'Plantation', 'Crop Products', 'Users & Account'],
  supervisor: ['Dashboard', 'Stocks', 'Crop Products', 'Transaction/Sales', 'Reports'],
  staff: ['Dashboard', 'Stocks', 'Orders', 'Customer Service'],
}
const emptyData = { products: [], stockSets: [], stockSetsAvailable: true, plantationCycles: [], plantationAvailable: true, orders: [], customers: [], employees: [], serviceThreads: [], serviceAvailable: true }
const peso = value => new Intl.NumberFormat('en-PH', { style: 'currency', currency: 'PHP', maximumFractionDigits: 2 }).format(Number(value) || 0)
const date = value => value ? new Date(value).toLocaleDateString('en-PH', { month: 'short', day: 'numeric', year: 'numeric' }) : '—'
const missingServiceSchema = error => error?.code === '42P01' || error?.code === 'PGRST205'

export default function App() {
  const [darkMode, setDarkMode] = useState(() => { try { return localStorage.getItem('farm-employee-theme') === 'dark' } catch { return false } })
  const [user, setUser] = useState(null)
  const [profile, setProfile] = useState(null)
  const [page, setPage] = useState('Dashboard')
  const [data, setData] = useState(emptyData)
  const ordersRef = useRef(data.orders)
  const stockSetsAvailableRef = useRef(false)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [form, setForm] = useState({})
  const [busy, setBusy] = useState(false)
  const [serviceThreadId, setServiceThreadId] = useState(null)
  const [serviceMessages, setServiceMessages] = useState([])
  const [serviceMessagesLoading, setServiceMessagesLoading] = useState(false)
  const [serviceMessageError, setServiceMessageError] = useState('')
  const serviceMessageRequest = useRef(0)
  const [serviceBusy, setServiceBusy] = useState(false)
  const [notice, setNotice] = useState('')
  const [cancelDraft, setCancelDraft] = useState(null)
  const [cancelReason, setCancelReason] = useState('')

  useEffect(() => { try { localStorage.setItem('farm-employee-theme', darkMode ? 'dark' : 'light') } catch {} }, [darkMode])

  const role = profile?.role
  const isAdmin = role === 'administrator'
  const isAnalyst = role === 'supervisor'
  const isStaff = role === 'staff'
  const allowedPages = rolePages[role] || []

  const load = useCallback(async () => {
    if (!db) { setLoading(false); return }
    setLoading(true)
    setError('')
    try {
      const { data: { user: currentUser }, error: authError } = await db.auth.getUser()
      if (authError?.name === 'AuthSessionMissingError') {
        setUser(null)
        setProfile(null)
        stockSetsAvailableRef.current = false
        setData(emptyData)
        return
      }
      if (authError) throw authError
      if (!currentUser) {
        setUser(null)
        setProfile(null)
        stockSetsAvailableRef.current = false
        setData(emptyData)
        return
      }
      const profileResult = await db.from('user_profiles').select('id,organization_id,display_name,email,role,is_active,is_on_duty').eq('id', currentUser.id).maybeSingle()
      if (profileResult.error) throw profileResult.error
      let currentProfile = profileResult.data
      if (!currentProfile || !currentProfile.is_active || !rolePages[currentProfile.role]) {
        throw new Error('This account does not have an active farm employee role. Ask an administrator to provision access.')
      }
      if (currentProfile.role === 'staff' && !currentProfile.is_on_duty) {
        const { error: dutyError } = await db.rpc('set_farm_staff_duty', { on_duty: true })
        if (dutyError) throw dutyError
        currentProfile = { ...currentProfile, is_on_duty: true }
      }
      setUser(currentUser)
      setProfile(currentProfile)

      const org = currentProfile.organization_id
      const queries = [
        ['products', db.from('farm_products').select('*').eq('active', true).order('name')],
        ['stockSets', db.from('farm_product_stock_batches').select('id,organization_id,product_id,cycle_number,quantity,remaining_quantity,harvested_at,expires_at,expired_at,flagged_at,flagged_by,dumped_at,dumped_by,set_label').eq('organization_id', org).order('expires_at')],
        ['orders', loadAllFarmRows(() => db.from('farm_orders').select('*,farm_customers(display_name,email),farm_order_items(*,farm_products(name,unit,category))').eq('organization_id', org).order('created_at', { ascending: false }).order('id', { ascending: false }))],
        ['customers', db.from('farm_customers').select('id,display_name,email,phone,created_at').eq('organization_id', org).order('created_at', { ascending: false })],
      ]
      if (isAdminFor(currentProfile)) queries.push(['plantationCycles', db.from('farm_plantation_cycles').select('*').eq('organization_id', org).order('product_id')])
      if (isAdminFor(currentProfile)) queries.push(['employees', db.from('user_profiles').select('id,organization_id,display_name,email,role,is_active,is_on_duty').eq('organization_id', org).order('display_name')])
      const [results, serviceResult] = await Promise.all([
        Promise.all(queries.map(([, query]) => query)),
        currentProfile.role === 'staff'
          ? db.from('farm_customer_service_threads').select('id,organization_id,customer_id,assigned_staff_id,order_id,subject,category,status,created_at,last_message_at,farm_customers(display_name,email),farm_orders(order_number)').eq('organization_id', org).order('last_message_at', { ascending: false })
          : Promise.resolve(null),
      ])
      const next = { ...emptyData }
      results.forEach((result, index) => {
        if (result.error) {
          if (queries[index][0] === 'stockSets' && ['42P01', '42703', 'PGRST204', 'PGRST205'].includes(result.error.code)) next.stockSetsAvailable = false
          else if (queries[index][0] === 'plantationCycles' && ['42P01', '42703', 'PGRST204', 'PGRST205'].includes(result.error.code)) next.plantationAvailable = false
          else throw result.error
          return
        }
        next[queries[index][0]] = result.data || []
      })
      if (serviceResult?.error) {
        if (missingServiceSchema(serviceResult.error)) next.serviceAvailable = false
        else throw serviceResult.error
      } else if (serviceResult) next.serviceThreads = serviceResult.data || []
      next.orders = await syncOrderProcesses(db, next.orders)
      ordersRef.current = next.orders
      stockSetsAvailableRef.current = next.stockSetsAvailable
      setData(next)
    } catch (loadError) {
      setError(loadError.message || 'Could not load farm records.')
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => { load() }, [load])
  useEffect(() => { ordersRef.current = data.orders }, [data.orders])
  useEffect(() => {
    let inFlight = false
    let lastSync = 0
    let previousWall = Date.now()
    let previousPerformance = performance.now()
    const refreshProcesses = async (force = false) => {
      const wall = Date.now()
      const perf = performance.now()
      const clockJump = Math.abs((wall - previousWall) - (perf - previousPerformance)) > 2500
      previousWall = wall
      previousPerformance = perf
      if (!db || inFlight || (!force && !clockJump && wall - lastSync < 15000)) return
      lastSync = wall
      inFlight = true
      try {
        let updatedSets = 0
        if (stockSetsAvailableRef.current) {
          const result = await db.rpc('advance_farm_plantation_cycles', { device_now: new Date().toISOString() })
          updatedSets = result.data
          if (result.error) throw result.error
        }
        const orders = await syncOrderProcesses(db, ordersRef.current)
        ordersRef.current = orders
        setData(current => ({ ...current, orders }))
        if (Number(updatedSets) > 0) await load()
      } catch (processError) {
        setError(processError.message || 'Could not update order progress.')
      } finally { inFlight = false }
    }
    const timer = window.setInterval(() => refreshProcesses(), 1000)
    const onFocus = () => refreshProcesses(true)
    const onVisibility = () => { if (document.visibilityState === 'visible') refreshProcesses(true) }
    window.addEventListener('focus', onFocus)
    document.addEventListener('visibilitychange', onVisibility)
    return () => {
      window.clearInterval(timer)
      window.removeEventListener('focus', onFocus)
      document.removeEventListener('visibilitychange', onVisibility)
    }
  }, [])
  useEffect(() => {
    if (page === 'Customer Service' && isStaff && !serviceThreadId && data.serviceThreads.length) setServiceThreadId(data.serviceThreads[0].id)
  }, [page, isStaff, data.serviceThreads, serviceThreadId])
  const metrics = useMemo(() => ({
    crops: data.products.length,
    stock: data.products.reduce((sum, product) => sum + Number(product.stock_quantity || 0), 0),
    customers: data.customers.length,
    orders: data.orders.length,
    sales: data.orders.filter(order => !['Cancelled', 'Rejected'].includes(order.status)).reduce((sum, order) => sum + Number(order.total_amount || 0), 0),
  }), [data])

  const login = async event => {
    event.preventDefault()
    setBusy(true)
    setError('')
    try {
      const { error: signInError } = await db.auth.signInWithPassword({ email: form.email, password: form.password })
      if (signInError) throw signInError
      await load()
    } catch (loginError) {
      setError(loginError.message)
    } finally { setBusy(false) }
  }

  const logout = async () => {
    let signOutError = ''
    if (profile?.role === 'staff' && profile.is_on_duty) {
      const { error: dutyError } = await db.rpc('set_farm_staff_duty', { on_duty: false })
      if (dutyError) signOutError = 'Signed out, but staff availability could not be updated.'
    }
    await db?.auth.signOut()
    setUser(null)
    setProfile(null)
    setData(emptyData)
    stockSetsAvailableRef.current = false
    setPage('Dashboard')
    setError(signOutError)
  }

  const saveEmployee = async employee => {
    setBusy(true)
    setError('')
    try {
      if (!employee.id) {
        const { data: invitation, error: inviteError } = await db.functions.invoke('create-farm-employee', {
          body: { email: employee.email, display_name: employee.display_name },
        })
        if (inviteError) {
          let message = invitation?.error || inviteError.message || 'Could not create the employee account.'
          if (inviteError.context instanceof Response) {
            try { message = (await inviteError.context.json())?.error || message } catch {}
          }
          throw new Error(message)
        }
        setNotice(invitation?.invitation_sent ? 'Staff account created. An invitation was sent so they can set their password.' : 'Existing login assigned as Farm Staff.')
        await load()
        return true
      }
      const { error: saveError } = await db.rpc('upsert_farm_employee_profile', {
        employee_email: employee.email,
        employee_name: employee.display_name,
        employee_role: employee.role,
        employee_active: employee.is_active ?? true,
        employee_on_duty: employee.role === 'staff' && Boolean(employee.is_on_duty),
      })
      if (saveError) throw saveError
      await load()
      return true
    } catch (saveError) {
      setError(saveError.message || 'Could not save employee access.')
      return false
    } finally { setBusy(false) }
  }

  const loadMessages = useCallback(async threadId => {
    const requestId = ++serviceMessageRequest.current
    if (!db || !threadId) { setServiceMessages([]); setServiceMessagesLoading(false); setServiceMessageError(''); return }
    setServiceMessages([])
    setServiceMessagesLoading(true)
    setServiceMessageError('')
    const { data: messages, error: messageError } = await db.from('farm_customer_service_messages').select('id,thread_id,sender_id,body,created_at').eq('thread_id', threadId).order('created_at')
    if (requestId !== serviceMessageRequest.current) return
    if (messageError) { setServiceMessageError(messageError.message || 'Could not load this conversation.'); setServiceMessagesLoading(false); return }
    setServiceMessages(messages || [])
    setServiceMessagesLoading(false)
  }, [])

  useEffect(() => {
    if (page === 'Customer Service' && isStaff && serviceThreadId) loadMessages(serviceThreadId)
    else { serviceMessageRequest.current++; setServiceMessages([]); setServiceMessagesLoading(false); setServiceMessageError('') }
  }, [page, isStaff, serviceThreadId, loadMessages])

  const sendServiceMessage = async (threadId, body) => {
    setServiceBusy(true)
    setError('')
    try {
      const { error: sendError } = await db.rpc('send_farm_customer_service_message', { target_thread_id: threadId, message_body: body })
      if (sendError) throw sendError
      await loadMessages(threadId)
      await load()
      return true
    } catch (sendError) { setError(sendError.message || 'Could not send the reply.'); return false }
    finally { setServiceBusy(false) }
  }

  const updateServiceStatus = async (threadId, status) => {
    setServiceBusy(true)
    setError('')
    try {
      const { error: statusError } = await db.rpc('set_farm_customer_service_status', { target_thread_id: threadId, next_status: status })
      if (statusError) throw statusError
      await load()
    } catch (statusError) { setError(statusError.message || 'Could not update the conversation.'); }
    finally { setServiceBusy(false) }
  }

  const flagStockSet = async setId => {
    setBusy(true)
    setError('')
    try {
      const { error: flagError } = await db.rpc('flag_farm_stock_batch', { target_batch_id: setId })
      if (flagError) throw flagError
      await load()
      setNotice('Crop set flagged for administrator review.')
    } catch (flagError) { setError(flagError.message || 'Could not flag this crop set.') }
    finally { setBusy(false) }
  }

  const dumpStockSet = async stockSet => {
    if (!window.confirm(`Dump ${stockSet.set_label || 'this crop set'}? Its remaining amount will be removed from stock.`)) return
    setBusy(true)
    setError('')
    try {
      const { error: dumpError } = await db.rpc('dump_farm_stock_batch', { target_batch_id: stockSet.id })
      if (dumpError) throw dumpError
      await load()
      setNotice(`${stockSet.set_label || 'Crop set'} dumped.`)
    } catch (dumpError) { setError(dumpError.message || 'Could not dump this crop set.') }
    finally { setBusy(false) }
  }

  const addProduct = async product => {
    setBusy(true)
    const uploadedPaths = []
    try {
      if (!product.cropPhoto || !product.seedPhoto) throw new Error('Choose both the crop photo and seed photo.')
      const upload = async (file, kind) => {
        if (!file.type.startsWith('image/') || file.size > 10 * 1024 * 1024) throw new Error('Photos must be images smaller than 10 MB.')
        const extension = (file.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '') || 'jpg'
        const path = `${profile.id}/${Date.now()}-${kind}-${Math.random().toString(36).slice(2)}.${extension}`
        const { error: uploadError } = await db.storage.from('farm-product-media').upload(path, file, { contentType: file.type, upsert: false })
        if (uploadError) throw uploadError
        uploadedPaths.push(path)
        return db.storage.from('farm-product-media').getPublicUrl(path).data.publicUrl
      }
      const cropPhotoUrl = await upload(product.cropPhoto, 'crop')
      const seedPhotoUrl = await upload(product.seedPhoto, 'seed')
      const { error: createError } = await db.rpc('create_farm_product', {
        product_name: product.name.trim(), product_price: Number(product.price),
        product_crop_facts: product.cropFacts.trim(), product_seed_facts: product.seedFacts.trim(),
        product_crop_photo_url: cropPhotoUrl, product_seed_photo_url: seedPhotoUrl, product_unit: product.unit,
      })
      if (createError) throw createError
      await load()
      setNotice(`${product.name.trim()} added to the crop catalog.`)
      return true
    } catch (createError) {
      if (uploadedPaths.length) await db.storage.from('farm-product-media').remove(uploadedPaths).catch(() => {})
      throw createError
    } finally { setBusy(false) }
  }

  const updateProduct = async (product, changes) => {
    setBusy(true)
    const uploadedPaths = []
    try {
      const upload = async (file, kind) => {
        if (!file) return null
        if (!file.type.startsWith('image/') || file.size > 10 * 1024 * 1024) throw new Error('Photos must be images smaller than 10 MB.')
        const extension = (file.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '') || 'jpg'
        const path = `${profile.id}/${Date.now()}-${kind}-${Math.random().toString(36).slice(2)}.${extension}`
        const { error: uploadError } = await db.storage.from('farm-product-media').upload(path, file, { contentType: file.type, upsert: false })
        if (uploadError) throw uploadError
        uploadedPaths.push(path)
        return db.storage.from('farm-product-media').getPublicUrl(path).data.publicUrl
      }
      const cropPhotoUrl = await upload(changes.cropPhoto, 'crop')
      const seedPhotoUrl = await upload(changes.seedPhoto, 'seed')
      const { error: updateError } = await db.rpc('update_farm_product', {
        target_product_id: product.id, updated_name: changes.name.trim(), updated_price: Number(changes.price),
        updated_crop_facts: changes.cropFacts.trim(), updated_seed_facts: changes.seedFacts.trim(),
        updated_crop_photo_url: cropPhotoUrl, updated_seed_photo_url: seedPhotoUrl, updated_unit: changes.unit,
      })
      if (updateError) throw updateError
      await load()
      setNotice(`${changes.name.trim()} updated.`)
      return true
    } catch (updateError) {
      if (uploadedPaths.length) await db.storage.from('farm-product-media').remove(uploadedPaths).catch(() => {})
      throw updateError
    } finally { setBusy(false) }
  }

  const rejectOrder = async orderId => {
    if (!window.confirm('Reject this order? Paid orders will be submitted for a refund.')) return
    setBusy(true)
    setError('')
    try {
      const { data: result, error: rejectError } = await db.rpc('reject_farm_order', { target_order_id: orderId })
      if (rejectError) throw rejectError
      if (result?.refund_required) {
        const { data: refund, error: refundError } = await db.functions.invoke('refund-farm-order', { body: { order_id: orderId } })
        if (refundError) throw refundError
        setNotice(refund?.status === 'succeeded' ? 'Order rejected and refund issued.' : 'Order rejected. Refund is being processed.')
      } else setNotice('Order rejected. Cash on delivery was cancelled.')
      await load()
    } catch (rejectError) { setError(rejectError.message || 'Could not reject or refund this order.') }
    finally { setBusy(false) }
  }

  const openCancelDialog = order => {
    setCancelDraft(order)
    setCancelReason('')
    setError('')
  }

  const cancelOrder = async event => {
    event.preventDefault()
    if (!cancelDraft || cancelReason.trim().length < 5) return
    setBusy(true)
    setError('')
    try {
      const { data: result, error: cancelError } = await db.rpc('cancel_farm_order', { target_order_id: cancelDraft.id, cancellation_reason: cancelReason.trim() })
      if (cancelError) throw cancelError
      setCancelDraft(null)
      setCancelReason('')
      if (result?.refund_required) {
        const { data: refund, error: refundError } = await db.functions.invoke('refund-farm-order', { body: { order_id: cancelDraft.id } })
        if (refundError) { await load(); throw refundError }
        setNotice(refund?.status === 'refunded' ? 'Order cancelled and refund issued.' : 'Order cancelled. Refund is being processed.')
      } else if (result?.demo_refund_issued) {
        setNotice('Order cancelled and refund recorded.')
      } else {
        setNotice('Order cancelled. No payment refund was due.')
      }
      await load()
    } catch (cancelError) { setError(cancelError.message || 'Could not cancel or refund this order.') }
    finally { setBusy(false) }
  }

  const retryRefund = async orderId => {
    if (!window.confirm('Retry the payment refund for this order?')) return
    setBusy(true)
    setError('')
    try {
      const { data: refund, error: refundError } = await db.functions.invoke('refund-farm-order', { body: { order_id: orderId } })
      if (refundError) throw refundError
      setNotice(refund?.status === 'refunded' ? 'Refund issued.' : 'Refund request submitted.')
      await load()
    } catch (refundError) { setError(refundError.message || 'Could not retry the refund.') }
    finally { setBusy(false) }
  }

  if (!user) return <div className={`farm-app signin-shell${darkMode ? ' theme-dark' : ''}`}><button type="button" className="employee-theme-toggle signin-theme-toggle" aria-label={darkMode ? 'Switch to light mode' : 'Switch to dark mode'} aria-pressed={darkMode} onClick={() => setDarkMode(value => !value)}>{darkMode ? '☀' : '☾'}</button><section className="signin-card">
    <h1>S.T.P.B Crop &amp; Plant Farm</h1><p>Employee operations portal</p>
    {!db && <div className="error">Set the Supabase project URL and publishable key in .env.local to connect.</div>}
    <form onSubmit={login}><label>Work email<input required autoComplete="username" type="email" value={form.email || ''} onChange={event => setForm({ ...form, email: event.target.value })} /></label><label>Password<input required autoComplete="current-password" type="password" value={form.password || ''} onChange={event => setForm({ ...form, password: event.target.value })} /></label>{error && <div className="error" role="alert">{error}</div>}<button type="submit" className="primary" disabled={!db || busy}>{busy ? 'Signing in…' : 'Sign in'}</button></form>
    <small>Access is assigned by your farm administrator.</small>
  </section></div>

  const currentPage = allowedPages.includes(page) ? page : allowedPages[0] || 'Dashboard'
  const title = currentPage === 'Dashboard' ? 'Dashboard Monitoring' : currentPage
  const pageDescription = currentPage === 'Users & Account'
    ? 'Assign roles and control employee access.'
    : isStaff ? 'Product stocks, order handling and customer service.' : isAnalyst ? 'Read-only sales and stock analysis.' : 'Account management and farm performance overview.'

  return <div className={`farm-app${darkMode ? ' theme-dark' : ''}`}>
    <aside className="sidebar"><div className="brand"><b>S.T.P.B Crop &amp;<br />Plant Farm</b></div>
      <nav aria-label="Farm portal sections">{allowedPages.map((section, index) => <button key={section} className={currentPage === section ? 'active' : ''} onClick={() => setPage(section)}><span>{pageIcon(section, index)}</span>{section}</button>)}</nav>
      <div className="user"><div className="avatar">{(profile.display_name || 'FM').split(' ').map(word => word[0]).slice(0, 2).join('')}</div><div><b>{profile.display_name}</b><small>{roleLabel[role]}</small>{isStaff && <small className={`duty-indicator${profile.is_on_duty ? ' on-duty' : ''}`}>{profile.is_on_duty ? 'On duty · eligible for support' : 'Off duty'}</small>}<button onClick={logout}>Sign out</button></div></div>
    </aside>
    <main><header><span>System　›　<b>{title}</b></span><span className="role-chip">{roleLabel[role]}</span><button type="button" className="employee-theme-toggle" aria-label={darkMode ? 'Switch to light mode' : 'Switch to dark mode'} aria-pressed={darkMode} onClick={() => setDarkMode(value => !value)}>{darkMode ? '☀' : '☾'}</button><button onClick={load}>↻ Refresh</button></header>
      <section className="content"><div className="title"><div><h1>{title}</h1><p>{pageDescription}</p></div></div>
        {error && <div className="error" role="alert">{error}</div>}
        {loading ? <div className="card">Loading farm records…</div> : <>
          {currentPage === 'Dashboard' && <Dashboard metrics={metrics} data={data} role={role} />}
          {currentPage === 'Plantation' && <Plantation products={data.products} cycles={data.plantationCycles} available={data.plantationAvailable} expirationAvailable={data.stockSetsAvailable} />}
          {currentPage === 'Crop Products' && <AdminProductCatalog products={data.products} isAdmin={isAdmin} busy={busy} onCreate={addProduct} onUpdate={updateProduct} />}
          {currentPage === 'Stocks' && <StockManager products={data.products} sets={data.stockSets} available={data.stockSetsAvailable} isAdmin={isAdmin} isStaff={isStaff} busy={busy} onFlag={flagStockSet} onDump={dumpStockSet} />}
          {currentPage === 'Customers' && <Table rows={data.customers} cols={['display_name', 'email', 'phone', 'created_at']} />}
          {currentPage === 'Transaction/Sales' && <Table rows={data.orders.map(order => ({ ...order, customer: order.farm_customers?.display_name }))} cols={['order_number', 'customer', 'created_at', 'total_amount', 'status']} />}
          {currentPage === 'Orders' && <OrderTable orders={data.orders} busy={busy} onCancel={openCancelDialog} onReject={rejectOrder} onRetryRefund={retryRefund} />}
          {currentPage === 'Reports' && <Reports metrics={metrics} data={data} />}
          {currentPage === 'Users & Account' && <EmployeeManager employees={data.employees} onSave={saveEmployee} saving={busy} />}
          {currentPage === 'Customer Service' && <ServiceInbox threads={data.serviceThreads} serviceAvailable={data.serviceAvailable} selectedId={serviceThreadId} messages={serviceMessages} messagesLoading={serviceMessagesLoading} messageError={serviceMessageError} busy={serviceBusy} onSelect={setServiceThreadId} onSend={sendServiceMessage} onStatus={updateServiceStatus} />}
        </>}</section>
    </main>
    {notice && <div className="toast" role="status">{notice}</div>}
    {cancelDraft && <CancelOrderDialog order={cancelDraft} reason={cancelReason} onReasonChange={setCancelReason} onSubmit={cancelOrder} onClose={() => { if (!busy) setCancelDraft(null) }} busy={busy} />}
  </div>
}

function isAdminFor(profile) { return profile?.role === 'administrator' }
function pageIcon(section, index) { return ({ Dashboard: '◫', Stocks: '⬡', 'Crop Products': '♧', 'Transaction/Sales': '▣', Reports: '▥', Orders: '▤', 'Customer Service': '✉', 'Users & Account': '◎' })[section] || ['◫', '⬡', '♧', '▣', '▥'][index] }
async function loadAllFarmRows(queryFactory, pageSize = 1000) {
  const rows = []
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await queryFactory().range(offset, offset + pageSize - 1)
    if (error) return { data: null, error }
    rows.push(...(data || []))
    if (!data || data.length < pageSize) return { data: rows, error: null }
  }
}

function Dashboard({ metrics, data, role }) {
  const [dashboardPage, setDashboardPage] = useState('overview')
  const [graphRange, setGraphRange] = useState('7days')
  const [customFrom, setCustomFrom] = useState(() => localDateInput(new Date(Date.now() - 6 * 86400000)))
  const [customTo, setCustomTo] = useState(() => localDateInput(new Date()))
  const low = data.products.filter(product => Number(product.stock_quantity) <= Number(product.low_stock_threshold || 20))
  const activeOrders = data.orders.filter(order => !['Received', 'Rejected', 'Cancelled'].includes(order.status))
  const cards = [['Products', metrics.crops, 'Active catalog'], ['Stocks', metrics.stock.toLocaleString(), 'Available quantity'], ['Low stock', low.length, 'Need attention'], ['Open Orders', activeOrders.length, 'Need attention']]
  const eligible = data.orders.filter(order => !['Rejected', 'Cancelled'].includes(order.status))
  const sales = eligible.reduce((sum, order) => sum + Number(order.total_amount || 0), 0)
  const paidSales = eligible.filter(order => ['paid', 'demo_paid'].includes(order.payment_status)).reduce((sum, order) => sum + Number(order.total_amount || 0), 0)
  const customers = new Set(data.orders.map(order => order.customer_id).filter(Boolean)).size
  const adminCards = [['Order value', peso(sales), 'Excludes rejected and cancelled'], ['Paid sales', peso(paidSales), 'Successful payments recorded'], ['Delivered', data.orders.filter(order => order.status === 'Received').length, 'Completed orders'], ['Average order', peso(eligible.length ? sales / eligible.length : 0), 'Per order, including delivered'], ['Customers', customers, 'With order history'], ['Awaiting payment', data.orders.filter(order => order.payment_status === 'pending' || order.status === 'Awaiting payment').length, 'Need follow-up']]
  const graph = useMemo(() => buildDashboardGraph(graphRange, customFrom, customTo, data.orders), [graphRange, customFrom, customTo, data.orders])
  const maxOrders = Math.max(1, ...graph.buckets.map(bucket => bucket.orders))
  const flaggedSets = data.stockSets.filter(stockSet => stockSet.flagged_at && !stockSet.dumped_at).length
  const quarantinedCrops = data.products.filter(product => data.stockSets.some(stockSet => stockSet.product_id === product.id && !stockSet.dumped_at && Number(stockSet.remaining_quantity || 0) > 0 && new Date(stockSet.expires_at).getTime() <= Date.now())).length
  return <div className="dashboard-page">
    <section className="dashboard-hero"><div className="dashboard-hero-copy"><span className="dashboard-hero-kicker">FARM OPERATIONS · OVERVIEW</span><h2>Today on the farm</h2><p>Stock, orders, and business performance in one place.</p></div><div className="dashboard-hero-summary"><div><span>Today</span><strong>{date(new Date())}</strong></div><div><span>Orders in progress</span><strong>{activeOrders.length}</strong></div><span className="dashboard-live-pill"><i aria-hidden="true"/>Live overview</span></div></section>
    <div className="chips dashboard-alerts"><span>!　{low.length} products at or below low-stock level</span><span>⚑　{flaggedSets} flagged crop sets</span><span>×　{quarantinedCrops} crops quarantined</span></div>
    <div className="metrics">{cards.map(([label, value, subtitle], index) => <article className="metric" key={label}><span className={`metric-icon m${index}`}>{['⚑', '⬡', '!', '▤'][index]}</span><strong>{value}</strong><small>{label} · {subtitle}</small></article>)}</div>
    {role === 'administrator' && <div className="dashboard-carousel" aria-label="Business overview and reports">
      <div className={`dashboard-carousel-track${dashboardPage === 'reports' ? ' showing-reports' : ''}`}>
        <section className="dashboard-carousel-slide" aria-label="Business overview" aria-hidden={dashboardPage === 'reports'} inert={dashboardPage === 'reports'}>
          <div className="admin-business-summary"><div className="admin-section-heading"><div><h2>Business overview</h2><p>Track sales, customer activity, and order performance.</p></div></div><div className="business-metrics">{adminCards.map(([label, value, note]) => <article className="business-metric" key={label}><small>{label}</small><strong>{value}</strong><span>{note}</span></article>)}</div></div>
        </section>
        <section className="dashboard-carousel-slide" aria-label="Business reports" aria-hidden={dashboardPage !== 'reports'} inert={dashboardPage !== 'reports'}>
          <div className="admin-business-summary dashboard-report-summary"><div className="admin-section-heading"><div><h2>Business reports</h2><p>Detailed sales, order fulfillment, and stock health summary.</p></div></div><Reports metrics={metrics} data={data} /></div>
        </section>
      </div>
      <button className="dashboard-carousel-arrow" type="button" aria-label={dashboardPage === 'overview' ? 'Next page: business reports' : 'Previous page: business overview'} title={dashboardPage === 'overview' ? 'Business reports' : 'Business overview'} onClick={() => setDashboardPage(current => current === 'overview' ? 'reports' : 'overview')}><svg aria-hidden="true" viewBox="0 0 24 24" focusable="false"><path d={dashboardPage === 'overview' ? 'M8 4l8 8-8 8' : 'M16 4l-8 8 8 8'} /></svg></button>
    </div>}
    <section className="dashboard-analytics" aria-label="Orders chart"><div className="graph-controls"><label>Show range<select value={graphRange} onChange={event => setGraphRange(event.target.value)}><option value="today">Today · hourly</option><option value="7days">Past 7 days · daily</option><option value="12weeks">Past 12 weeks · weekly</option><option value="12months">Past 12 months · monthly</option><option value="5years">Past 5 years · yearly</option><option value="custom">Custom date range</option></select></label>{graphRange === 'custom' && <div className="graph-custom-range"><label>From<input type="date" value={customFrom} max={customTo} onChange={event => setCustomFrom(event.target.value)} /></label><label>Up to<input type="date" value={customTo} min={customFrom} onChange={event => setCustomTo(event.target.value)} /></label></div>}</div>{graph.error&&<p className="graph-error" role="alert">{graph.error}</p>}<OrdersChartCard buckets={graph.buckets} maxOrders={maxOrders}/></section>
    {role === 'administrator' && <BusinessAnalytics orders={data.orders} products={data.products} />}
    <div className="lower"><article className="card"><b>Products needing attention</b><Table rows={low.slice(0, 7).map(product => ({ name: product.name, stock: `${Number(product.stock_quantity).toLocaleString()} ${product.unit}`, status: data.stockSets.some(stockSet => stockSet.product_id === product.id && stockSet.flagged_at && !stockSet.dumped_at) ? 'Flagged crop set' : 'Low stock' }))} cols={['name', 'stock', 'status']} /></article><article className="card"><b>Orders requiring attention</b><Table rows={activeOrders.slice(0, 7).map(order => ({ ...order, customer: order.farm_customers?.display_name }))} cols={['order_number', 'customer', 'created_at', 'total_amount', 'status']} /></article></div>
  </div>
}

function localDateInput(value) {
  const dateValue = new Date(value)
  return `${dateValue.getFullYear()}-${String(dateValue.getMonth() + 1).padStart(2, '0')}-${String(dateValue.getDate()).padStart(2, '0')}`
}

function buildDashboardGraph(mode, fromValue, toValue, orders) {
  const now = new Date()
  let unit = 'day'
  let start
  let end
  if (mode === 'today') {
    start = new Date(now.getFullYear(), now.getMonth(), now.getDate())
    end = new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours() + 1)
    unit = 'hour'
  } else if (mode === '7days') {
    end = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1)
    start = new Date(end)
    start.setDate(start.getDate() - 7)
  } else if (mode === '12weeks') {
    end = startOfGraphWeek(now)
    end.setDate(end.getDate() + 7)
    start = new Date(end)
    start.setDate(start.getDate() - 84)
    unit = 'week'
  } else if (mode === '12months') {
    start = new Date(now.getFullYear(), now.getMonth() - 11, 1)
    end = new Date(now.getFullYear(), now.getMonth() + 1, 1)
    unit = 'month'
  } else if (mode === '5years') {
    start = new Date(now.getFullYear() - 4, 0, 1)
    end = new Date(now.getFullYear() + 1, 0, 1)
    unit = 'year'
  } else {
    if (!fromValue || !toValue) return { buckets: [], error: 'Choose both a start and end date.' }
    start = new Date(`${fromValue}T00:00:00`)
    const endDate = new Date(`${toValue}T00:00:00`)
    if (!Number.isFinite(start.getTime()) || !Number.isFinite(endDate.getTime()) || start > endDate) return { buckets: [], error: 'Choose a valid date range with the start on or before the end.' }
    endDate.setDate(endDate.getDate() + 1)
    end = endDate
    const days = Math.max(1, (end - start) / 86400000)
    if (days <= 1) {
      unit = 'hour'
      if (endDate > now) end = new Date(now.getFullYear(), now.getMonth(), now.getDate(), now.getHours() + 1)
    }
    else if (days <= 31) unit = 'day'
    else if (days <= 180) unit = 'week'
    else if (days <= 1095) unit = 'month'
    else unit = 'year'
  }
  const buckets = []
  for (let cursor = new Date(start); cursor < end && buckets.length < 120; cursor = advanceGraphBucket(cursor, unit)) {
    const next = advanceGraphBucket(cursor, unit)
    const bucketOrders = orders.filter(order => {
      const created = new Date(order.created_at)
      return created >= cursor && created < next
    }).length
    buckets.push({
      key: cursor.getTime(),
      endKey: next.getTime(),
      label: graphBucketLabel(cursor, unit),
      dateLabel: cursor.toLocaleDateString('en-PH', { month: 'short', day: 'numeric', year: unit === 'year' ? 'numeric' : undefined }),
      orders: bucketOrders,
    })
  }
  return { buckets, error: buckets.length >= 120 ? 'This date range is too large to display. Choose a shorter range.' : '' }
}

function startOfGraphWeek(value) {
  const start = new Date(value.getFullYear(), value.getMonth(), value.getDate())
  start.setDate(start.getDate() - ((start.getDay() + 6) % 7))
  return start
}

function advanceGraphBucket(value, unit) {
  const next = new Date(value)
  if (unit === 'hour') next.setHours(next.getHours() + 1)
  else if (unit === 'day') next.setDate(next.getDate() + 1)
  else if (unit === 'week') next.setDate(next.getDate() + 7)
  else if (unit === 'month') next.setMonth(next.getMonth() + 1)
  else next.setFullYear(next.getFullYear() + 1)
  return next
}

function graphBucketLabel(value, unit) {
  if (unit === 'hour') return value.toLocaleTimeString('en-PH', { hour: 'numeric' }).replace(' ', '')
  if (unit === 'day') return value.toLocaleDateString('en-PH', { month: 'short', day: 'numeric' })
  if (unit === 'week') return `Week of ${value.toLocaleDateString('en-PH', { month: 'short', day: 'numeric' })}`
  if (unit === 'month') return value.toLocaleDateString('en-PH', { month: 'short', year: '2-digit' })
  return String(value.getFullYear())
}

function OrdersChartCard({ buckets, maxOrders }) {
  const hasData = buckets.some(bucket => bucket.orders > 0)
  const summary = buckets.map(bucket => `${bucket.dateLabel}: ${bucket.orders} orders`).join('; ')
  const ticks = [maxOrders, maxOrders * 0.75, maxOrders * 0.5, maxOrders * 0.25, 0]
  return <article className="card graph-card orders-graph"><div className="card-head"><strong>Orders placed</strong><small>Orders</small></div>{hasData ? <div className="graph-chart-area"><div className="graph-y-axis" aria-hidden="true">{ticks.map((tick, index) => <small key={index}>{tick.toLocaleString('en-PH', { maximumFractionDigits: 1 })}</small>)}</div><div className="graph-bars-scroll"><div className="graph-bars" role="img" aria-label={`Orders by period: ${summary}`} style={{ minWidth: `${Math.max(460, buckets.length * 52)}px` }}>{buckets.map(bucket => { const height = Math.max(bucket.orders > 0 ? 7 : 2, bucket.orders / maxOrders * 100); return <div className="graph-bar-column" key={bucket.key} title={`${bucket.dateLabel}: ${bucket.orders} orders`}><span>{bucket.orders.toLocaleString()}</span><i style={{ height: `${height}%` }}/><small>{bucket.label}</small></div> })}</div></div></div> : <p className="graph-empty">No orders in this range.</p>}</article>
}

function BusinessAnalytics({ orders, products }) {
  const [range, setRange] = useState('12months')
  const [from, setFrom] = useState(() => localDateInput(new Date(Date.now() - 29 * 86400000)))
  const [to, setTo] = useState(() => localDateInput(new Date()))
  const [groupBy, setGroupBy] = useState('time')
  const [measure, setMeasure] = useState('sales')
  const [statusFilter, setStatusFilter] = useState('active')
  const [productFilter, setProductFilter] = useState('all')
  const time = useMemo(() => buildDashboardGraph(range, from, to, orders), [range, from, to, orders])
  const chart = useMemo(() => buildBusinessAnalytics(time.buckets, orders, products, groupBy, measure, statusFilter, productFilter), [time.buckets, orders, products, groupBy, measure, statusFilter, productFilter])
  const max = Math.max(1, ...chart.buckets.map(bucket => bucket.value))
  const formatter = measure === 'sales' ? peso : value => Number(value).toLocaleString('en-PH', { maximumFractionDigits: 2 })
  return <section className="business-explorer" aria-label="Explore business analytics">
    <div className="admin-section-heading"><div><h2>Explore performance</h2><p>Change the time window, grouping, and filters to compare different parts of the business.</p></div></div>
    <div className="analytics-controls">
      <label>Measure<select value={measure} onChange={event => setMeasure(event.target.value)}><option value="sales">Order value</option><option value="orders">Order count</option><option value="units">Units sold</option></select></label>
      <label>Group results by<select value={groupBy} onChange={event => setGroupBy(event.target.value)}><option value="time">Time period</option><option value="product">Product</option><option value="category">Product category</option><option value="status">Order status</option></select></label>
      <label>Time window<select value={range} onChange={event => setRange(event.target.value)}><option value="today">Today · hourly</option><option value="7days">Past 7 days</option><option value="12weeks">Past 12 weeks</option><option value="12months">Past 12 months</option><option value="5years">Past 5 years</option><option value="custom">Custom dates</option></select></label>
      <label>Order status<select value={statusFilter} onChange={event => setStatusFilter(event.target.value)}><option value="active">Active and delivered</option><option value="all">All statuses</option>{['Awaiting payment','Placed','Packed','Shipped','Out for delivery','Received','Rejected','Cancelled'].map(status => <option key={status} value={status}>{status}</option>)}</select></label>
      <label>Product<select value={productFilter} onChange={event => setProductFilter(event.target.value)}><option value="all">All products</option>{products.map(product => <option key={product.id} value={product.id}>{product.name}</option>)}</select></label>
      {range === 'custom' && <div className="analytics-custom-range"><label>From<input type="date" value={from} max={to} onChange={event => setFrom(event.target.value)} /></label><label>Up to<input type="date" value={to} min={from} onChange={event => setTo(event.target.value)} /></label></div>}
    </div>
    {time.error && <p className="graph-error" role="alert">{time.error}</p>}
    <article className="card graph-card analytics-chart-card"><div className="card-head"><strong>{chart.title}</strong><small>{measure === 'sales' ? 'PHP' : measure === 'orders' ? 'Orders' : 'Units'}</small></div>{chart.buckets.length ? <div className="graph-chart-area"><div className="graph-y-axis" aria-hidden="true">{[max, max * .75, max * .5, max * .25, 0].map((value,index)=><small key={index}>{formatter(value)}</small>)}</div><div className="graph-bars-scroll"><div className="graph-bars" role="img" aria-label={chart.buckets.map(item => `${item.label}: ${formatter(item.value)}`).join('; ')} style={{minWidth:`${Math.max(460,chart.buckets.length*58)}px`}}>{chart.buckets.map(item=><div className="graph-bar-column" key={item.key} title={`${item.label}: ${formatter(item.value)}`}><span>{formatter(item.value)}</span><i style={{height:`${Math.max(item.value>0?7:2,item.value/max*100)}%`}}/><small>{item.label}</small></div>)}</div></div></div> : <p className="graph-empty">No matching records in this view.</p>}</article>
  </section>
}

function buildBusinessAnalytics(timeBuckets, orders, products, groupBy, measure, statusFilter, productFilter) {
  if (!timeBuckets.length) return { buckets: [], title: 'Business activity' }
  const start = timeBuckets[0].key
  const end = timeBuckets[timeBuckets.length - 1].endKey
  const inRange = orders.filter(order => {
    const time = new Date(order.created_at).getTime()
    const allowedStatus = statusFilter === 'all' || (statusFilter === 'active' ? !['Cancelled','Rejected'].includes(order.status) : order.status === statusFilter)
    return time >= start && time < end && allowedStatus
  })
  const linesFor = order => (order.farm_order_items || []).filter(line => productFilter === 'all' || line.product_id === productFilter)
  const valueForOrder = order => {
    const lines = linesFor(order)
    if (measure === 'orders') return 1
    if (measure === 'units') return lines.reduce((sum, line) => sum + Number(line.quantity || 0), 0)
    if (['Cancelled','Rejected'].includes(order.status)) return 0
    return productFilter === 'all' ? Number(order.total_amount || 0) : lines.reduce((sum,line)=>sum+Number(line.quantity||0)*Number(line.unit_price||0),0)
  }
  const titleMeasure = measure === 'sales' ? 'Order value' : measure === 'orders' ? 'Orders' : 'Units sold'
  if (groupBy === 'time') return { title: `${titleMeasure} by time`, buckets: timeBuckets.map(bucket => ({ key: bucket.key, label: bucket.label, value: inRange.filter(order => { const time=new Date(order.created_at).getTime(); return time>=bucket.key&&time<bucket.endKey&&linesFor(order).length>0 }).reduce((sum,order)=>sum+valueForOrder(order),0) })) }
  const groups = new Map()
  for (const order of inRange) {
    if (!linesFor(order).length) continue
    if (groupBy === 'status') {
      const label = order.status || 'Unknown'
      const item = groups.get(label) || { value: 0, orders: new Set() }
      item.orders.add(order.id)
      item.value += measure === 'orders' ? 0 : valueForOrder(order)
      groups.set(label, item)
      continue
    }
    for (const line of linesFor(order)) {
      const product = products.find(row => row.id === line.product_id)
      const label = groupBy === 'category' ? (line.farm_products?.category || product?.category || 'Other') : (line.farm_products?.name || product?.name || 'Product')
      const item = groups.get(label) || { value: 0, orders: new Set() }
      item.orders.add(order.id)
      if (measure === 'orders') item.value = item.orders.size
      else if (measure === 'units') item.value += Number(line.quantity || 0)
      else if (!['Cancelled','Rejected'].includes(order.status)) item.value += Number(line.quantity || 0) * Number(line.unit_price || 0)
      groups.set(label, item)
    }
  }
  const buckets = [...groups.entries()].map(([label,item])=>({key:label,label,value:measure==='orders'&&groupBy==='status'?item.orders.size:item.value})).sort((a,b)=>b.value-a.value).slice(0,24)
  return { title: `${titleMeasure} by ${groupBy === 'status' ? 'order status' : groupBy}`, buckets }
}

function Reports({ metrics, data }) {
  const included = data.orders.filter(order => !['Cancelled', 'Rejected'].includes(order.status))
  const sales = included.reduce((sum, order) => sum + Number(order.total_amount || 0), 0)
  const lowStock = data.products.filter(product => Number(product.stock_quantity) <= Number(product.low_stock_threshold || 20)).length
  const delivered = data.orders.filter(order => order.status === 'Received').length
  const stats = [
    ['Order value', peso(sales), 'Excludes rejected and cancelled orders'],
    ['Orders', data.orders.length, `${delivered} delivered`],
    ['Average order', peso(included.length ? sales / included.length : 0), 'Across active and delivered orders'],
    ['Paid sales', peso(included.filter(order => ['paid','demo_paid'].includes(order.payment_status)).reduce((sum, order) => sum + Number(order.total_amount || 0), 0)), 'Payments recorded'],
    ['Products', metrics.crops, `${metrics.stock.toLocaleString()} stock units on hand`],
    ['Stock attention', lowStock + data.stockSets.filter(stockSet => stockSet.flagged_at && !stockSet.dumped_at).length, `${lowStock} low · ${data.stockSets.filter(stockSet => stockSet.flagged_at && !stockSet.dumped_at).length} flagged sets`],
  ]
  return <div className="report-page"><div className="report-intro"><h2>Business reports</h2><p>A consistent snapshot of sales, order fulfillment, and stock health.</p></div><div className="report-grid">{stats.map(([label,value,note],index)=><article className="card report-card" key={label}><span className={`report-icon report-icon-${index%4}`}>{['↗','▤','◷','✓','⬡','⚑'][index]}</span><small>{label}</small><strong>{value}</strong><p>{note}</p></article>)}</div></div>
}

function OrderTable({ orders, busy, onCancel, onReject, onRetryRefund }) {
  return <article className="card customer-orders-card"><div className="card-head"><strong>Customer orders</strong><small>Stages are saved to the order, move forward only, and continue using server time across devices. Staff can cancel any undelivered order and issue or record a refund when payment was taken.</small></div><div className="table-wrap order-table-wrap"><table className="orders-table"><thead><tr><th>Order</th><th>Customer</th><th>Items</th><th>Delivery address</th><th>Total</th><th>Automatic process</th><th>Actions</th></tr></thead><tbody>{orders.map(order => <OrderRow key={order.id} order={order} busy={busy} onCancel={onCancel} onReject={onReject} onRetryRefund={onRetryRefund} />)}{!orders.length&&<tr><td colSpan="7">No customer orders are available.</td></tr>}</tbody></table></div></article>
}

function OrderRow({ order, busy, onCancel, onReject, onRetryRefund }) {
  const items = (order.farm_order_items || []).map(item => `${item.farm_products?.name || 'Crop'} · ${item.quantity} ${item.farm_products?.unit || ''}`).join(', ')
  const processPending = order.status === 'Awaiting payment'
  const canCancel = ['Awaiting payment','Placed','Packed','Shipped','Out for delivery'].includes(order.status) && ['paid','demo_paid','cod_due','pending'].includes(order.payment_status)
  return <tr><td>{order.order_number}<small className="table-subline">{date(order.created_at)}</small></td><td>{order.farm_customers?.display_name || order.farm_customers?.email || 'Customer'}</td><td className="order-items-cell">{items || '—'}</td><td className="address-cell">{order.delivery_address || 'No saved address'}</td><td>{peso(order.total_amount)}<small className="table-subline">{order.payment_method==='mock'?'Demo payment':order.payment_method||'—'} · {order.payment_status==='demo_paid'?'paid (demo)':order.payment_status==='demo_refunded'?'demo refund recorded':order.payment_status||'unpaid'}</small></td><td><span className={`status ${order.status==='Rejected'||order.payment_status==='refund_failed'?'red':''}`}>{order.status}{order.payment_status==='refund_pending'?' · Refund pending':order.payment_status==='refunded'?' · Refunded':order.payment_status==='refund_failed'?' · Refund failed':''}</span><small className="table-subline">{processPending?'Starts after payment clears':'Automatically advances by device date and time'}</small></td><td><div className="table-action">{order.status==='Awaiting payment'?<small className="table-subline">{order.payment_method==='mock'?'Demo payment':'Payment'} required before processing</small>:!['Rejected','Received','Cancelled'].includes(order.status)&&<button className="reject-order" type="button" disabled={busy||!['Placed','Packed'].includes(order.status)||order.payment_status==='pending'} onClick={()=>onReject(order.id)}>{order.payment_status==='paid'?'Reject & refund':'Reject order'}</button>}{canCancel&&<button className="cancel-order" type="button" disabled={busy} onClick={()=>onCancel(order)}>{['paid','demo_paid'].includes(order.payment_status)?'Cancel & refund':order.payment_status==='pending'?'Cancel pending order':'Cancel order'}</button>}{['Rejected','Cancelled'].includes(order.status)&&order.payment_status==='refund_failed'&&<button className="reject-order" type="button" disabled={busy} onClick={()=>onRetryRefund(order.id)}>Retry refund</button>}</div></td></tr>
}

function CancelOrderDialog({ order, reason, onReasonChange, onSubmit, onClose, busy }) {
  const refundDue = ['paid', 'demo_paid'].includes(order.payment_status)
  return <div className="shade cancel-dialog-shade" onMouseDown={event => { if (event.target === event.currentTarget && !busy) onClose() }}>
    <form className="dialog cancel-dialog" role="dialog" aria-modal="true" aria-labelledby="cancel-dialog-title" onSubmit={onSubmit}>
      <button className="close" type="button" aria-label="Close cancellation dialog" onClick={onClose} disabled={busy}>×</button>
      <span className="cancel-dialog-icon" aria-hidden="true">!</span>
      <h2 id="cancel-dialog-title">Cancel order {order.order_number}</h2>
      <p>This will cancel the order and notify the customer in their inbox.{refundDue ? ' A refund will be issued or recorded.' : ' The payment or cash-on-delivery request will be closed.'}</p>
      <label className="cancel-reason-label" htmlFor="cancel-reason">Reason for cancellation</label>
      <textarea id="cancel-reason" required minLength={5} maxLength={1000} rows={4} value={reason} onChange={event => onReasonChange(event.target.value)} placeholder="Explain why this order is being cancelled…" />
      <small className="cancel-reason-hint">The customer can read this message in their Customer Service inbox. {reason.length}/1000</small>
      <div className="cancel-dialog-actions"><button type="button" className="secondary" onClick={onClose} disabled={busy}>Keep order</button><button type="submit" className="cancel-order" disabled={busy || reason.trim().length < 5}>{busy ? 'Cancelling…' : refundDue ? 'Cancel order & refund' : 'Cancel order'}</button></div>
    </form>
  </div>
}

function Table({ rows, cols }) {
  return <div className="table-wrap"><table><thead><tr>{cols.map(column => <th key={column}>{column.replaceAll('_', ' ')}</th>)}</tr></thead><tbody>{rows.map((row, index) => <tr key={row.id || index}>{cols.map(column => <td key={column}>{column === 'price' || column === 'total_amount' ? peso(row[column]) : column === 'created_at' || column.includes('date') ? date(row[column]) : column === 'status' ? <span className="status">{row[column]}</span> : row[column] ?? '—'}</td>)}</tr>)}{!rows.length&&<tr><td colSpan={cols.length}>No records available.</td></tr>}</tbody></table></div>
}

function Fields({ fields, form, set }) {
  return fields.map(field => <label key={field}>{field.replaceAll('_', ' ')}<input required={!['expected_harvest_date'].includes(field)} type={field.includes('date') ? 'date' : ['price', 'quantity', 'stock_quantity', 'expected_yield'].includes(field) ? 'number' : 'text'} min={['price', 'quantity', 'stock_quantity', 'expected_yield'].includes(field) ? 0 : undefined} step={['price', 'quantity', 'stock_quantity', 'expected_yield'].includes(field) ? 'any' : undefined} value={form[field] || ''} onChange={event => set({ ...form, [field]: event.target.value })} /></label>)
}
