// CourierGuy TCG Locker API — pickup-points proxy
// Base URL: https://api-tcg.co.za
// GET /lockers-data — returns all lockers; filtered server-side by search term

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const apiKey = Deno.env.get('COURIER_GUY_API_KEY') || '5abd4a09acb541988e2840ba45504899';

    const body = await req.json();
    const { search = '', type = 'locker' } = body;

    console.log('Fetching TCG lockers-data, search:', search, 'type:', type);

    // Try with Bearer auth first; TCG docs don't specify auth for this endpoint
    const cgRes = await fetch('https://api-tcg.co.za/lockers-data', {
      headers: { 'Authorization': `Bearer ${apiKey}` },
    });

    console.log('TCG lockers-data status:', cgRes.status);
    const text = await cgRes.text();
    console.log('Response (first 300):', text.substring(0, 300));

    if (!cgRes.ok) {
      return new Response(JSON.stringify({ error: `TCG API error ${cgRes.status}`, raw: text }), {
        status: cgRes.status, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    const all = JSON.parse(text) as Record<string, unknown>[];

    // Filter by search term (name, address, town)
    const q = search.toLowerCase().trim();
    const filtered = q
      ? all.filter((l) => {
          const name    = String(l['name']    ?? '').toLowerCase();
          const address = String(l['address'] ?? '').toLowerCase();
          const town    = String((l['place'] as Record<string, unknown>)?.['town'] ?? '').toLowerCase();
          return name.includes(q) || address.includes(q) || town.includes(q);
        })
      : all;

    // Map to shape Flutter's PickupPoint.fromJson expects
    const points = filtered.slice(0, 30).map((l) => {
      const place = l['place'] as Record<string, unknown> ?? {};
      const lockerType = (l['type'] as Record<string, unknown>)?.['name'];
      return {
        code:    l['code'],
        name:    l['name'],
        address: l['address'],
        city:    place['town'] ?? '',
        suburb:  '',
        type:    lockerType === 'Kiosk' ? 'counter' : 'locker',
      };
    });

    return new Response(JSON.stringify(points), {
      status: 200,
      headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  } catch (err) {
    console.error('pickup-points error:', String(err));
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
