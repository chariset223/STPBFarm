import { useEffect, useRef, useState } from 'react'

const money = value => new Intl.NumberFormat('en-PH', {
  style: 'currency',
  currency: 'PHP',
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
}).format(Number(value) || 0)

const seedPhotos = [
  { terms: ['corn', 'maize'], id: 'photo-1563139205-b6d0e303ad58', alt: 'Corn kernels selected as seed', credit: 'Dani', source: 'https://unsplash.com/photos/corn-seeds-in-white-bowl-tnU3UP9gclc' },
  { terms: ['rice', 'palay'], id: 'photo-1586201375761-83865001e31c', alt: 'Raw rice grains', credit: 'Pierre Bamin', source: 'https://unsplash.com/photos/raw-white-rice-grains-background--LdilhDx3sk' },
  { terms: ['mung bean', 'mongo'], id: 'photo-1577110563838-e408b455c91d', alt: 'Mung beans used as seed', credit: 'Faris Mohammed', source: 'https://unsplash.com/photos/mung-beans-_IKqe_kixso' },
]
const cropFacts = [
  {
    terms: ['jasmine rice', 'rice', 'palay'],
    raw: 'Jasmine rice is an aromatic, slender-grain rice. Aromatic rice is known for its fragrance and soft, fluffy texture after cooking.',
    seeds: 'Rice is grown from seed, but milled eating rice is not necessarily viable planting seed. This catalog does not record seed-lot viability or purity, so confirm with the farm before planting.',
    source: 'https://www.ricetoday.irri.org/what-drives-consumer-demand-for-rice-fragrance-evidence-from-south-and-southeast-asia/', sourceLabel: 'International Rice Research Institute',
  },
  {
    terms: ['sweet yellow corn', 'sweet corn', 'corn', 'maize'],
    raw: 'Sweet corn is harvested while its kernels are tender and milky. The sweetness and texture depend on the specific sweet-corn type; “Golden” is the variety label shown in this listing.',
    seeds: 'Corn plants grow from kernels. Different sweet-corn types can cross-pollinate and affect the quality of the harvest; this listing does not specify the seed type or planting conditions.',
    source: 'https://extension.umn.edu/garden-and-home/yard-and-garden/gardening-minnesota/growing-sweet-corn', sourceLabel: 'University of Minnesota Extension',
  },
  {
    terms: ['roma tomato', 'tomato'],
    raw: 'Roma tomatoes have firm, dense flesh, fewer seeds, and less juice than many tomato types, which makes them a common choice for sauces and paste.',
    seeds: 'Tomato seeds are found inside the fruit. The catalog does not identify a seed lot or provide viability, purity, or treatment details, so confirm those details with the farm before planting.',
    source: 'https://extension.usu.edu/createbetterhealth/blog/factsabouttomatoes', sourceLabel: 'Utah State University Extension',
  },
  {
    terms: ['eggplant', 'aubergine', 'talong'],
    raw: 'Eggplant is a warm-season fruit botanically, commonly prepared as a vegetable. Its skin and flesh can range in color and texture across varieties.',
    seeds: 'Eggplant is a warm-season crop. Seed packets and seed lots can vary by cultivar; planting performance depends on warm conditions and sound seed quality.',
    source: 'https://extension.umn.edu/garden-and-home/yard-and-garden/gardening-in-minnesota/growing-eggplant', sourceLabel: 'University of Minnesota Extension',
  },
  {
    terms: ['cassava', 'yuca', 'manioc'],
    raw: 'Cassava is a carbohydrate-rich tropical root crop. Bitter and sweet types exist, and cassava must be properly prepared before eating.',
    seeds: 'Cassava is commonly propagated using healthy stem cuttings rather than botanical seed. Confirm that planting cuttings are healthy and identified before use.',
    source: 'https://www.da.gov.ph/wp-content/uploads/2021/04/Investment-Guide-for-Cassava.pdf', sourceLabel: 'Philippine Department of Agriculture',
  },
  {
    terms: ['banana', 'saging'],
    raw: 'Bananas are botanically berries that develop in clusters called hands along a fruit bunch. Eating varieties are commonly harvested while green and ripen after harvest.',
    seeds: 'Commercial edible banana cultivars are usually propagated from suckers or tissue-cultured plantlets, not from the seedless fruit sold for eating.',
    source: 'https://www.fao.org/3/y5102e/y5102e04.htm', sourceLabel: 'Food and Agriculture Organization',
  },
  {
    terms: ['mango', 'mangga'],
    raw: 'Mango is a tropical stone fruit with a single large seed. Flesh color, sweetness, and fiber vary by cultivar and ripeness.',
    seeds: 'Mango seeds may produce trees that differ from the parent variety. Named cultivars are generally maintained through vegetative propagation.',
    source: 'https://edis.ifas.ufl.edu/publication/MG216', sourceLabel: 'University of Florida IFAS Extension',
  },
  {
    terms: ['calamansi', 'calamondin'],
    raw: 'Calamansi is a small citrus fruit valued for its tart juice and aromatic rind. Fruit color changes as it ripens.',
    seeds: 'Citrus can be grown from seed, but seedlings may not match the parent plant and can take longer to fruit; commercial trees are often grafted.',
    source: 'https://www.uog.edu/_resources/files/extension/publications/Calamansi.pdf', sourceLabel: 'University of Guam Cooperative Extension',
  },
  {
    terms: ['sweet potato', 'kamote'],
    raw: 'Sweet potato is a storage-root crop, distinct from regular potatoes. The flesh can be white, yellow, orange, or purple depending on variety.',
    seeds: 'Sweet potato is commonly propagated from vine cuttings or sprouts from storage roots rather than the botanical seeds inside its flowers.',
    source: 'https://gardeningsolutions.ifas.ufl.edu/plants/edibles/vegetables/sweet-potatoes/', sourceLabel: 'University of Florida IFAS Extension',
  },
  {
    terms: ['mung bean', 'mongo'],
    raw: 'Mung beans are small legumes eaten as dry beans or sprouted. As legumes, mung bean plants form pods containing multiple seeds.',
    seeds: 'Mung bean seed is the edible dry bean itself. Seed condition, variety, and storage affect germination; food-grade stock is not automatically certified planting seed.',
    source: 'https://www.cabi.org/isc/datasheet/35130', sourceLabel: 'CABI Compendium',
  },
  {
    terms: ['onion', 'sibuyas'],
    raw: 'Onions are bulb vegetables whose pungency and sweetness depend on cultivar and growing conditions. The papery outer layers protect the fleshy inner scales.',
    seeds: 'Onions may be established from seed, sets, or transplants. The suitable method depends on the cultivar and local growing conditions.',
    source: 'https://extension.umn.edu/vegetables/growing-onions', sourceLabel: 'University of Minnesota Extension',
  },
  {
    terms: ['garlic', 'bawang'],
    raw: 'A garlic bulb is made up of individual cloves wrapped in papery skin. Flavor strength can vary by type and storage.',
    seeds: 'Garlic is usually planted from cloves. Planting cloves should be healthy and suited to the local climate; grocery bulbs may be treated or poorly adapted.',
    source: 'https://extension.umn.edu/vegetables/growing-garlic', sourceLabel: 'University of Minnesota Extension',
  },
  {
    terms: ['pechay', 'bok choy', 'pak choi'],
    raw: 'Pechay, or bok choy, is a leafy brassica with crisp pale stalks and tender green leaves. It is commonly eaten cooked or fresh when young.',
    seeds: 'Pechay grows from small seeds. Variety and temperature affect whether plants form tender leaves or bolt and flower early.',
    source: 'https://extension.umn.edu/vegetables/growing-asian-vegetables', sourceLabel: 'University of Minnesota Extension',
  },
  {
    terms: ['string bean', 'long bean', 'sitao'],
    raw: 'Long beans are legumes harvested as long, tender pods. The pods are typically cooked, and mature pods contain beans.',
    seeds: 'Long bean seeds are the beans inside mature pods. The catalog does not certify a specific seed lot or its germination rate.',
    source: 'https://edis.ifas.ufl.edu/publication/MV120', sourceLabel: 'University of Florida IFAS Extension',
  },
]
const cropFactsFor = product => {
  const name = String(product.name || '').toLowerCase()
  const knownFacts = cropFacts.find(fact => fact.terms.some(term => name.includes(term)))
  return {
    raw: product.crop_facts || knownFacts?.raw || product.description || 'Specific crop facts have not been added to this catalog entry yet.',
    seeds: product.seed_facts || knownFacts?.seeds || 'This catalog does not list seed-specific cultivar, viability, purity, or treatment information for this crop.',
    source: knownFacts?.source || null,
    sourceLabel: knownFacts?.sourceLabel || null,
  }
}
const seedPhotoFor = product => {
  if (product.seed_photo_url) return { url: product.seed_photo_url, alt: `${product.name} seed` }
  const name = String(product.name || '').toLowerCase()
  const photo = seedPhotos.find(item => item.terms.some(term => name.includes(term))) || {
    id: 'photo-1737735633629-f9ed8408a176',
    alt: 'Assorted crop seeds in a box',
    credit: 'wei',
    source: 'https://unsplash.com/photos/a-bunch-of-different-types-of-seeds-in-a-box-EcmTb7yFgUg',
  }
  return { ...photo, url: `https://images.unsplash.com/${photo.id}?auto=format&fit=crop&w=900&q=82` }
}
export default function AddToCartDialog({ product, photo, cartQuantity = 0, isAuthenticated, onClose, onConfirm, onRequireAccount }) {
  const unit = String(product.unit || 'unit')
  const unitScale = unit.toLowerCase() === 'kg' ? 100 : 1
  const unitStep = 1
  const pricePerUnit = Number(product.price) || 0
  const stock = Number(product.stock) || 0
  const maxQuantity = Math.max(0, Math.min(stock - cartQuantity, stock))
  const [productForm, setProductForm] = useState('raw')
  const [mode, setMode] = useState('quantity')
  const [step, setStep] = useState('preview')
  const [value, setValue] = useState(maxQuantity > 0 ? String(Math.min(unitStep, maxQuantity)) : '')
  const inputRef = useRef(null)
  const continueRef = useRef(null)
  const activePhoto = productForm === 'seeds' ? seedPhotoFor(product) : photo

  useEffect(() => {
    continueRef.current?.focus()
  }, [])

  const numericValue = Number(value)
  const quantity = mode === 'quantity'
    ? Math.round(numericValue * unitScale) / unitScale
    : pricePerUnit > 0
      ? Math.floor((numericValue / pricePerUnit + Number.EPSILON) * unitScale) / unitScale
      : 0
  const total = Math.round(quantity * pricePerUnit * 100) / 100
  const maxSpend = Math.round(maxQuantity * pricePerUnit * 100) / 100
  const valid = Number.isFinite(numericValue)
    && numericValue > 0
    && quantity >= unitStep
    && quantity <= maxQuantity
    && pricePerUnit > 0
  const quantityLabel = unit.toLowerCase() === 'kg' ? 'Weight' : 'Quantity'
  const inputLabel = productForm === 'seeds' ? `Seed amount (${unit})` : `${quantityLabel} (${unit})`
  const productFacts = cropFactsFor(product)
  const minSpend = Math.ceil(pricePerUnit * unitStep * 100) / 100
  const error = !pricePerUnit
    ? 'This product needs a valid price before it can be ordered.'
    : !maxQuantity
      ? 'You already have all available stock in your cart.'
      : !numericValue || numericValue <= 0
        ? 'Enter an amount greater than zero.'
        : quantity < unitStep
          ? `Enter at least ${money(minSpend)} to select ${unitStep} ${unit}.`
          : quantity > maxQuantity
            ? `This is more than available. You can add up to ${maxQuantity.toLocaleString()} ${unit}.`
            : ''

  const switchMode = nextMode => {
    if (nextMode === mode) return
    setValue(nextMode === 'price'
      ? (quantity * pricePerUnit).toFixed(2)
      : quantity.toFixed(unit.toLowerCase() === 'kg' ? 2 : 0))
    setMode(nextMode)
  }

  const switchForm = nextForm => {
    if (nextForm === productForm) return
    if (nextForm === 'seeds' && mode === 'price') switchMode('quantity')
    setProductForm(nextForm)
  }

  const handleKeyDown = event => {
    if (event.key === 'Escape') {
      onClose()
      return
    }
    if (event.key !== 'Tab') return
    const focusable = event.currentTarget.querySelectorAll('button:not(:disabled), input:not(:disabled)')
    const first = focusable[0]
    const last = focusable[focusable.length - 1]
    if (event.shiftKey && document.activeElement === first) {
      event.preventDefault()
      last?.focus()
    } else if (!event.shiftKey && document.activeElement === last) {
      event.preventDefault()
      first?.focus()
    }
  }

  return (
    <div className="dialog-backdrop" onMouseDown={event => event.target === event.currentTarget && onClose()}>
      <section
        className="add-cart-dialog"
        role="dialog"
        aria-modal="true"
        aria-labelledby="add-cart-title"
        onKeyDown={handleKeyDown}
      >
        <div className="dialog-heading">
          <div>
            <span className="dialog-eyebrow">STEP {step === 'preview' ? '1' : '2'} OF 2 · {step === 'preview' ? 'PRODUCT PREVIEW' : 'ORDER OPTIONS'}</span>
            <h2 id="add-cart-title">{step === 'preview' ? 'Review this crop' : 'Choose your crop form'}</h2>
          </div>
          <button className="dialog-close" type="button" onClick={onClose} aria-label="Close product details">×</button>
        </div>

        <div className={`dialog-product${step === 'preview' ? ' is-preview' : ' is-configure'}`}>
          {activePhoto && <div className="dialog-product-photo"><img key={productForm} src={activePhoto.url} alt={activePhoto.alt} /></div>}
          <div className="dialog-product-copy">
            <p className="dialog-category">{product.category || 'Farm produce'}{product.variety ? ` · ${product.variety}` : ''}</p>
            <h3>{product.name}</h3>
            <p className="dialog-unit-price">{money(pricePerUnit)} <span>/ {unit}</span></p>
            <p className="dialog-stock">Available: {stock.toLocaleString()} {unit}</p>
            {cartQuantity > 0 && <p className="dialog-stock">Already in cart: {cartQuantity.toLocaleString()} {unit}</p>}
          </div>
        </div>

        {step === 'preview' ? (
          <>
          <p className="form-preview-intro">About this product</p>
          <div className="form-preview-options">
            <article className="form-preview-card"><strong>Raw crop facts</strong><p>{productFacts.raw}</p>{productFacts.source && <a href={productFacts.source} target="_blank" rel="noreferrer">Source: {productFacts.sourceLabel}</a>}</article>
            <article className="form-preview-card"><strong>Seed facts</strong><p>{productFacts.seeds}</p>{productFacts.source && <a href={productFacts.source} target="_blank" rel="noreferrer">Source: {productFacts.sourceLabel}</a>}</article>
          </div>
          <div className="preview-actions">
            <button ref={continueRef} className="confirm-add" type="button" onClick={() => {
              if (!isAuthenticated) {
                onRequireAccount?.()
                return
              }
              setStep('configure')
              requestAnimationFrame(() => inputRef.current?.focus())
            }}>
              {isAuthenticated ? 'Continue to choose form' : 'Sign in to choose options'}
            </button>
          </div>
          </>
        ) : <>
        <button className="dialog-back" type="button" onClick={() => { setStep('preview'); requestAnimationFrame(() => continueRef.current?.focus()) }}>← Back to product preview</button>

        <fieldset className="amount-mode form-mode">
          <legend>Choose product form</legend>
          <label className={productForm === 'raw' ? 'selected' : ''}>
            <input type="radio" name="product-form" checked={productForm === 'raw'} onChange={() => switchForm('raw')} />
            Raw crop
          </label>
          <label className={productForm === 'seeds' ? 'selected' : ''}>
            <input type="radio" name="product-form" checked={productForm === 'seeds'} onChange={() => switchForm('seeds')} />
            Seeds
          </label>
        </fieldset>

        <section className="selected-form-details" aria-live="polite" aria-label={`${productForm === 'seeds' ? 'Seed' : 'Raw crop'} facts`}>
          <strong>{productForm === 'seeds' ? 'Seed facts' : 'Raw crop facts'}</strong>
          <p>{productForm === 'seeds' ? productFacts.seeds : productFacts.raw}</p>
          {productFacts.source && <a href={productFacts.source} target="_blank" rel="noreferrer">Source: {productFacts.sourceLabel}</a>}
        </section>

        {productForm === 'raw' && <fieldset className="amount-mode">
          <legend>Choose how to order raw crop</legend>
          <label className={mode === 'quantity' ? 'selected' : ''}>
            <input type="radio" name="purchase-mode" checked={mode === 'quantity'} onChange={() => switchMode('quantity')} />
            By {quantityLabel.toLowerCase()}
          </label>
          <label className={mode === 'price' ? 'selected' : ''}>
            <input type="radio" name="purchase-mode" checked={mode === 'price'} onChange={() => switchMode('price')} />
            By price
          </label>
        </fieldset>}

        <label className="amount-input-label" htmlFor="purchase-amount">
          {productForm === 'seeds' ? inputLabel : mode === 'quantity' ? inputLabel : 'Amount to spend (PHP)'}
        </label>
        <div className="amount-input-wrap">
          {productForm === 'raw' && mode === 'price' && <span aria-hidden="true">₱</span>}
          <input
            ref={inputRef}
            id="purchase-amount"
            type="number"
            inputMode="decimal"
            min={productForm === 'raw' && mode === 'price' ? minSpend : unitStep}
            max={productForm === 'raw' && mode === 'price' ? maxSpend : maxQuantity}
            step={productForm === 'raw' && mode === 'price' ? '0.01' : unitStep}
            value={value}
            onChange={event => setValue(event.target.value)}
            aria-describedby="amount-estimate amount-error"
          />
          {productForm === 'raw' && mode === 'price' ? null : <span>{unit}</span>}
        </div>

        <div className="amount-estimate" id="amount-estimate" aria-live="polite">
          <div><span>{productForm === 'seeds' ? 'Seed amount' : quantityLabel}</span><strong>{quantity > 0 ? `${quantity.toLocaleString('en-PH', { maximumFractionDigits: 2 })} ${unit}` : `— ${unit}`}</strong></div>
          <div><span>Products</span><strong>{money(total)}</strong></div>
          <div><span>Delivery fee (once/order)</span><strong>{money(100)}</strong></div>
          <div className="amount-estimate-grand"><span>Estimate with delivery</span><strong>{money(total + 100)}</strong></div>
        </div>
        <p className="conversion-note">Delivery is ₱100 once per order. The cart total combines all selected crops with one delivery fee.</p>
        {productForm === 'seeds'
          ? <p className="conversion-note">Seed amount uses the catalog price and shares the recorded stock for this crop.</p>
          : mode === 'price' && <p className="conversion-note">Quantity is calculated in {unitScale === 100 ? '0.01 kg' : 'whole'} increments; the final total may be slightly below your selected amount.</p>}
        <p className={`amount-error${error ? '' : ' is-empty'}`} id="amount-error" role="status">{error || ' '}</p>
        <button className="confirm-add" type="button" disabled={!valid} onClick={() => onConfirm(quantity, productForm)}>
          Add {productForm === 'seeds' ? 'seeds' : 'raw crop'} to cart
        </button>
        </>}
      </section>
    </div>
  )
}
