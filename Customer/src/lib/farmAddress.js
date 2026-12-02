export function formatFarmAddress(address) {
  return [
    address?.delivery_house_block_lot,
    address?.delivery_street_subdivision,
    address?.delivery_barangay,
    address?.delivery_city_municipality,
    address?.delivery_province,
  ].map(part => String(part || '').trim()).filter(Boolean).join(', ')
}
