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

// Probe parcel: fits inside XS locker (60×17×8 cm) — height must be ≤8 cm
// This ensures ALL locker size tiers (XS through XL) are returned by the API.
const PUDO_PROBE_PARCEL = {
  submitted_length_cm: 30,
  submitted_width_cm:  15,
  submitted_height_cm: 7,   // ≤8 cm so it qualifies for XS locker
  submitted_weight_kg: 0.3,
  parcel_description:  'Herbal Products',
};

// TCG actual locker dimensions (from pudo.co.za pricing page):
//   XS: 60×17×8 cm, max 2 kg  — Door to Locker ~R60
//   S:  60×41×8 cm, max 5 kg  — Door to Locker ~R70
//   M:  60×41×19 cm, max 10 kg — Door to Locker ~R100
//   L:  60×41×41 cm, max 15 kg — Door to Locker ~R150
//   XL: 60×41×69 cm, max 20 kg — Door to Locker ~R200
function dimensionsLabel(serviceName: string): string {
  const n = serviceName.toLowerCase();
  // Check 'extra small' / 'xs' BEFORE 'extra large' / 'xl' to avoid mis-match
  if (n.includes('extra small') || n.includes('xs')) return 'XS · 60×17×8 cm · max 2 kg';
  if (n.includes('extra large') || n.includes('xl')) return 'XL · 60×41×69 cm · max 20 kg';
  if (n.includes('large'))                            return 'L · 60×41×41 cm · max 15 kg';
  if (n.includes('medium') || n.includes('med'))      return 'M · 60×41×19 cm · max 10 kg';
  if (n.includes('small'))                            return 'S · 60×41×8 cm · max 5 kg';
  return serviceName;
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
