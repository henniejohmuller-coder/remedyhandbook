// CourierGuy TCG API — rates proxy
// Base URL: https://api.portal.thecourierguy.co.za (Shiplogic, confirmed working 2026-11-29)
// For PUDO: calls 4x (S/M/L/XL parcel sizes) in parallel; injects _dimensions into each rate.

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const DEFAULT_COLLECTION = {
  street_address: '8 Handel Road',
  suburb:         'Ormonde',
  city:           'Johannesburg',
  zone:           'GAU',
  code:           '2091',
  country:        'ZA',
};

// 4 parcel sizes → 4 locker size tiers; _label injected into the returned rate object
const PARCEL_SIZES = [
  {
    _label: 'Small  ·  20×15×10 cm  ·  up to 0.3 kg',
    submitted_length_cm: 20, submitted_width_cm: 15, submitted_height_cm: 10,
    submitted_weight_kg: 0.3, parcel_description: 'Herbal Products',
  },
  {
    _label: 'Medium  ·  35×25×15 cm  ·  up to 0.5 kg',
    submitted_length_cm: 35, submitted_width_cm: 25, submitted_height_cm: 15,
    submitted_weight_kg: 0.5, parcel_description: 'Herbal Products',
  },
  {
    _label: 'Large  ·  50×40×25 cm  ·  up to 1 kg',
    submitted_length_cm: 50, submitted_width_cm: 40, submitted_height_cm: 25,
    submitted_weight_kg: 1.0, parcel_description: 'Herbal Products',
  },
  {
    _label: 'Extra Large  ·  60×50×35 cm  ·  up to 5 kg',
    submitted_length_cm: 60, submitted_width_cm: 50, submitted_height_cm: 35,
    submitted_weight_kg: 5.0, parcel_description: 'Herbal Products',
  },
];

async function fetchRates(
  apiKey: string,
  collectionAddress: Record<string, unknown>,
  size: typeof PARCEL_SIZES[number],
  deliveryField: Record<string, unknown>,
): Promise<unknown[]> {
  const { _label, ...parcel } = size;

  const body = {
    collection_address: collectionAddress,
    parcels: [parcel],
    ...deliveryField,
  };

  const res = await fetch('https://api.portal.thecourierguy.co.za/rates', {
    method: 'POST',
    headers: { 'Authorization': `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });

  if (!res.ok) return [];

  const text = await res.text();
  let data: unknown;
  try { data = JSON.parse(text); } catch { return []; }

  let rates: unknown[] = [];
  if (Array.isArray(data)) rates = data;
  else if (data && typeof data === 'object' && Array.isArray((data as Record<string,unknown>)['rates'])) {
    rates = (data as Record<string,unknown>)['rates'] as unknown[];
  }

  // Inject _dimensions label into each rate so Flutter can display it
  return rates.map((r) => ({ ...(r as Record<string,unknown>), _dimensions: _label }));
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const apiKey = Deno.env.get('COURIER_GUY_API_KEY') || '5abd4a09acb541988e2840ba45504899';

    const collectionAddress = (() => {
      const raw = Deno.env.get('COLLECTION_ADDRESS_JSON');
      try { return raw ? JSON.parse(raw) : DEFAULT_COLLECTION; }
      catch { return DEFAULT_COLLECTION; }
    })();

    const body = await req.json();
    const { deliveryAddress, pudoPointId, itemCount = 1 } = body;

    if (!pudoPointId && !deliveryAddress) {
      return new Response(JSON.stringify({ error: 'deliveryAddress or pudoPointId required' }), {
        status: 400, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    if (pudoPointId) {
      const deliveryField = {
        delivery_pickup_point_id: pudoPointId,
        delivery_pickup_point_provider: 'tcg-locker',
      };

      const results = await Promise.all(
        PARCEL_SIZES.map((size) => fetchRates(apiKey, collectionAddress, size, deliveryField))
      );

      // Flatten; deduplicate by service_level.code + _dimensions so same service with different
      // size labels both appear
      const seen = new Set<string>();
      const rates: unknown[] = [];
      for (const batch of results) {
        for (const rate of batch) {
          const r = rate as Record<string, unknown>;
          const level = (r['service_level'] as Record<string,unknown>) ?? {};
          const code = String(level['code'] ?? r['service_level_code'] ?? '');
          const dim  = String(r['_dimensions'] ?? '');
          const key  = `${code}||${dim}`;
          if (!seen.has(key)) { seen.add(key); rates.push(rate); }
        }
      }

      return new Response(JSON.stringify({ rates }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });

    } else {
      // D2D: single call
      const parcel = {
        submitted_length_cm: 30,
        submitted_width_cm:  25,
        submitted_height_cm: itemCount > 3 ? 30 : 20,
        submitted_weight_kg: Math.min(itemCount * 0.5, 5),
        parcel_description:  'Herbal Products',
      };

      const cgRes = await fetch('https://api.portal.thecourierguy.co.za/rates', {
        method: 'POST',
        headers: { 'Authorization': `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          collection_address: collectionAddress,
          parcels: [parcel],
          delivery_address: deliveryAddress,
        }),
      });

      const text = await cgRes.text();
      let data: unknown;
      try { data = JSON.parse(text); } catch { data = { raw: text }; }

      return new Response(JSON.stringify(data), {
        status: cgRes.status, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
