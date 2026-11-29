// Bob Go API — pickup points proxy
// Bob Go does NOT support text search — requires lat/lng coordinates.
// This function geocodes the search text via OSM Nominatim, then
// queries Bob Go by coordinates.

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
    const apiKey  = Deno.env.get('BOBGO_API_KEY') ?? '';
    const baseUrl = Deno.env.get('BOBGO_BASE_URL') ?? 'https://api.bobgo.co.za/v2';

    if (!apiKey) {
      return new Response(JSON.stringify({ error: 'BOBGO_API_KEY not configured', pickup_points: [] }), {
        status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // Read params from POST body or URL
    let search = '', providerSlug = '', type = '';
    let lat: number | null = null, lng: number | null = null;
    const url = new URL(req.url);

    if (req.method === 'POST') {
      try {
        const body = await req.json();
        search       = body?.search      ?? '';
        providerSlug = body?.provider    ?? '';
        type         = body?.type        ?? '';
        lat          = body?.lat         ?? null;
        lng          = body?.lng         ?? null;
      } catch { /* fall through */ }
    } else {
      search       = url.searchParams.get('search')   ?? '';
      providerSlug = url.searchParams.get('provider') ?? '';
      type         = url.searchParams.get('type')     ?? '';
      const rawLat = url.searchParams.get('lat');
      const rawLng = url.searchParams.get('lng');
      if (rawLat) lat = parseFloat(rawLat);
      if (rawLng) lng = parseFloat(rawLng);
    }

    // Step 1: If no coordinates provided, geocode the search text via Nominatim
    if ((lat === null || lng === null) && search.length > 0) {
      const geoQuery = encodeURIComponent(`${search}, South Africa`);
      const geoUrl = `https://nominatim.openstreetmap.org/search?q=${geoQuery}&format=json&limit=1&countrycodes=za`;
      console.log(`[bobgo-pickup-points] geocoding: ${geoUrl}`);

      const geoRes = await fetch(geoUrl, {
        headers: { 'User-Agent': 'RemedyHandbook/1.0 (dispatch@willowwellness.co.za)' },
      });

      if (geoRes.ok) {
        const geoData = await geoRes.json().catch(() => []);
        if (Array.isArray(geoData) && geoData.length > 0) {
          lat = parseFloat(geoData[0].lat);
          lng = parseFloat(geoData[0].lon);
          console.log(`[bobgo-pickup-points] geocoded "${search}" → lat=${lat} lng=${lng}`);
        } else {
          console.log(`[bobgo-pickup-points] geocode returned no results for "${search}"`);
        }
      } else {
        console.log(`[bobgo-pickup-points] geocode failed: ${geoRes.status}`);
      }
    }

    // Step 2: Query Bob Go pickup points by lat/lng
    const params = new URLSearchParams();
    if (lat !== null && lng !== null) {
      params.set('lat', String(lat));
      params.set('lng', String(lng));
    }
    if (providerSlug) params.set('provider_slug', providerSlug);
    params.set('limit', '20');

    const fetchUrl = `${baseUrl}/pickup-points?${params.toString()}`;
    console.log(`[bobgo-pickup-points] fetching: ${fetchUrl}`);

    const bobGoRes = await fetch(fetchUrl, {
      headers: { 'Authorization': `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    });

    const rawText = await bobGoRes.text();
    console.log(`[bobgo-pickup-points] status=${bobGoRes.status} body_preview=${rawText.slice(0, 300)}`);

    if (!bobGoRes.ok) {
      return new Response(JSON.stringify({ error: `BobGo error: ${bobGoRes.status}`, pickup_points: [] }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    let data: Record<string, unknown>;
    try { data = JSON.parse(rawText); } catch { data = {}; }

    type RawPoint = Record<string, unknown>;
    const rawPoints: RawPoint[] = Array.isArray(data?.pickup_points)
      ? data.pickup_points as RawPoint[]
      : Array.isArray(data)
        ? data as unknown as RawPoint[]
        : [];

    console.log(`[bobgo-pickup-points] got ${rawPoints.length} points`);

    let points = rawPoints.map((p) => ({
      id:              String(p.id),
      name:            p.name,
      address:         [p.address, p.suburb].filter(Boolean).join(', '),
      city:            p.city,
      province:        p.province,
      postal_code:     p.postal_code,
      type:            resolveType(String(p.provider_slug ?? ''), String(p.type ?? '')),
      provider_slug:   p.provider_slug,
      bobgo_type:      p.type,
      location_id:     p.id,
      operating_hours: p.operating_hours,
      lat:             p.lat,
      lng:             p.lng,
    }));

    // Client-side type filter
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

function resolveType(providerSlug: string, bobgoType: string): string {
  if (providerSlug === 'bobbox') return 'locker';
  if (providerSlug === 'pargo')  return 'counter';
  if (bobgoType === 'locker')    return 'locker';
  return 'counter';
}
