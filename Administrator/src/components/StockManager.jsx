import { useState } from 'react'

export default function StockManager({ products = [], flags = [], restocks = [], restockAvailable = true, isAdmin, isStaff, busy, onFlag, onRestock }) {
  const [product, setProduct] = useState(null)
  const [quantity, setQuantity] = useState('')
  const [error, setError] = useState('')
  const submit = async event => {
    event.preventDefault()
    setError('')
    const amount = Number(quantity)
    if (!Number.isFinite(amount) || amount <= 0) { setError('Enter a quantity greater than zero.'); return }
    const created = await onRestock(product.id, amount)
    if (created) { setProduct(null); setQuantity('') }
  }
  return <>
    <article className="card stock-manager">
      <div className="card-head"><div><strong>Product stocks</strong><small>Restock deliveries are due one day after they are requested.</small></div></div>
      {isAdmin && !restockAvailable && <p className="migration-hint">Run the admin product and restock SQL migration to enable stock deliveries and product creation.</p>}
      <div className="table-wrap"><table><thead><tr><th>Product</th><th>Available</th><th>Low-stock level</th><th>Stock status</th><th>Staff flag</th>{isAdmin && <th>Actions</th>}</tr></thead><tbody>{products.map(item => {
        const flag = flags.find(value => value.product_id === item.id)
        const pending = restocks.filter(value => value.product_id === item.id && value.status === 'in_transit')
        const pendingQty = pending.reduce((sum, value) => sum + Number(value.quantity || 0), 0)
        const nextArrival = pending.reduce((soonest, value) => !soonest || new Date(value.expected_arrival_at) < new Date(soonest) ? value.expected_arrival_at : soonest, null)
        const low = Number(item.stock_quantity) <= Number(item.low_stock_threshold || 20)
        return <tr key={item.id}><td><strong>{item.name}</strong><small className="table-subline">{item.category || 'Crop'}</small></td><td>{Number(item.stock_quantity).toLocaleString()} {item.unit}</td><td>{Number(item.low_stock_threshold || 20).toLocaleString()} {item.unit}</td><td>{pending.length ? <><span className="status blue">Stock on the way · {pendingQty.toLocaleString()} {item.unit}</span><small className="table-subline">Expected {new Date(nextArrival).toLocaleString()}</small></> : <span className={`status ${low ? 'red' : ''}`}>{low ? 'Low stock' : 'In stock'}</span>}</td><td>{flag ? <span className="status gold" title={flag.note || ''}>⚑ Flagged by {flag.farm_staff?.display_name || 'staff'}</span> : <span className="muted">Not flagged</span>}{isStaff && <button className={flag ? 'stock-flag active' : 'stock-flag'} type="button" disabled={busy} onClick={() => onFlag(item.id, !flag)}>{flag ? 'Clear flag' : '⚑ Flag low stock'}</button>}</td>{isAdmin && <td><button className="restock-button" type="button" disabled={busy || !restockAvailable} onClick={() => { setProduct(item); setQuantity(''); setError('') }}>＋ Add stock</button></td>}</tr>
        })}{!products.length && <tr><td colSpan={isAdmin ? 6 : 5}>No active products.</td></tr>}</tbody></table></div>
    </article>
    {product && <div className="shade" onMouseDown={event => { if (event.target === event.currentTarget && !busy) setProduct(null) }}><form className="dialog restock-dialog" role="dialog" aria-modal="true" aria-labelledby="restock-title" onSubmit={submit}><button className="close" type="button" aria-label="Close restock form" disabled={busy} onClick={() => setProduct(null)}>×</button><span className="restock-eyebrow">STOCK DELIVERY</span><h2 id="restock-title">Add stock · {product.name}</h2><p>Enter the amount to request. The delivery will be marked as on the way and is expected in one day.</p><label>Quantity ({product.unit})<input required min="0.01" step="0.01" type="number" autoFocus value={quantity} onChange={event => setQuantity(event.target.value)} placeholder="e.g. 50" /></label>{error && <p className="error" role="alert">{error}</p>}<div className="restock-dialog-actions"><button type="button" className="secondary" disabled={busy} onClick={() => setProduct(null)}>Back</button><button type="submit" className="primary" disabled={busy || Number(quantity) <= 0 || !restockAvailable}>{busy ? 'Scheduling…' : 'Confirm restock'}</button></div></form></div>}
  </>
}
