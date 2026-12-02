import { useState } from 'react'
import './DemoPaymentDialog.css'

const peso = value => new Intl.NumberFormat('en-PH', { style: 'currency', currency: 'PHP', minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(value) || 0)

export default function DemoPaymentDialog({ orderNumber, amount, method, busy, error, onResult }) {
  const [mobile, setMobile] = useState('')
  const [cardholder, setCardholder] = useState('')
  const [cardNumber, setCardNumber] = useState('')
  const [expiry, setExpiry] = useState('')
  const [securityCode, setSecurityCode] = useState('')
  const isWallet = method === 'gcash' || method === 'paymaya'
  const digits = cardNumber.replace(/\D/g, '')
  const validMobile = /^(09\d{9}|\+639\d{9})$/.test(mobile.replace(/[ -]/g, ''))
  const validExpiry = /^(0[1-9]|1[0-2])\/\d{2}$/.test(expiry)
  const validCard = cardholder.trim().length >= 2 && digits.length >= 13 && digits.length <= 19 && validExpiry && /^\d{3,4}$/.test(securityCode)
  const valid = isWallet ? validMobile : validCard
  const methodLabel = ({gcash:'GCash',paymaya:'Maya',card_debit:'Debit card',card_credit:'Credit card'})[method] || 'Payment'
  const formatCard = value => value.replace(/\D/g, '').slice(0, 19).replace(/(.{4})/g, '$1 ').trim()
  const formatExpiry = value => value.replace(/\D/g, '').slice(0, 4).replace(/^(\d{2})(\d)/, '$1/$2')
  return <div className="demo-payment-backdrop">
    <section className="demo-payment-dialog" role="dialog" aria-modal="true" aria-labelledby="demo-payment-title">
      <span className="demo-payment-badge">DEMONSTRATION</span>
      <h2 id="demo-payment-title">Payment</h2>
      <p className="demo-payment-note">Use sample details only. This demonstration does not charge or transfer money. Never enter a real card number, wallet PIN, or verification code.</p>
      <div className="demo-payment-summary"><span>Order</span><strong>{orderNumber}</strong><span>Amount</span><strong>{peso(amount)}</strong></div>
      <form className="demo-payment-form" onSubmit={event=>{event.preventDefault();if(valid)onResult('succeeded',method)}}>
        <strong className="demo-payment-method">{methodLabel}</strong>
        {isWallet?<label>Mobile number<input type="tel" autoComplete="off" inputMode="tel" placeholder="0917 123 4567" value={mobile} aria-invalid={Boolean(mobile)&&!validMobile} onChange={event=>setMobile(event.target.value)}/><small>Enter a Philippine number in 09XXXXXXXXX or +639XXXXXXXXX format.</small>{Boolean(mobile)&&!validMobile&&<small className="demo-field-error">Check the mobile number format.</small>}</label>:<><label>Name on card<input type="text" autoComplete="off" placeholder="Juan Dela Cruz" value={cardholder} aria-invalid={Boolean(cardholder)&&cardholder.trim().length<2} onChange={event=>setCardholder(event.target.value)}/></label><label>Card number<input type="text" autoComplete="off" inputMode="numeric" placeholder="1234 5678 9012 3456" value={cardNumber} aria-invalid={Boolean(cardNumber)&&!(digits.length>=13&&digits.length<=19)} onChange={event=>setCardNumber(formatCard(event.target.value))}/><small>Enter 13–19 digits. The number is checked for format only.</small>{Boolean(cardNumber)&&!(digits.length>=13&&digits.length<=19)&&<small className="demo-field-error">Enter between 13 and 19 digits.</small>}</label><div className="demo-payment-card-row"><label>Expiry date<input type="text" autoComplete="off" inputMode="numeric" placeholder="MM/YY" maxLength={5} value={expiry} aria-invalid={Boolean(expiry)&&!validExpiry} onChange={event=>setExpiry(formatExpiry(event.target.value))}/><small>Use MM/YY.</small>{Boolean(expiry)&&!validExpiry&&<small className="demo-field-error">Enter a valid month and year.</small>}</label><label>Security code<input type="password" autoComplete="off" inputMode="numeric" placeholder="123" maxLength={4} value={securityCode} aria-invalid={Boolean(securityCode)&&!/^\d{3,4}$/.test(securityCode)} onChange={event=>setSecurityCode(event.target.value.replace(/\D/g,'').slice(0,4))}/><small>3 or 4 digits.</small>{Boolean(securityCode)&&!/^\d{3,4}$/.test(securityCode)&&<small className="demo-field-error">Use 3–4 digits.</small>}</label></div></>}
        <div className="demo-payment-actions">
          <button type="button" className="checkout-cancel" disabled={busy} onClick={()=>onResult('cancelled',method)}>Cancel payment and keep in cart</button>
          <button type="button" className="demo-payment-fail" disabled={busy||!valid} onClick={()=>onResult('failed',method)}>Decline payment</button>
          <button type="submit" className="place" disabled={busy||!valid}>{busy?'Saving…':'Confirm payment'}</button>
        </div>
      </form>
      {error&&<p className="form-error" role="alert">{error}</p>}
    </section>
  </div>
}
