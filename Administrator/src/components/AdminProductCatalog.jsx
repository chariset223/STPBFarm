import { useEffect, useState } from 'react'
import { createPortal } from 'react-dom'

const peso = value => new Intl.NumberFormat('en-PH', { style: 'currency', currency: 'PHP', maximumFractionDigits: 2 }).format(Number(value) || 0)
const imageCatalog = [
  { terms: ['rice','palay'], crop: 'photo-1586201375761-83865001e31c', seed: 'photo-1586201375761-83865001e31c' },
  { terms: ['corn','maize'], crop: 'photo-1765337094688-fa52e023e50e', seed: 'photo-1563139205-b6d0e303ad58' },
  { terms: ['tomato'], crop: 'photo-1758487405872-8e179dfe703e', seed: 'photo-1563207153-f403bf289096' },
  { terms: ['eggplant','aubergine','talong'], crop: 'photo-1578283360724-288afbe9cffb', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['pechay','bok choy','pak choi'], crop: 'photo-1771659753573-e8498a262168', seed: 'photo-1592982537447-6f2a6a0c8ab7' },
  { terms: ['mung bean','mongo'], crop: 'photo-1577110563838-e408b455c91d', seed: 'photo-1577110563838-e408b455c91d' },
  { terms: ['string bean','long bean','sitao'], crop: 'photo-1722810767143-40a6a7a74b13', seed: 'photo-1577110563838-e408b455c91d' },
  { terms: ['sweet potato','kamote'], crop: 'photo-1744659749700-c4213f840355', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['cassava','yuca','manioc'], crop: 'photo-1757283961570-682154747d9c', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['onion','sibuyas'], crop: 'photo-1561461623-87ca0ffc99d6', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['garlic','bawang'], crop: 'photo-1754891785053-854ef42468cc', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['banana','saging'], crop: 'photo-1675586677399-2dbd468cad2f', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['mango','mangga'], crop: 'photo-1524807621076-c7ba046f3f3a', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['pineapple','pinya'], crop: 'photo-1438263491037-e00ab12264e2', seed: 'photo-1500382017468-9049fed747ef' },
  { terms: ['calamansi','calamondin'], crop: 'photo-1621751607138-0c93312dcb63', seed: 'photo-1500382017468-9049fed747ef' },
]
const imageUrl = id => `https://images.unsplash.com/${id}?auto=format&fit=crop&w=700&q=80`
function fallbackImage(product, kind) {
  const name = String(product.name || '').toLowerCase()
  const match = imageCatalog.find(item => item.terms.some(term => name.includes(term)))
  const id = match?.[kind] || (kind === 'seed' ? 'photo-1500382017468-9049fed747ef' : null)
  return id ? imageUrl(id) : null
}

function CatalogPhoto({ product, kind, className = '' }) {
  const stored = kind === 'crop' ? product.crop_photo_url : product.seed_photo_url
  const fallback = fallbackImage(product, kind)
  const sources = [...new Set([stored, fallback].filter(Boolean))]
  const [sourceIndex, setSourceIndex] = useState(0)
  useEffect(() => setSourceIndex(0), [product.id, stored, fallback])
  if (!sources[sourceIndex]) return <div className={`catalog-photo-placeholder ${className}`}>{kind === 'crop' ? 'Crop photo needed' : 'Seed photo needed'}</div>
  return <img className={className} src={sources[sourceIndex]} alt={`${product.name} ${kind}`} onError={() => setSourceIndex(index => index + 1)} />
}

const emptyForm = { name: '', price: '', unit: 'kg', cropFacts: '', seedFacts: '', cropPhoto: null, seedPhoto: null }
const photoAccept = 'image/jpeg,image/png,image/webp,image/avif'

export default function AdminProductCatalog({ products = [], isAdmin, busy, onCreate, onUpdate }) {
  const [showForm, setShowForm] = useState(false)
  const [form, setForm] = useState(emptyForm)
  const [editing, setEditing] = useState(null)
  const [error, setError] = useState('')
  const set = (key, value) => setForm(current => ({ ...current, [key]: value }))
  const submit = async event => {
    event.preventDefault()
    setError('')
    try {
      const created = await onCreate(form)
      if (created) { setForm(emptyForm); setShowForm(false) }
    } catch (createError) { setError(createError.message || 'Could not add this product.') }
  }
  return <>
    <article className="card catalog-manager">
      <div className="card-head"><div><strong>Crop catalog</strong><small>{products.length} active products</small></div>{isAdmin && <button type="button" className="primary" onClick={() => { setShowForm(value => !value); setError('') }}>{showForm ? 'Close form' : '＋ Add product'}</button>}</div>
      {showForm && <form className="product-create-form" onSubmit={submit}>
        <h2>Add a crop product</h2>
        <ProductFields form={form} set={set} />
        {error && <p className="error" role="alert">{error}</p>}
        <div className="product-form-actions"><small>New products start with zero stock. Add stock from the Stocks tab.</small><button type="submit" className="primary" disabled={busy}>{busy ? 'Saving…' : 'Save product'}</button></div>
      </form>}
      <div className="catalog-product-grid">{products.map(product => <article className="catalog-product-card" key={product.id}>
        <div className="catalog-product-photos"><CatalogPhoto product={product} kind="crop"/><CatalogPhoto product={product} kind="seed"/></div>
        <div className="catalog-product-body"><div><strong>{product.name}</strong><span>{peso(product.price)} / {product.unit}</span></div><p>{product.crop_facts || 'Crop facts have not been added.'}</p><small>Seed facts: {product.seed_facts || 'Not provided.'}</small>{isAdmin && <button className="product-edit-button" type="button" onClick={() => { setEditing(product); setError('') }}>Edit product</button>}</div>
      </article>)}</div>
      {!products.length && <p className="product-empty">No active products yet.</p>}
    </article>
    {editing && <ProductEditDialog product={editing} busy={busy} onClose={() => { if (!busy) setEditing(null) }} onSave={onUpdate} />}
  </>
}

function ProductFields({ form, set, editing = false }) {
  return <>
    <div className="product-form-grid"><label>Product name<input required maxLength="120" value={form.name} onChange={event => set('name', event.target.value)} placeholder="e.g. Sweet corn" /></label><label>Price per unit<input required type="number" min="0" step="0.01" value={form.price} onChange={event => set('price', event.target.value)} placeholder="0.00" /></label><label>Unit<select value={form.unit} onChange={event => set('unit', event.target.value)}><option value="kg">kg</option><option value="piece">piece</option><option value="pack">pack</option></select></label></div>
    <div className="product-form-grid"><label>Crop facts<textarea required maxLength="4000" rows="3" value={form.cropFacts} onChange={event => set('cropFacts', event.target.value)} placeholder="Useful facts about the crop…" /></label><label>Seed facts<textarea required maxLength="4000" rows="3" value={form.seedFacts} onChange={event => set('seedFacts', event.target.value)} placeholder="Useful facts about the seeds…" /></label></div>
    <div className="product-form-grid"><label>Crop photo<input required={!editing} type="file" accept={photoAccept} onChange={event => set('cropPhoto', event.target.files?.[0] || null)} />{editing && <small>Choose a new image to replace the current one.</small>}</label><label>Seed photo<input required={!editing} type="file" accept={photoAccept} onChange={event => set('seedPhoto', event.target.files?.[0] || null)} />{editing && <small>Choose a new image to replace the current one.</small>}</label></div>
  </>
}

function ProductEditDialog({ product, busy, onClose, onSave }) {
  const [form, setForm] = useState({ name: product.name || '', price: String(product.price ?? ''), unit: product.unit || 'kg', cropFacts: product.crop_facts || '', seedFacts: product.seed_facts || '', cropPhoto: null, seedPhoto: null })
  const [error, setError] = useState('')
  const set = (key, value) => setForm(current => ({ ...current, [key]: value }))
  const submit = async event => {
    event.preventDefault()
    setError('')
    try { if (await onSave(product, form)) onClose() }
    catch (saveError) { setError(saveError.message || 'Could not update the product.') }
  }
  return createPortal(<div className="shade product-edit-shade" onMouseDown={event => { if (event.target === event.currentTarget && !busy) onClose() }}><form className="dialog product-edit-dialog" role="dialog" aria-modal="true" aria-labelledby="product-edit-title" onSubmit={submit}>
    <button className="close" type="button" aria-label="Close product editor" disabled={busy} onClick={onClose}>×</button>
    <h2 id="product-edit-title">Edit {product.name}</h2>
    <div className="product-edit-photo-preview"><div><CatalogPhoto product={product} kind="crop"/><small>Current crop photo</small></div><div><CatalogPhoto product={product} kind="seed"/><small>Current seed photo</small></div></div>
    <ProductFields form={form} set={set} editing />
    {error && <p className="error" role="alert">{error}</p>}
    <div className="product-form-actions"><small>Leave photo fields empty to keep the current photos.</small><button className="primary" type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save changes'}</button></div>
  </form></div>, document.body)
}
