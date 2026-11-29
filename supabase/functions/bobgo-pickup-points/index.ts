// Bob Go API — pickup points proxy
// Correct endpoint: GET /v2/locations (NOT /v2/pickup-points)
// Correct response key: `locations` array (NOT `pickup_points`)
// Bob Go requires lat/lng coordinates — no text search supported.
// This function geocodes the user's search text via OSM Nominatim first.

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

    // Read params from POST body (supabase.functions.invoke always POSTs)
    let search = '', providerSlug = '', type = '';
    let lat: number | null = null, lng: number | null = null;

    if (req.method === 'POST') {
      try {
        const body = await req.json();
        search       = body?.search   ?? '';
        providerSlug = body?.provider ?? '';
        type         = body?.type     ?? '';
        lat          = body?.lat      ?? null;
        lng          = body?.lng      ?? null;
      } catch { /* fall through to URL params */ }
    }

    if (!search && !lat) {
      const url = new URL(req.url);
      search       = url.searchParams.get('search')   ?? '';
      providerSlug = url.searchParams.get('provider') ?? '';
      type         = url.searchParams.get('type')     ?? '';
      const rawLat = url.searchParams.get('lat');
      const rawLng = url.searchParams.get('lng');
      if (rawLat) lat = parseFloat(rawLat);
      if (rawLng) lng = parseFloat(rawLng);
    }

    console.log(`[bobgo-locations] search="${search}" provider="${providerSlug}" type="${type}" lat=${lat} lng=${lng}`);

    // Step 1: Geocode search text to lat/lng via OSM Nominatim
    if ((lat === null || lng === null) && search.length > 0) {
      const geoQuery = encodeURIComponent(`${search}, South Africa`);
      const geoUrl = `https://nominatim.openstreetmap.org/search?q=${geoQuery}&format=json&limit=1&countrycodes=za`;
      console.log(`[bobgo-locations] geocoding: ${geoUrl}`);

      const geoRes = await fetch(geoUrl, {
        headers: { 'User-Agent': 'RemedyHandbook/1.0 (dispatch@willowwellness.co.za)' },
      });

      if (geoRes.ok) {
        const geoData = await geoRes.json().catch(() => []);
        if (Array.isArray(geoData) && geoData.length > 0) {
          lat = parseFloat(geoData[0].lat);
          lng = parseFloat(geoData[0].lon);
          console.log(`[bobgo-locations] geocoded "${search}" → lat=${lat} lng=${lng}`);
        } else {
          console.log(`[bobgo-locations] no geocode result for "${search}"`);
        }
      } else {
        console.log(`[bobgo-locations] geocode HTTP ${geoRes.status}`);
      }
    }

    if (lat === null || lng === null) {
      return new Response(JSON.stringify({ error: 'Could not resolve location coordinates', pickup_points: [] }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // Step 2: Call Bob Go /v2/locations with coordinates
    const params = new URLSearchParams();
    params.set('lat',   String(lat));
    params.set('lng',   String(lng));
    params.set('limit', '20');
    if (providerSlug) params.set('provider_slug', providerSlug);

    const fetchUrl = `${baseUrl}/locations?${params.toString()}`;
    console.log(`[bobgo-locations] fetching: ${fetchUrl}`);

    const bobGoRes = await fetch(fetchUrl, {
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type': 'application/json',
      },
    });

    const rawText = await bobGoRes.text();
    console.log(`[bobgo-locations] status=${bobGoRes.status} preview=${rawText.slice(0, 400)}`);

    if (!bobGoRes.ok) {
      return new Response(JSON.stringify({ error: `BobGo error: ${bobGoRes.status} ${rawText.slice(0,100)}`, pickup_points: [] }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    let data: Record<string, unknown>;
    try { data = JSON.parse(rawText); } catch { data = {}; }

    // Response key is `locations`, not `pickup_points`
    type RawLoc = Record<string, unknown>;
    const rawLocs: RawLoc[] = Array.isArray(data?.locations)
      ? data.locations as RawLoc[]
      : Array.isArray(data)
        ? data as unknown as RawLoc[]
        : [];

    console.log(`[bobgo-locations] got ${rawLocs.length} locations`);

    // Filter out locations with compartment_errors (can't accept our parcel)
    // Map to our PickupPoint model — Flutter expects: id, name, address, city, type, location_id
    let points = rawLocs
      .filter((loc) => {
        const errors = loc.compartment_errors;
        return !Array.isArray(errors) || errors.length === 0;
      })
      .map((loc) => ({
        id:              String(loc.id),
        location_id:     loc.id,
        name:            loc.human_name ?? loc.name,
        address:         loc.address ?? loc.full_address,
        city:            extractCity(String(loc.full_address ?? loc.address ?? '')),
        province:        null,
        postal_code:     null,
        type:            resolveType(String(loc.location_provider_slug ?? loc.provider_slug ?? ''), String(loc.type ?? '')),
        provider_slug:   loc.location_provider_slug ?? loc.provider_slug,
        bobgo_type:      loc.type,
        operating_hours: loc.trading_hours,
        lat:             loc.lat,
        lng:             loc.lng,
        active:          loc.active,
      }));

    // Type filter
    if (type) {
      points = points.filter(p => p.type === type || p.bobgo_type === type);
    }

    return new Response(JSON.stringify({ pickup_points: points }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
    });

  } catch (err) {
    console.error('[bobgo-locations] error:', String(err));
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

function extractCity(fullAddress: string): string {
  // full_address is typically "Street, Suburb, City, Province, Postal"
  const parts = fullAddress.split(',').map(s => s.trim());
  return parts.length >= 3 ? parts[parts.length - 3] : parts[0] ?? '';
}
