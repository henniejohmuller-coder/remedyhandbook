// Bob Go API — pickup points proxy
// GET /v2/pickup-points
// Returns normalized PickupPoint-compatible JSON for Bob Box lockers and Pargo collection points.

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

interface BobGoPickupPoint {
  id:              number;
  name:            string;
  code:            string;
  provider_slug:   string; // 'bobbox' | 'pargo'
  type:            string; // 'locker' | 'kiosk' | 'store'
  address:         string;
  suburb:          string;
  city:            string;
  province:        string;
  postal_code:     string;
  country:         string;
  lat:             number | null;
  lng:             number | null;
  operating_hours: string | null;
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const apiKey  = Deno.env.get('BOBGO_API_KEY') ?? '';
    const baseUrl = Deno.env.get('BOBGO_BASE_URL') ?? 'https://api.bobgo.co.za/v2';

    if (!apiKey) {
      return new Response(JSON.stringify({ error: 'BOBGO_API_KEY not configured' }), {
        status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    const url = new URL(req.url);
    const search        = url.searchParams.get('search') ?? '';
    const providerSlug  = url.searchParams.get('provider') ?? '';   // 'bobbox' | 'pargo' | '' (all)
    const type          = url.searchParams.get('type') ?? '';        // 'locker' | 'kiosk' | ''

    // Build Bob Go query params
    const params = new URLSearchParams();
    if (search)       params.set('search', search);
    if (providerSlug) params.set('provider_slug', providerSlug);

    const bobGoRes = await fetch(`${baseUrl}/pickup-points?${params.toString()}`, {
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json',
      },
    });

    if (!bobGoRes.ok) {
      const errText = await bobGoRes.text().catch(() => '');
      console.log('BobGo pickup-points error:', bobGoRes.status, errText);
      return new Response(JSON.stringify({ error: `BobGo error: ${bobGoRes.status}`, pickup_points: [] }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    const data = await bobGoRes.json().catch(() => ({}));
    const rawPoints: BobGoPickupPoint[] = Array.isArray(data?.pickup_points)
      ? data.pickup_points
      : Array.isArray(data)
        ? data
        : [];

    // Normalize to PickupPoint model
    // PickupPoint: { id, name, address, city, type (locker/counter) }
    // We store provider_slug in type for routing
    let points = rawPoints.map((p) => ({
      id:              String(p.id),
      name:            p.name,
      address:         [p.address, p.suburb].filter(Boolean).join(', '),
      city:            p.city,
      province:        p.province,
      postal_code:     p.postal_code,
      type:            resolveType(p.provider_slug, p.type),
      provider_slug:   p.provider_slug,
      bobgo_type:      p.type,
      location_id:     p.id,
      operating_hours: p.operating_hours,
      lat:             p.lat,
      lng:             p.lng,
    }));

    // Apply type filter if requested
    if (type) {
      points = points.filter(p => p.type === type || p.bobgo_type === type);
    }

    return new Response(JSON.stringify({ pickup_points: points }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
    });

  } catch (err) {
    console.error('bobgo-pickup-points error:', String(err));
    return new Response(JSON.stringify({ error: String(err), pickup_points: [] }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});

/** Map Bob Go provider + type to our PickupPoint type field */
function resolveType(providerSlug: string, bobgoType: string): string {
  if (providerSlug === 'bobbox') return 'locker';
  if (providerSlug === 'pargo')  return 'counter';
  if (bobgoType === 'locker')    return 'locker';
  return 'counter';
}
