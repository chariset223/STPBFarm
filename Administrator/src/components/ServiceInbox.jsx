import { useEffect, useState } from 'react'

export default function ServiceInbox({ threads = [], selectedId, messages = [], messagesLoading = false, messageError = '', onSelect, onSend, onStatus, busy, serviceAvailable = true }) {
  const [reply, setReply] = useState('')
  const thread = threads.find(item => item.id === selectedId)
  useEffect(() => setReply(''), [selectedId])
  const submit = async event => {
    event.preventDefault()
    if (!reply.trim()) return
    const sent = await onSend(selectedId, reply)
    if (sent) setReply('')
  }
  if (!serviceAvailable) return <article className="card"><h2>Customer service inbox needs setup</h2><p>Run the employee and customer service migration in Supabase to enable assigned conversations.</p></article>
  return <div className="service-inbox">
    <aside className="service-thread-list" aria-label="Customer conversations">
      <h2>Assigned conversations</h2>
      {threads.map(item => <button type="button" key={item.id} className={`service-thread-choice${selectedId === item.id ? ' is-selected' : ''}`} onClick={() => onSelect(item.id)}>
        <strong>{item.subject}</strong><span>{item.farm_customers?.display_name || item.farm_customers?.email || 'Customer'}</span><small>{item.status === 'queued' ? 'Waiting for an on-duty staff member' : item.status.replace('_', ' ')}</small>
      </button>)}
      {!threads.length && <p className="service-empty">No conversations are assigned to you yet.</p>}
    </aside>
    <section className="service-conversation" aria-label="Conversation details">
      {thread ? <>
        <header className="service-conversation-heading"><div><h2>{thread.subject}</h2><p>{thread.farm_customers?.display_name || thread.farm_customers?.email || 'Customer'}{thread.farm_orders?.order_number ? ` · ${thread.farm_orders.order_number}` : ''}</p></div><select aria-label="Conversation status" value={thread.status} disabled={busy} onChange={event => onStatus(thread.id, event.target.value)}><option value="open">Open</option><option value="in_progress">In progress</option><option value="resolved">Resolved</option></select></header>
        <div className="service-message-list" aria-live="polite">{messageError ? <p className="service-load-error" role="alert">Could not load this conversation: {messageError}</p> : messagesLoading ? <p className="service-empty">Loading conversation…</p> : messages.length ? messages.map(message => <article className={`service-message${message.sender_id===thread.customer_id?' from-customer':''}`} key={message.id}><strong>{message.sender_id===thread.customer_id?'Customer':'Farm Staff'}</strong><p>{message.body}</p><small>{new Date(message.created_at).toLocaleString()}</small></article>) : <p className="service-empty">No messages in this conversation yet.</p>}</div>
        <form className="service-reply" onSubmit={submit}><label htmlFor="service-reply">Reply to customer</label><textarea id="service-reply" required maxLength="4000" rows="3" value={reply} onChange={event => setReply(event.target.value)} placeholder="Write a helpful reply…"/><button className="primary" disabled={busy||!reply.trim()}>{busy?'Sending…':'Send reply'}</button></form>
      </> : <div className="service-empty service-empty-main">Select a conversation to read and reply.</div>}
    </section>
  </div>
}
