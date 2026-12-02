import { formatFarmAddress } from '../lib/farmAddress.js'

export default function DeliveryAddressPicker({ addresses = [], selectedId, onSelect, onManage }) {
  return (
    <section className="delivery-picker" aria-labelledby="delivery-picker-title">
      <div className="delivery-picker-heading">
        <div><h3 id="delivery-picker-title">Delivery address</h3><p>Select where this order should be sent.</p></div>
        <button type="button" className="manage-addresses" onClick={onManage}>Manage addresses</button>
      </div>
      {addresses.length ? <div className="delivery-address-options" role="radiogroup" aria-labelledby="delivery-picker-title">
        {addresses.map(address => <label className={`delivery-address-option${selectedId === address.id ? ' is-selected' : ''}`} key={address.id}>
          <input type="radio" name="delivery-address" value={address.id} checked={selectedId === address.id} onChange={() => onSelect(address.id)} />
          <span><strong>{address.label || 'Delivery address'}</strong><small>{formatFarmAddress(address)}</small></span>
        </label>)}
      </div> : <p className="no-saved-address">No saved addresses yet. Add one in your Account before placing this order.</p>}
    </section>
  )
}
