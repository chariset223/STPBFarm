import { useEffect, useState } from 'react'

export default function CustomerService({ threads = [], orders = [], userId, messages = [], selectedId, onSelect, onLoadMessages, onCreate, onSend, busy, error = '', serviceAvailable = true }) {
  const [showNew, setShowNew] = useState(!threads.length)
  const [draft, setDraft] = useState({ subject: '', orderId: '', message: '' })
  const active = threads.find(thread => thread.id === selectedId)
  useEffect(() => { if (!selectedId && threads.length) onSelect(threads[0].id) }, [threads, selectedId, onSelect])
  useEffect(() => { if (selectedId) onLoadMessages(selectedId) }, [selectedId, onLoadMessages])
  const submitNew = async event => {
    event.preventDefault()
    const created = await onCreate(draft)
    if (created) {
      setDraft({ subject: '', orderId: '', message: '' })
      setShowNew(false)
      onSelect(created.id)
    }
  }
  const submitReply = async event => {
    event.preventDefault()
    if (!draft.message.trim()) return
    const sent = await onSend(selectedId, draft.message)
    if (sent) setDraft(current => ({ ...current, message: '' }))
  }
  if (!serviceAvailable) return <section className="orders customer-service"><h2>Customer service setup required</h2><p>Customer messaging will be available after the farm administrator runs the employee and customer service migration in Supabase.</p></section>
  return <section className="orders customer-service">
    <div className="customer-service-heading"><div><h2>Customer service</h2><p>Send a concern about an order or your account. The system assigns your conversation to an on-duty staff member.</p></div><button type="button" className="place" onClick={() => { setShowNew(value => !value); onSelect(null) }}>{showNew ? 'View conversations' : '＋ New concern'}</button></div>
    {error && <p className="form-error" role="status">{error}</p>}
    {showNew ? <form className="customer-service-new" onSubmit={submitNew}>
      <label>Related order (optional)<select value={draft.orderId} onChange={event => setDraft({ ...draft, orderId: event.target.value })}><option value="">No specific order</option>{orders.map(order => <option value={order.id} key={order.id}>{order.order_number} · {new Date(order.created_at).toLocaleDateString()}</option>)}</select></label>
      <label>Subject<input required maxLength="120" value={draft.subject} onChange={event => setDraft({ ...draft, subject: event.target.value })} placeholder="Briefly describe your concern" /></label>
      <label>Message<textarea required rows="5" maxLength="4000" value={draft.message} onChange={event => setDraft({ ...draft, message: event.target.value })} placeholder="Tell us how we can help…" /></label>
      <small>Staff assignment is automatic. If nobody is currently on duty, your message will be queued for the next available staff member.</small>
      <button className="place" disabled={busy}>{busy ? 'Sending…' : 'Send to customer service'}</button>
    </form> : <div className="customer-service-layout">
      <aside className="customer-service-threads" aria-label="Your conversations"><h3>Your conversations</h3>{threads.map(thread => <button type="button" className={`customer-service-thread${selectedId===thread.id?' is-selected':''}`} key={thread.id} onClick={() => onSelect(thread.id)}><strong>{thread.subject}</strong><span>{thread.status.replace('_',' ')}</span><small>{thread.assigned_staff_id ? 'Assigned to farm support' : 'Queued for the next on-duty staff member'}</small></button>)}{!threads.length&&<p>No conversations yet. Start a new concern whenever you need help.</p>}</aside>
      <div className="customer-service-chat">{active ? <><header><strong>{active.subject}</strong><span>{active.status === 'queued' ? 'Waiting for an on-duty staff member' : active.assigned_staff_id ? 'Assigned to farm support' : 'Waiting for assignment'}</span></header><div className="customer-service-messages" aria-live="polite">{messages.map(message => <article className={`customer-service-message${message.sender_id===userId?' from-customer':''}`} key={message.id}><strong>{message.sender_id===userId?'You':'Farm Staff'}</strong><p>{message.body}</p><small>{new Date(message.created_at).toLocaleString()}</small></article>)}{!messages.length&&<p>Loading messages…</p>}</div><form className="customer-service-reply" onSubmit={submitReply}><label htmlFor="customer-service-reply">Reply</label><textarea id="customer-service-reply" rows="3" maxLength="4000" required value={draft.message} onChange={event=>setDraft({...draft,message:event.target.value})} placeholder="Write a message…"/><button className="place" disabled={busy||!draft.message.trim()}>{busy?'Sending…':'Send message'}</button></form></> : <p>Select a conversation, or start a new concern.</p>}</div>
    </div>}
  </section>
}
