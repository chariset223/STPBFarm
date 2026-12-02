import { useState } from 'react'
import { formatFarmAddress } from '../lib/farmAddress.js'

const peso = value => new Intl.NumberFormat('en-PH', { style: 'currency', currency: 'PHP', minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(value) || 0)

export default function CheckoutDialog({ cart, addresses, selectedAddressId, onSelectAddress, onManageAddresses, onClose, onConfirm, busy, error, deliveryFee = 100, initialMode = 'cod', initialMethod = 'gcash' }) {
  const [mode, setMode] = useState(initialMode)
  const [method, setMethod] = useState(initialMethod)
  const subtotal = cart.reduce((sum, item) => sum + Number(item.qty) * Number(item.price), 0)
  return <div className="dialog-backdrop" onMouseDown={event => event.target === event.currentTarget && onClose()}>
    <section className="checkout-dialog" role="dialog" aria-modal="true" aria-labelledby="checkout-title">
      <header className="checkout-heading"><div><span className="dialog-eyebrow">FINAL STEP</span><h2 id="checkout-title">Confirm your order</h2><p>Choose the delivery address and payment option for this order.</p></div><button type="button" className="dialog-close" aria-label="Close checkout" onClick={onClose}>×</button></header>
      <section className="checkout-address"><div className="checkout-section-heading"><strong>Delivery address</strong><button type="button" className="manage-addresses" onClick={onManageAddresses}>Manage addresses</button></div>{addresses.length ? <div className="delivery-address-options" role="radiogroup" aria-label="Delivery address">{addresses.map(address=><label className={`delivery-address-option${selectedAddressId===address.id?' is-selected':''}`} key={address.id}><input type="radio" name="checkout-address" checked={selectedAddressId===address.id} onChange={()=>onSelectAddress(address.id)}/><span><strong>{address.label||'Delivery address'}</strong><small>{formatFarmAddress(address)}</small></span></label>)}</div>:<p className="no-saved-address">Add a saved address in Account to place an order.</p>}</section>
      <fieldset className="checkout-method"><legend>Payment</legend><label className={mode==='cod'?'is-selected':''}><input type="radio" name="checkout-mode" checked={mode==='cod'} onChange={()=>setMode('cod')}/><span><strong>Pay on delivery</strong><small>Cash on delivery (COD)</small></span></label><label className={mode==='online'?'is-selected':''}><input type="radio" name="checkout-mode" checked={mode==='online'} onChange={()=>setMode('online')}/><span><strong>Pay now</strong><small>GCash, Maya, debit, or credit card</small></span></label></fieldset>
      {mode==='online'&&<fieldset className="checkout-method checkout-provider"><legend>Choose payment method</legend>{[['gcash','GCash'],['paymaya','Maya'],['card_debit','Debit card'],['card_credit','Credit card']].map(([value,label])=><label className={method===value?'is-selected':''} key={value}><input type="radio" name="provider-method" checked={method===value} onChange={()=>setMethod(value)}/><span><strong>{label}</strong></span></label>)}</fieldset>}
      <div className="checkout-total"><div><span>Products</span><strong>{peso(subtotal)}</strong></div><div><span>Delivery fee</span><strong>{peso(deliveryFee)}</strong></div><div className="checkout-grand-total"><span>Total</span><strong>{peso(subtotal+deliveryFee)}</strong></div><small>The fixed ₱100 delivery charge applies once per order.</small></div>
      {error&&<p className="form-error" role="alert">{error}</p>}
      <div className="checkout-actions"><button type="button" className="checkout-cancel" onClick={onClose}>Back to cart</button><button type="button" className="place" disabled={busy||!cart.length||!selectedAddressId} onClick={()=>onConfirm(mode,mode==='online'?method:'cod')}>{busy?'Preparing…':mode==='online'?'Continue to payment':'Place COD order'}</button></div>
      {mode==='online'&&<small className="checkout-security-note">Demonstration only: use sample details. No charge is made. Never enter a real card number, wallet PIN, or verification code.</small>}
    </section>
  </div>
}

