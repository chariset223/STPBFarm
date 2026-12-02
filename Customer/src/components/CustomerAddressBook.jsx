import { useState } from 'react'
import { formatFarmAddress } from '../lib/farmAddress.js'

const emptyAddress = () => ({
  label: '',
  delivery_province: '',
  delivery_city_municipality: '',
  delivery_barangay: '',
  delivery_street_subdivision: '',
  delivery_house_block_lot: '',
})

const fields = [
  ['delivery_province', 'Province', 'address-level1'],
  ['delivery_city_municipality', 'City / Municipality', 'address-level2'],
  ['delivery_barangay', 'Barangay', 'address-level3'],
  ['delivery_street_subdivision', 'Street / Subdivision', 'address-line1'],
  ['delivery_house_block_lot', 'House / Block / Lot', 'address-line2'],
]

export default function CustomerAddressBook({ addresses = [], busy, onSave, onDelete }) {
  const [form, setForm] = useState(null)
  const [editingId, setEditingId] = useState(null)
  const [removeId, setRemoveId] = useState(null)

  const startAdd = () => {
    setEditingId(null)
    setRemoveId(null)
    setForm(emptyAddress())
  }
  const startEdit = address => {
    setEditingId(address.id)
    setRemoveId(null)
    setForm({
      label: address.label || '',
      delivery_province: address.delivery_province || '',
      delivery_city_municipality: address.delivery_city_municipality || '',
      delivery_barangay: address.delivery_barangay || '',
      delivery_street_subdivision: address.delivery_street_subdivision || '',
      delivery_house_block_lot: address.delivery_house_block_lot || '',
    })
  }
  const submit = async event => {
    event.preventDefault()
    const saved = await onSave(form, editingId)
    if (saved) {
      setForm(null)
      setEditingId(null)
    }
  }

  return (
    <section className="address-book" aria-labelledby="address-book-title">
      <div className="address-book-heading">
        <div>
          <h3 id="address-book-title">Saved delivery addresses</h3>
          <p>Choose a saved address for each order. Past orders keep the address used at checkout.</p>
        </div>
      </div>
      <div className="saved-address-list">
        {addresses.map(address => (
          <article className="saved-address-card" key={address.id}>
            <div className="saved-address-copy">
              <strong>{address.label || 'Delivery address'}</strong>
              <p>{formatFarmAddress(address)}</p>
            </div>
            <div className="saved-address-actions">
              <button type="button" className="address-edit" disabled={busy} onClick={() => startEdit(address)} aria-label={`Edit ${address.label || 'delivery address'}`}>Edit</button>
              {removeId === address.id ? (
                <span className="address-remove-confirm"><span>Remove?</span><button type="button" disabled={busy} onClick={() => { onDelete(address.id); setRemoveId(null) }}>Confirm</button><button type="button" disabled={busy} onClick={() => setRemoveId(null)}>Cancel</button></span>
              ) : <button type="button" className="address-remove" disabled={busy} onClick={() => { setForm(null); setRemoveId(address.id) }} aria-label={`Remove ${address.label || 'delivery address'}`}>Remove</button>}
            </div>
          </article>
        ))}
      </div>
      {form && (
        <form className="address-form" onSubmit={submit}>
          <h4>{editingId ? 'Edit address' : 'Add an address'}</h4>
          <label htmlFor="address-label">Address name<input id="address-label" required maxLength={60} placeholder="Home, Work, Farm…" value={form.label} onChange={event => setForm({ ...form, label: event.target.value })} /></label>
          {fields.map(([key, label, autoComplete]) => <label key={key} htmlFor={key}>{label}<input id={key} required maxLength={150} autoComplete={autoComplete} value={form[key]} onChange={event => setForm({ ...form, [key]: event.target.value })} /></label>)}
          <small className="address-help">Enter the location from province down to house, block, or lot.</small>
          <div className="address-form-actions"><button className="place" disabled={busy}>{busy ? 'Saving…' : editingId ? 'Save changes' : 'Save address'}</button><button className="address-cancel" type="button" disabled={busy} onClick={() => { setForm(null); setEditingId(null) }}>Cancel</button></div>
        </form>
      )}
      {!form && <button className="add-address-button" type="button" disabled={busy} onClick={startAdd}>＋ Add address</button>}
    </section>
  )
}
