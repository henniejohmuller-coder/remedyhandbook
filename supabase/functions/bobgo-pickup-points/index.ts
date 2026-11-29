// Bob Go API — pickup points proxy
// Correct endpoint: GET /v2/locations (per developer.bobgo.co.za/pickup-points/)
// Correct response key: `locations` array
// Bob Go requires lat/lng coordinates — no text search supported.
// Geocodes via OSM Nominatim, then queries Bob Go by coordinates.

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

// Default parcel dimensions (same as bobgo-rates)
const PARCEL = {
  stacked_height: 20,
  stacked_width:  25,
  stacked_length: 30,
  total_weight:   1,
};

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const apiKey  = Deno.env.get('BOBGO_API_KEY') ?? '';
    const baseUrl = Deno.env.get('BOBGO_BASE_URL') ?? 'https://api.bobgo.co.za/v2';

    if (!apiKey) {
      return new Response(JSON.stringify({ error: 'BOBGO_API_KEY not configured', pickup_points: [], debug: 'no key' }), {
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
      } catch { /* fall through */ }
    }

    // Fallback: URL query params
    if (!search && lat === null) {
      const url = new URL(req.url);
      search       = url.searchParams.get('search')   ?? '';
      providerSlug = url.searchParams.get('provider') ?? '';
      type         = url.searchParams.get('type')     ?? '';
      const rawLat = url.searchParams.get('lat');
      const rawLng = url.searchParams.get('lng');
      if (rawLat) lat = parseFloat(rawLat);
      if (rawLng) lng = parseFloat(rawLng);
    }

    const debug: Record<string, unknown> = { search, providerSlug, type, lat_in: lat, lng_in: lng };

    // Step 1: Geocode search text to lat/lng via OSM Nominatim
    if ((lat === null || lng === null) && search.length > 0) {
      const geoQuery = encodeURIComponent(`${search}, South Africa`);
      const geoUrl = `https://nominatim.openstreetmap.org/search?q=${geoQuery}&format=json&limit=1&countrycodes=za`;
      debug.geo_url = geoUrl;

      try {
        const geoRes = await fetch(geoUrl, {
          headers: { 'User-Agent': 'RemedyHandbook/1.0 (dispatch@willowwellness.co.za)' },
        });
        debug.geo_status = geoRes.status;

        if (geoRes.ok) {
          const geoData = await geoRes.json().catch(() => []);
          debug.geo_hits = Array.isArray(geoData) ? geoData.length : 0;
          if (Array.isArray(geoData) && geoData.length > 0) {
            lat = parseFloat(geoData[0].lat);
            lng = parseFloat(geoData[0].lon);
            debug.geo_display = geoData[0].display_name;
          }
        } else {
          debug.geo_error = await geoRes.text().catch(() => '');
        }
      } catch (geoErr) {
        debug.geo_exception = String(geoErr);
      }
    }

    debug.resolved_lat = lat;
    debug.resolved_lng = lng;

    if (lat === null || lng === null) {
      return new Response(JSON.stringify({ error: 'Could not resolve location', pickup_points: [], debug }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // Step 2: Call Bob Go GET /v2/locations with coordinates + parcel dimensions
    const params = new URLSearchParams();
    params.set('lat',   String(lat));
    params.set('lng',   String(lng));
    params.set('limit', '30');
    params.set('stacked_height', String(PARCEL.stacked_height));
    params.set('stacked_width',  String(PARCEL.stacked_width));
    params.set('stacked_length', String(PARCEL.stacked_length));
    params.set('total_weight',   String(PARCEL.total_weight));
    if (providerSlug) params.set('provider_slug', providerSlug);

    const fetchUrl = `${baseUrl}/locations?${params.toString()}`;
    debug.bobgo_url = fetchUrl;

    const bobGoRes = await fetch(fetchUrl, {
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type': 'application/json',
      },
    });

    const rawText = await bobGoRes.text();
    debug.bobgo_status  = bobGoRes.status;
    debug.bobgo_preview = rawText.slice(0, 500);

    if (!bobGoRes.ok) {
      return new Response(JSON.stringify({
        error: `BobGo error: ${bobGoRes.status}`,
        pickup_points: [],
        debug,
      }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    let data: Record<string, unknown>;
    try { data = JSON.parse(rawText); } catch { data = {}; }

    // Response key is `locations`
    type RawLoc = Record<string, unknown>;
    const rawLocs: RawLoc[] = Array.isArray(data?.locations)
      ? data.locations as RawLoc[]
      : Array.isArray(data)
        ? data as unknown as RawLoc[]
        : [];

    debug.raw_count = rawLocs.length;

    // Skip locations that can't accept our parcel
    const viable = rawLocs.filter((loc) => {
      const errors = loc.compartment_errors;
      return !Array.isArray(errors) || errors.length === 0;
    });

    debug.viable_count = viable.length;

    let points = viable.map((loc) => ({
      id:              String(loc.id),
      location_id:     loc.id,
      name:            loc.human_name ?? loc.name,
      address:         loc.address ?? loc.full_address,
      city:            extractCity(String(loc.full_address ?? loc.address ?? '')),
      type:            resolveType(
                         String(loc.location_provider_slug ?? loc.provider_slug ?? ''),
                         String(loc.type ?? ''),
                       ),
      provider_slug:   loc.location_provider_slug ?? loc.provider_slug,
      bobgo_type:      loc.type,
      operating_hours: loc.trading_hours,
      lat:             loc.lat,
      lng:             loc.lng,
      active:          loc.active,
    }));

    if (type) {
      points = points.filter(p => p.type === type || p.bobgo_type === type);
    }

    return new Response(JSON.stringify({ pickup_points: points, debug }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
    });

  } catch (err) {
    return new Response(JSON.stringify({ error: String(err), pickup_points: [], debug: { exception: String(err) } }), {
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
  const parts = fullAddress.split(',').map(s => s.trim());
  return parts.length >= 3 ? parts[parts.length - 3] : parts[0] ?? '';
}
