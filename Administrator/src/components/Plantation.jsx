import { useEffect, useMemo, useState } from 'react'

const stageFractions = [
  { name: 'Germination', end: 14 / 90 },
  { name: 'Seedling', end: 28 / 90 },
  { name: 'Vegetative growth', end: 55 / 90 },
  { name: 'Flowering', end: 69 / 90 },
  { name: 'Fruit / grain development', end: 83 / 90 },
  { name: 'Ripening', end: 1, detail: 'The crop matures before harvest.' },
]
const DAY = 86400000
const fmtDate = value => new Intl.DateTimeFormat('en-PH', { year: 'numeric', month: 'short', day: 'numeric' }).format(value)
function addCalendarMonths(value, amount) {
  const date = new Date(value)
  const day = date.getDate()
  date.setDate(1)
  date.setMonth(date.getMonth() + amount)
  const lastDay = new Date(date.getFullYear(), date.getMonth() + 1, 0).getDate()
  date.setDate(Math.min(day, lastDay))
  return date
}
function getStage(cycle, now) {
  let cycleStart = new Date(cycle.cycle_started_at)
  let harvestDate = addCalendarMonths(cycleStart, 3)
  let cycleEnd = new Date(harvestDate.getTime() + 5 * DAY)
  while (now >= cycleEnd) {
    cycleStart = cycleEnd
    harvestDate = addCalendarMonths(cycleStart, 3)
    cycleEnd = new Date(harvestDate.getTime() + 5 * DAY)
  }
  const growthDays = (harvestDate.getTime() - cycleStart.getTime()) / DAY
  const cycleDays = (cycleEnd.getTime() - cycleStart.getTime()) / DAY
  const elapsedDays = Math.max(0, (now.getTime() - cycleStart.getTime()) / DAY)
  const growthFraction = Math.min(1, elapsedDays / growthDays)
  const stageIndex = growthFraction >= 1 ? -1 : stageFractions.findIndex(stage => growthFraction < stage.end)
  const stage = stageIndex < 0
    ? { name: 'Harvesting', start: 1, end: 1 }
    : { ...stageFractions[stageIndex], start: stageIndex ? stageFractions[stageIndex - 1].end : 0 }
  const stageEnd = stageIndex < 0 ? cycleEnd : new Date(cycleStart.getTime() + stage.end * growthDays * DAY)
  const stageLength = stage.end - stage.start
  const stageProgress = stageIndex < 0 ? (elapsedDays - growthDays) / 5 : (growthFraction - stage.start) / stageLength
  return { stage, day: Math.floor(elapsedDays) + 1, cycleDays, cycleDay: elapsedDays, cycleStart, harvestDate, stageEnd, percent: Math.max(0, Math.min(100, stageProgress * 100)) }
}

export default function Plantation({ products = [], cycles = [], available = true, expirationAvailable = true }) {
  const [now, setNow] = useState(() => new Date())
  useEffect(() => { const timer = window.setInterval(() => setNow(new Date()), 60000); return () => window.clearInterval(timer) }, [])
  const cycleByProduct = useMemo(() => new Map(cycles.map(cycle => [cycle.product_id, cycle])), [cycles])
  const rows = products.map(product => ({ product, cycle: cycleByProduct.get(product.id) }))

  return <article className="card plantation-panel">
    <div className="card-head plantation-heading"><div><strong>Crop growth &amp; harvest calendar</strong></div><span className="plantation-today">Today · {fmtDate(now)}</span></div>
    {!available && <div className="error" role="alert">Run <code>Customer/supabase/plantation-cycle-migration.sql</code> in your Supabase SQL Editor to turn on plantation tracking.</div>}
    {!expirationAvailable && <p className="migration-hint" role="status">Run <code>Customer/supabase/plantation-stock-sets-migration.sql</code> in Supabase SQL Editor to enable fixed harvest amounts, expiry sets, and safe disposal.</p>}
    <div className="table-wrap plantation-table-wrap"><table className="plantation-table"><thead><tr><th>Crop</th><th>Current stage</th><th>Cycle progress</th><th>Next harvest</th><th>Automatic harvest &amp; shelf life</th></tr></thead><tbody>
      {rows.map(({ product, cycle }) => {
        if (!cycle) return <tr key={product.id}><td><strong>{product.name}</strong><small className="table-subline">{product.category || 'Crop'}</small></td><td colSpan="4"><span className="status gold">Plantation setup needed</span></td></tr>
        const progress = getStage(cycle, now)
        const quantity = Number(cycle.harvest_quantity || 0)
        const shelfLife = Number(cycle.shelf_life_days || 0)
        const harvested = Number(cycle.harvested_cycle_number || 0) >= Number(cycle.cycle_number || 1)
        return <tr key={product.id}>
          <td><strong>{product.name}</strong><small className="table-subline">{product.category || 'Crop'} · planted {fmtDate(progress.cycleStart)}</small></td>
          <td><span className={`status ${progress.stage.name === 'Harvesting' ? 'gold' : 'green'}`}>{progress.stage.name}</span><small className="table-subline">Day {progress.day} of {Math.round(progress.cycleDays)}</small></td>
          <td><div className="plantation-progress" role="progressbar" aria-label={`${product.name} cycle progress`} aria-valuemin="0" aria-valuemax={Math.round(progress.cycleDays)} aria-valuenow={Math.min(Math.round(progress.cycleDays), Math.floor(progress.cycleDay) + 1)}><span style={{ width: `${Math.min(100, ((progress.cycleDay + 1) / progress.cycleDays) * 100)}%` }} /></div><small className="table-subline">Stage ends {fmtDate(progress.stageEnd)}</small></td>
          <td>{fmtDate(progress.harvestDate)}</td>
          <td><strong>{quantity > 0 ? `${quantity.toLocaleString()} ${product.unit}` : '—'}</strong><small className="table-subline">{shelfLife > 0 ? `Shelf life · about ${Math.round(shelfLife / 30)} months` : '—'}</small></td>
        </tr>
      })}
      {!rows.length && <tr><td colSpan="5">No active crops are set up for planting.</td></tr>}
    </tbody></table></div>
  </article>
}
