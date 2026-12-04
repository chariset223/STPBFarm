import { useEffect, useMemo, useState } from 'react'

const date = value => value ? new Intl.DateTimeFormat('en-PH', { year: 'numeric', month: 'short', day: 'numeric' }).format(new Date(value)) : '—'

export default function StockManager({ products = [], sets = [], available = true, isAdmin, isStaff, busy, onFlag, onDump }) {
  const [openProduct, setOpenProduct] = useState(null)
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => { const timer = window.setInterval(() => setNow(Date.now()), 60000); return () => window.clearInterval(timer) }, [])
  const setsByProduct = useMemo(() => {
    const map = new Map()
    for (const set of sets) {
      const rows = map.get(set.product_id) || []
      rows.push(set)
      map.set(set.product_id, rows)
    }
    return map
  }, [sets])
  const today = now

  return <article className="card stock-manager">
    <div className="card-head"><div><strong>Crop stocks by set</strong></div></div>
    {!available && <p className="migration-hint" role="status">Run <code>Customer/supabase/plantation-stock-sets-migration.sql</code> in Supabase SQL Editor to enable crop sets and expiry controls.</p>}
    <div className="table-wrap"><table><thead><tr><th>Crop</th><th>On hand</th><th>Sale status</th><th>Sets</th></tr></thead><tbody>
      {products.map(product => {
        const productSets = setsByProduct.get(product.id) || []
        const undumped = productSets.filter(set => !set.dumped_at)
        const expiredUndumped = undumped.some(set => Number(set.remaining_quantity ?? set.quantity ?? 0) > 0 && new Date(set.expires_at).getTime() <= today)
        const sellable = expiredUndumped ? 0 : undumped.filter(set => new Date(set.expires_at).getTime() > today + 14 * 86400000).reduce((sum, set) => sum + Number(set.remaining_quantity ?? set.quantity ?? 0), 0)
        const flagged = undumped.some(set => set.flagged_at)
        const isOpen = openProduct === product.id
        return <ProductRows key={product.id} product={product} productSets={productSets} today={today} sellable={sellable} expiredUndumped={expiredUndumped} flagged={flagged} isOpen={isOpen} isAdmin={isAdmin} isStaff={isStaff} busy={busy} onToggle={() => setOpenProduct(isOpen ? null : product.id)} onFlag={onFlag} onDump={onDump} />
      })}
      {!products.length && <tr><td colSpan="4">No active products.</td></tr>}
    </tbody></table></div>
  </article>
}

function ProductRows({ product, productSets, today, sellable, expiredUndumped, flagged, isOpen, isAdmin, isStaff, busy, onToggle, onFlag, onDump }) {
  const activeSets = productSets.filter(set => !set.dumped_at && Number(set.remaining_quantity ?? set.quantity ?? 0) > 0)
  const nearExpiry = activeSets.some(set => {
    const remaining = new Date(set.expires_at).getTime() - today
    return remaining > 0 && remaining <= 14 * 86400000
  })
  return <>
    <tr className="stock-crop-row">
      <td><button className="stock-crop-toggle" type="button" aria-expanded={isOpen} onClick={onToggle}><span aria-hidden="true">{isOpen ? '▾' : '▸'}</span><span><strong>{product.name}</strong><small className="table-subline">{product.category || 'Crop'}</small></span></button></td>
      <td>{Number(product.stock_quantity || 0).toLocaleString()} {product.unit}<small className="table-subline">{sellable.toLocaleString()} {product.unit} safe to sell</small></td>
      <td><span className={`status ${expiredUndumped ? 'red' : nearExpiry ? 'gold' : ''}`}>{expiredUndumped ? 'Contaminated · do not sell' : nearExpiry ? 'Some sets near expiry' : sellable <= 0 ? 'Out of stock' : 'In stock'}</span></td>
      <td>{activeSets.length} active{isAdmin && <small className="table-subline">{flagged ? '⚑ Flagged set' : 'No flagged sets'}</small>}</td>
    </tr>
    {isOpen && <tr className="stock-set-detail-row"><td colSpan="4"><div className="stock-set-list">
      {!productSets.length && <p>No stock sets recorded for this crop.</p>}
      {productSets.map(set => {
        const quantity = Number(set.remaining_quantity ?? set.quantity ?? 0)
        const expires = new Date(set.expires_at).getTime()
        const days = Math.ceil((expires - today) / 86400000)
        const expired = days <= 0
        const soon = days > 0 && days <= 14
        const label = set.set_label || `Harvest set ${set.cycle_number}`
        return <article className={`stock-set-card${expired ? ' expired' : soon ? ' expiring' : ''}${set.dumped_at ? ' dumped' : ''}`} key={set.id}>
          <div className="stock-set-main"><strong>{label}</strong><span>{quantity.toLocaleString()} {product.unit} remaining</span><small>Expires {date(set.expires_at)}{expired ? ' · expired' : soon ? ` · ${days} days left · not for sale` : ` · ${days} days left`}</small></div>
          <div className="stock-set-status">{set.dumped_at ? <span className="status">Dumped</span> : expired ? <span className="status red">Expired · quarantine</span> : soon ? <span className="status gold">Near expiry</span> : <span className="status green">Available</span>}{isAdmin && <span className={`status ${set.flagged_at ? 'gold' : ''}`}>{set.flagged_at ? '⚑ Flagged' : 'Not flagged'}</span>}</div>
          <div className="stock-set-actions">{isStaff && !isAdmin && !set.dumped_at && days <= 30 && !set.flagged_at && <button type="button" className="stock-set-flag" disabled={busy} onClick={() => onFlag(set.id)}>⚑ Flag for admin</button>}{isAdmin && !set.dumped_at && <button type="button" className="stock-set-dump" disabled={busy} onClick={() => onDump(set)}>Dump set</button>}</div>
        </article>
      })}
    </div></td></tr>}
  </>
}
