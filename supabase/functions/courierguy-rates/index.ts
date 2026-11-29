// CourierGuy TCG API — rates proxy
// Base URL: https://api.portal.thecourierguy.co.za (Shiplogic, confirmed working 2026-11-29)
// For PUDO: single call with smallest parcel (fits all locker sizes) → all available tiers returned.
// Dimensions label derived from TCG service level name so it always matches the locker name.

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

// Smallest parcel so the API returns ALL available locker size tiers for that location
const PUDO_PROBE_PARCEL = {
  submitted_length_cm: 20,
  submitted_width_cm:  15,
  submitted_height_cm: 10,
  submitted_weight_kg: 0.3,
  parcel_description:  'Herbal Products',
};

// Derive human-readable dimensions from TCG service level name
function dimensionsLabel(serviceName: string): string {
  const n = serviceName.toLowerCase();
  if (n.includes('extra') || n.includes('xl'))          return 'Extra Large · 60×50×35 cm · up to 5 kg';
  if (n.includes('large'))                               return 'Large · 50×40×25 cm · up to 1 kg';
  if (n.includes('medium') || n.includes('med'))         return 'Medium · 35×25×15 cm · up to 0.5 kg';
  if (n.includes('small'))                               return 'Small · 20×15×10 cm · up to 0.3 kg';
  return serviceName; // fallback: show name as-is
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
      // Single call with smallest parcel — TCG returns every locker size available at that location
      const rateBody = {
        collection_address: collectionAddress,
        parcels: [PUDO_PROBE_PARCEL],
        delivery_pickup_point_id: pudoPointId,
        delivery_pickup_point_provider: 'tcg-locker',
      };

      const cgRes = await fetch('https://api.portal.thecourierguy.co.za/rates', {
        method: 'POST',
        headers: { 'Authorization': `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(rateBody),
      });

      if (!cgRes.ok) {
        const errText = await cgRes.text();
        return new Response(errText, {
          status: cgRes.status, headers: { ...CORS, 'Content-Type': 'application/json' },
        });
      }

      const text = await cgRes.text();
      let data: unknown;
      try { data = JSON.parse(text); } catch { data = { raw: text }; }

      let rawRates: unknown[] = [];
      if (Array.isArray(data)) rawRates = data;
      else if (data && typeof data === 'object' && Array.isArray((data as Record<string,unknown>)['rates'])) {
        rawRates = (data as Record<string,unknown>)['rates'] as unknown[];
      }

      // Deduplicate by service_level.code; annotate with _dimensions from service name
      const seen = new Set<string>();
      const rates: unknown[] = [];
      for (const rate of rawRates) {
        const r = rate as Record<string, unknown>;
        const level = (r['service_level'] as Record<string,unknown>) ?? {};
        const code = String(level['code'] ?? r['service_level_code'] ?? Math.random());
        if (seen.has(code)) continue;
        seen.add(code);
        const name = String(level['name'] ?? '');
        rates.push({ ...r, _dimensions: dimensionsLabel(name) });
      }

      return new Response(JSON.stringify({ rates }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });

    } else {
      // D2D: single call with itemCount-based dimensions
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
