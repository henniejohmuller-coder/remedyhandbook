// bobgo-checkout-rates — Bob Go rates-at-checkout proxy
// Calls POST /v2/rates-at-checkout with all delivery types (door, locker, counter).
// Returns door and pickup-point rates with parsed display fields.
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
    // First part is a location hint (e.g. "Next to Starbucks"), second is the address
    if (nonHours.length >= 2) {
      hint    = nonHours[0];
      address = nonHours[1];
    } else if (nonHours.length === 1) {
      address = nonHours[0];
    }
  } else {
    // Pargo: first non-hours part is the address
    if (nonHours.length >= 1) address = nonHours[0];
  }

  return { address, tradingHours, hint };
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

  const deliveryAddress    = body.deliveryAddress    as Record<string, unknown> | undefined;
  const rawAddresses       = body.collectionAddresses as Record<string, unknown>[] | undefined;
  const itemCount          = (body.itemCount as number | undefined) ?? 1;
  const cartItems          = body.cartItems as Array<Record<string, unknown>> | undefined;

  if (!deliveryAddress) {
    return new Response(JSON.stringify({ error: 'deliveryAddress is required', rates: [] }), {
      status: 400, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  // Use first collection address if provided, else configured defaults
  const collectionAddress = rawAddresses?.[0] ?? {
    street_address: Deno.env.get('DEFAULT_COLLECTION_STREET') ?? '8 Handel Road',
    local_area:     Deno.env.get('DEFAULT_COLLECTION_SUBURB') ?? 'Ormonde',
    city:           Deno.env.get('DEFAULT_COLLECTION_CITY')   ?? 'Johannesburg',
    zone:           Deno.env.get('DEFAULT_COLLECTION_ZONE')   ?? 'GAU',
    code:           Deno.env.get('DEFAULT_COLLECTION_CODE')   ?? '2091',
    country:        'ZA',
  };

  // Build items — use actual cart items if provided, else estimate from itemCount
  const items = cartItems && cartItems.length > 0
    ? cartItems.map((item: Record<string, unknown>) => ({
        description: String(item.description ?? 'Product'),
        quantity:    Number(item.quantity    ?? 1),
        length_cm:   Number(item.length_cm  ?? 30),
        width_cm:    Number(item.width_cm   ?? 25),
        height_cm:   Number(item.height_cm  ?? 20),
        weight_kg:   Number(item.weight_kg  ?? 0.5),
        price:       Number(item.price      ?? 100),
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
    ? cartItems.reduce(
        (sum: number, item: Record<string, unknown>) =>
          sum + Number(item.price ?? 0) * Number(item.quantity ?? 1),
        0,
      )
    : itemCount * 100;

  const checkoutBody = {
    collection_address: collectionAddress,
    delivery_address:   deliveryAddress,
    items,
    declared_value:  Math.max(100, declaredValue),
    delivery_type:   ['door', 'locker', 'counter'],
  };

  console.log(JSON.stringify({
    event:            'CHECKOUT_RATES_REQUEST',
    delivery_city:    (deliveryAddress as Record<string, unknown>).city,
    item_count:       itemCount,
    collection_city:  (collectionAddress as Record<string, unknown>).city,
  }));

  let res: Response;
  try {
    res = await fetch(`${base}/rates-at-checkout`, {
      method:  'POST',
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json',
        'Accept':        'application/json',
      },
      body: JSON.stringify(checkoutBody),
    });
  } catch (err: unknown) {
    const msg = redact(String(err), apiKey);
    console.error(JSON.stringify({ event: 'CHECKOUT_RATES_ERROR', error: msg }));
    return new Response(JSON.stringify({ error: `Network error: ${msg}`, rates: [] }), {
      status: 502, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  const rawText = await res.text();

  if (!res.ok) {
    const safeText = redact(rawText.slice(0, 500), apiKey);
    console.error(JSON.stringify({ event: 'CHECKOUT_RATES_ERROR', http_status: res.status, body: safeText }));
    return new Response(JSON.stringify({ error: `Bob Go returned ${res.status}`, detail: safeText, rates: [] }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  let data: Record<string, unknown>;
  try {
    data = JSON.parse(rawText);
  } catch {
    return new Response(JSON.stringify({ error: 'Non-JSON response from Bob Go', rates: [] }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  const rawRates: Rate[] = Array.isArray(data.rates) ? (data.rates as Rate[]) : [];

  const rates = rawRates.map((r: Rate) => {
    const serviceCode  = String(r.service_code ?? '');
    const serviceName  = String(r.service_name ?? '');
    const description  = String(r.description  ?? '');
    const providerSlug = String(r.delivery_location_provider_slug ?? '');
    const rateType     = String(r.type ?? 'door'); // 'door' | 'pickup-point'

    // For pickup-point rates, parse location display info from service_name + description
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
      // Unique within this quote set — service_code, NOT id (all pickup rates share id 317729 etc.)
      service_code:                      serviceCode,
      id:                                r.id,
      service_name:                      serviceName,
      type:                              rateType,
      total_price:                       r.total_price,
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
      // Parsed display fields (pickup-point only)
      location_display_name:             locationDisplayName  || null,
      location_address:                  locationAddress      || null,
      location_trading_hours:            locationTradingHours || null,
      location_hint:                     locationHint         || null,
      location_network:                  locationNetwork      || null,
    };
  });

  const doorRates   = rates.filter((r) => r.type === 'door');
  const pickupRates = rates.filter((r) => r.type === 'pickup-point');

  console.log(JSON.stringify({
    event:        'CHECKOUT_RATES_OK',
    total:        rates.length,
    door_count:   doorRates.length,
    pickup_count: pickupRates.length,
  }));

  return new Response(
    JSON.stringify({ rates, count: rates.length, door_count: doorRates.length, pickup_count: pickupRates.length }),
    { status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' } },
  );
});
