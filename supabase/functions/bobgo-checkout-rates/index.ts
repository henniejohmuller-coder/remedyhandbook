// bobgo-checkout-rates — Bob Go rates-at-checkout proxy
// Calls POST /v2/rates-at-checkout with all delivery types (door, locker, counter).
// Multi-supplier: one API call per collection address, prices summed by service_code
// (intersection only — service codes not available from all suppliers are dropped).
// service_code is used as the unique identifier (rates share the same id).
// SECURITY: Bob Go API key never leaves the server. JWT verification enabled.

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

/** Remove API key from any string that might appear in an error message. */
function redact(text: string, apiKey: string): string {
  if (!apiKey) return text;
  return text.replace(new RegExp(apiKey.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'g'), '[REDACTED]');
}

type Rate = Record<string, unknown>;

/** Extract location display name from Bob Go checkout service_name.
 *  "Bob Box Locker – Checkers Stellenbosch (approx. 0.5 km)" → "Checkers Stellenbosch"
 *  "Pargo Click & Collect – Clicks – Eikestad Mall (approx. 0.2 km)" → "Clicks – Eikestad Mall"
 */
function parseDisplayName(serviceName: string): string {
  let name = serviceName;
  name = name.replace(/^Bob Box Locker\s*[–\-]\s*/i, '');
  name = name.replace(/^Pargo Click\s*&\s*Collect\s*[–\-]\s*/i, '');
  name = name.replace(/\s*\(approx\.\s*[\d.,]+\s*km\)\s*$/i, '');
  return name.trim();
}

/** Parse address and trading hours from Bob Go description field.
 *  Bob Box: "hint | address | Trading hours: ..."
 *  Pargo:   "address | Trading hours: ..."
 */
function parseDescription(
  description: string,
  providerSlug: string,
): { address: string; tradingHours: string; hint: string } {
  const parts = description.split('|').map((p: string) => p.trim());

  let tradingHours = '';
  for (const part of parts) {
    if (part.toLowerCase().startsWith('trading hours:')) {
      tradingHours = part.replace(/^trading hours:\s*/i, '').trim();
    }
  }

  const nonHours = parts.filter((p: string) => !p.toLowerCase().startsWith('trading hours:'));

  let address = '';
  let hint = '';

  if (providerSlug === 'bobbox') {
    if (nonHours.length >= 2) {
      hint    = nonHours[0];
      address = nonHours[1];
    } else if (nonHours.length === 1) {
      address = nonHours[0];
    }
  } else {
    if (nonHours.length >= 1) address = nonHours[0];
  }

  return { address, tradingHours, hint };
}

/** Normalise a single Bob Go rate into a flat output object. */
function normaliseRate(r: Rate, totalPrice: number, supplierBreakdown: { supplierName: string; price: number }[] | null) {
  const serviceCode  = String(r.service_code ?? '');
  const serviceName  = String(r.service_name ?? '');
  const description  = String(r.description  ?? '');
  const providerSlug = String(r.delivery_location_provider_slug ?? '');
  const rateType     = String(r.type ?? 'door');

  let locationDisplayName  = '';
  let locationAddress      = '';
  let locationTradingHours = '';
  let locationHint         = '';
  let locationNetwork      = '';

  if (rateType === 'pickup-point') {
    locationDisplayName  = parseDisplayName(serviceName);
    const parsed         = parseDescription(description, providerSlug);
    locationAddress      = parsed.address;
    locationTradingHours = parsed.tradingHours;
    locationHint         = parsed.hint;
    locationNetwork      = providerSlug === 'bobbox' ? 'Bob Box'
                         : providerSlug === 'pargo'  ? 'Pargo'
                         : providerSlug;
  }

  return {
    service_code:                      serviceCode,
    id:                                r.id,
    service_name:                      serviceName,
    type:                              rateType,
    total_price:                       totalPrice,
    base_rate:                         r.base_rate,
    currency:                          r.currency,
    description,
    provider_slug:                     r.provider_slug,
    service_level_code:                r.service_level_code,
    pickup_point_location_id:          r.pickup_point_location_id,
    delivery_location_provider_slug:   providerSlug || null,
    pickup_point_location_distance:    r.pickup_point_location_distance,
    min_delivery_date:                 r.min_delivery_date,
    max_delivery_date:                 r.max_delivery_date,
    liability_cover:                   r.liability_cover,
    surcharges:                        r.surcharges,
    service_level_priority:            r.service_level_priority,
    location_display_name:             locationDisplayName  || null,
    location_address:                  locationAddress      || null,
    location_trading_hours:            locationTradingHours || null,
    location_hint:                     locationHint         || null,
    location_network:                  locationNetwork      || null,
    _supplier_breakdown:               supplierBreakdown,
  };
}

/** Fetch rates from Bob Go for one collection address. */
async function fetchRates(
  apiKey: string,
  base: string,
  collectionAddress: Record<string, unknown>,
  deliveryAddress: Record<string, unknown>,
  items: Record<string, unknown>[],
  declaredValue: number,
): Promise<Rate[]> {
  let res: Response;
  try {
    res = await fetch(`${base}/rates-at-checkout`, {
      method:  'POST',
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json',
        'Accept':        'application/json',
      },
      body: JSON.stringify({
        collection_address: collectionAddress,
        delivery_address:   deliveryAddress,
        items,
        declared_value: Math.max(100, declaredValue),
        delivery_type:  ['door', 'locker', 'counter'],
      }),
    });
  } catch (err: unknown) {
    console.error(JSON.stringify({ event: 'CHECKOUT_RATES_FETCH_ERROR', error: String(err) }));
    return [];
  }

  if (!res.ok) {
    console.error(JSON.stringify({ event: 'CHECKOUT_RATES_HTTP_ERROR', status: res.status }));
    return [];
  }

  try {
    const data = await res.json();
    return Array.isArray(data.rates) ? data.rates as Rate[] : [];
  } catch {
    return [];
  }
}

serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });

  const apiKey = Deno.env.get('BOBGO_API_KEY') ?? '';
  const base   = Deno.env.get('BOBGO_BASE_URL') ?? 'https://api.bobgo.co.za/v2';

  if (!apiKey) {
    console.error(JSON.stringify({ event: 'CHECKOUT_RATES_ERROR', error: 'BOBGO_API_KEY not configured' }));
    return new Response(JSON.stringify({ error: 'BOBGO_API_KEY not configured', rates: [] }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { /* empty body */ }

  const deliveryAddress = body.deliveryAddress as Record<string, unknown> | undefined;
  const rawAddresses    = body.collectionAddresses as Array<Record<string, unknown>> | undefined;
  const itemCount       = (body.itemCount as number | undefined) ?? 1;
  const cartItems       = body.cartItems as Array<Record<string, unknown>> | undefined;

  if (!deliveryAddress) {
    return new Response(JSON.stringify({ error: 'deliveryAddress is required', rates: [] }), {
      status: 400, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  // Build supplier list — fall back to configured default if none provided
  const DEFAULT_COLLECTION = {
    name:           'Default',
    street_address: Deno.env.get('DEFAULT_COLLECTION_STREET') ?? '8 Handel Road',
    local_area:     Deno.env.get('DEFAULT_COLLECTION_SUBURB') ?? 'Ormonde',
    city:           Deno.env.get('DEFAULT_COLLECTION_CITY')   ?? 'Johannesburg',
    zone:           Deno.env.get('DEFAULT_COLLECTION_ZONE')   ?? 'GAU',
    code:           Deno.env.get('DEFAULT_COLLECTION_CODE')   ?? '2091',
    country:        'ZA',
  };

  const rawSuppliers: Array<{ name: string } & Record<string, unknown>> =
    rawAddresses && rawAddresses.length > 0
      ? rawAddresses as Array<{ name: string } & Record<string, unknown>>
      : [DEFAULT_COLLECTION];

  // Deduplicate by street_address — same address should only be charged once
  // regardless of how many items in the cart come from that supplier
  const seen = new Set<string>();
  const suppliers = rawSuppliers.filter((s) => {
    const key = [
      String(s.street_address ?? '').trim().toLowerCase(),
      String(s.city ?? '').trim().toLowerCase(),
      String(s.code ?? '').trim(),
    ].join('|');
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });

  // Build parcel items
  const items = cartItems && cartItems.length > 0
    ? cartItems.map((item) => ({
        description: String(item.description ?? 'Product'),
        quantity:    Number(item.quantity    ?? 1),
        length_cm:   Number(item.length_cm   ?? 30),
        width_cm:    Number(item.width_cm    ?? 25),
        height_cm:   Number(item.height_cm   ?? 20),
        weight_kg:   Number(item.weight_kg   ?? 0.5),
        price:       Number(item.price       ?? 100),
      }))
    : [{
        description: 'Products',
        quantity:    itemCount,
        length_cm:   30,
        width_cm:    25,
        height_cm:   20,
        weight_kg:   Math.max(0.5, itemCount * 0.5),
        price:       100,
      }];

  const declaredValue = cartItems && cartItems.length > 0
    ? cartItems.reduce((sum, item) => sum + Number(item.price ?? 0) * Number(item.quantity ?? 1), 0)
    : itemCount * 100;

  console.log(JSON.stringify({
    event:          'CHECKOUT_RATES_REQUEST',
    delivery_city:  deliveryAddress.city,
    item_count:     itemCount,
    supplier_count: suppliers.length,
    suppliers:      suppliers.map((s) => s.name ?? s.city),
  }));

  // ── Single supplier — fast path ──────────────────────────────────────────
  if (suppliers.length === 1) {
    const { name: _n, ...addr } = suppliers[0];
    const rawRates = await fetchRates(apiKey, base, addr, deliveryAddress, items, declaredValue);

    if (rawRates.length === 0) {
      return new Response(JSON.stringify({ error: 'No rates returned from Bob Go', rates: [] }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }

    const rates = rawRates.map((r) =>
      normaliseRate(r, Number(r.total_price ?? r.base_rate ?? 0), null)
    );

    const doorRates   = rates.filter((r) => r.type === 'door');
    const pickupRates = rates.filter((r) => r.type === 'pickup-point');

    console.log(JSON.stringify({
      event: 'CHECKOUT_RATES_OK', supplier_count: 1,
      total: rates.length, door_count: doorRates.length, pickup_count: pickupRates.length,
    }));

    return new Response(
      JSON.stringify({ rates, count: rates.length, door_count: doorRates.length, pickup_count: pickupRates.length }),
      { status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' } },
    );
  }

  // ── Multi-supplier — parallel calls, intersect + sum by service_code ─────
  const perSupplier = await Promise.all(
    suppliers.map(async ({ name, ...addr }) => {
      const rates = await fetchRates(apiKey, base, addr, deliveryAddress, items, declaredValue);
      return { supplierName: String(name ?? addr.city ?? 'Supplier'), rates };
    })
  );

  // Check all suppliers returned at least some rates
  const allHaveRates = perSupplier.every((s) => s.rates.length > 0);
  if (!allHaveRates) {
    // Fall back to first supplier that has rates
    const fallback = perSupplier.find((s) => s.rates.length > 0);
    if (!fallback) {
      return new Response(JSON.stringify({ error: 'No rates returned from Bob Go', rates: [] }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
      });
    }
    const rates = fallback.rates.map((r) =>
      normaliseRate(r, Number(r.total_price ?? r.base_rate ?? 0), null)
    );
    return new Response(
      JSON.stringify({ rates, count: rates.length, _fallback: true }),
      { status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' } },
    );
  }

  // Build aggregation map from first supplier
  type Agg = {
    firstRate:   Rate;         // kept for display fields (location name, address, hours etc.)
    totalPrice:  number;
    breakdown:   { supplierName: string; price: number }[];
  };
  const agg = new Map<string, Agg>();

  for (const r of perSupplier[0].rates) {
    const code  = String(r.service_code ?? '');
    const price = Number(r.total_price ?? r.base_rate ?? 0);
    if (!code) continue;
    agg.set(code, {
      firstRate:  r,
      totalPrice: price,
      breakdown:  [{ supplierName: perSupplier[0].supplierName, price }],
    });
  }

  // Intersect and accumulate remaining suppliers
  for (let i = 1; i < perSupplier.length; i++) {
    const { supplierName, rates } = perSupplier[i];
    const supplierMap = new Map<string, { rate: Rate; price: number }>();
    for (const r of rates) {
      const code = String(r.service_code ?? '');
      if (code) supplierMap.set(code, { rate: r, price: Number(r.total_price ?? r.base_rate ?? 0) });
    }

    // Drop any code not offered by this supplier
    for (const code of [...agg.keys()]) {
      if (!supplierMap.has(code)) {
        agg.delete(code);
      } else {
        const entry = agg.get(code)!;
        const { price } = supplierMap.get(code)!;
        entry.totalPrice += price;
        entry.breakdown.push({ supplierName, price });
      }
    }
  }

  const rates = [...agg.entries()].map(([, v]) =>
    normaliseRate(v.firstRate, v.totalPrice, v.breakdown)
  );

  const doorRates   = rates.filter((r) => r.type === 'door');
  const pickupRates = rates.filter((r) => r.type === 'pickup-point');

  console.log(JSON.stringify({
    event: 'CHECKOUT_RATES_OK', supplier_count: suppliers.length,
    total: rates.length, door_count: doorRates.length, pickup_count: pickupRates.length,
  }));

  return new Response(
    JSON.stringify({ rates, count: rates.length, door_count: doorRates.length, pickup_count: pickupRates.length }),
    { status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' } },
  );
});
