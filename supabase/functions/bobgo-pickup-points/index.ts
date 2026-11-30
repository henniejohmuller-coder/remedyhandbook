// bobgo-pickup-points — Bob Go GET /v2/locations proxy (coordinate-based discovery).
// Accepts lat/lng or bounding-box params directly — NO geocoding.
// Preserves all original Bob Go location fields.
// Use bobgo-checkout-rates (POST /v2/rates-at-checkout) for the checkout delivery flow.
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

type Location = Record<string, unknown>;

/** Primary display name for a pickup location.
 *  For Bob Box lockers: physical location name (e.g. "Checkers Stellenbosch").
 *  For Pargo counters: shop name (e.g. "Clicks – Eikestad Mall").
 *  Fallback chain matches the approved implementation brief.
 */
function displayName(loc: Location): string {
  const humanName  = typeof loc.human_name   === 'string' ? loc.human_name.trim()   : '';
  const name       = typeof loc.name         === 'string' ? loc.name.trim()         : '';
  const fullAddr   = typeof loc.full_address === 'string' ? loc.full_address.trim() : '';
  const addr       = typeof loc.address      === 'string' ? loc.address.trim()      : '';
  const id         = loc.id ?? '';
  // human_name is "" (empty string) for Pargo counters — use || not ??
  return humanName || name || fullAddr || addr || `Pickup point ${id}`;
}

serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });

  const apiKey = Deno.env.get('BOBGO_API_KEY') ?? '';
  const base   = Deno.env.get('BOBGO_BASE_URL') ?? 'https://api.bobgo.co.za/v2';

  if (!apiKey) {
    console.error(JSON.stringify({ event: 'PICKUP_POINTS_ERROR', error: 'BOBGO_API_KEY not configured' }));
    return new Response(JSON.stringify({ error: 'BOBGO_API_KEY not configured', locations: [] }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { /* empty body or GET params follow */ }

  // Accept coordinate params from body (Supabase functions.invoke always POSTs)
  const lat         = body.lat         as number | undefined;
  const lng         = body.lng         as number | undefined;
  const minLat      = body.min_lat     as number | undefined;
  const maxLat      = body.max_lat     as number | undefined;
  const minLng      = body.min_lng     as number | undefined;
  const maxLng      = body.max_lng     as number | undefined;
  const limit       = (body.limit      as number | undefined) ?? 20;
  const provider    = body.provider    as string | undefined; // 'bobbox' | 'pargo'
  const locationId  = body.location_id as number | undefined;

  // Build query string — no geocoding, coordinates provided directly by caller
  const params = new URLSearchParams();

  if (lat !== undefined && lng !== undefined) {
    params.set('lat', String(lat));
    params.set('lng', String(lng));
  } else if (minLat !== undefined && maxLat !== undefined && minLng !== undefined && maxLng !== undefined) {
    params.set('min_lat', String(minLat));
    params.set('max_lat', String(maxLat));
    params.set('min_lng', String(minLng));
    params.set('max_lng', String(maxLng));
  } else if (locationId !== undefined && provider !== undefined) {
    // Specific location by ID + provider
    params.set('location_id',  String(locationId));
    params.set('provider_slug', provider);
  } else {
    return new Response(
      JSON.stringify({ error: 'Provide lat+lng, bounding-box (min_lat/max_lat/min_lng/max_lng), or location_id+provider', locations: [] }),
      { status: 400, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' } },
    );
  }

  if (limit)   params.set('limit', String(limit));

  const url = `${base}/locations?${params.toString()}`;

  console.log(JSON.stringify({ event: 'PICKUP_POINTS_REQUEST', url }));

  let res: Response;
  try {
    res = await fetch(url, {
      method:  'GET',
      headers: { 'Authorization': `Bearer ${apiKey}`, 'Accept': 'application/json' },
    });
  } catch (err: unknown) {
    const msg = redact(String(err), apiKey);
    console.error(JSON.stringify({ event: 'PICKUP_POINTS_ERROR', error: msg }));
    return new Response(JSON.stringify({ error: `Network error: ${msg}`, locations: [] }), {
      status: 502, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  const rawText = await res.text();

  if (!res.ok) {
    const safeText = redact(rawText.slice(0, 500), apiKey);
    console.error(JSON.stringify({ event: 'PICKUP_POINTS_ERROR', http_status: res.status, body: safeText }));
    return new Response(JSON.stringify({ error: `Bob Go returned ${res.status}`, locations: [] }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  let data: Record<string, unknown>;
  try {
    data = JSON.parse(rawText);
  } catch {
    return new Response(JSON.stringify({ error: 'Non-JSON response from Bob Go', locations: [] }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
    });
  }

  const rawLocations: Location[] = Array.isArray(data.locations) ? (data.locations as Location[]) : [];

  const locations = rawLocations.map((loc: Location) => ({
    // Computed display name (approved fallback chain)
    display_name:            displayName(loc),
    // All original Bob Go fields preserved
    id:                      loc.id,
    name:                    loc.name,
    human_name:              loc.human_name,
    type:                    loc.type,
    lat:                     loc.lat,
    lng:                     loc.lng,
    full_address:            loc.full_address,
    address:                 loc.address,
    trading_hours:           loc.trading_hours,
    provider_slug:           loc.provider_slug,
    provider_slugs:          loc.provider_slugs,
    location_provider_slug:  loc.location_provider_slug,
    location_provider_name:  loc.location_provider_name,
    image_url:               loc.image_url,
    compartment_errors:      loc.compartment_errors,
    active:                  loc.active,
  }));

  // Apply provider filter client-specified in body
  const filtered = provider
    ? locations.filter((l) =>
        String(l.location_provider_slug ?? l.provider_slug ?? '').toLowerCase() === provider.toLowerCase())
    : locations;

  console.log(JSON.stringify({
    event:    'PICKUP_POINTS_OK',
    total:    rawLocations.length,
    returned: filtered.length,
  }));

  return new Response(
    JSON.stringify({ locations: filtered, count: filtered.length }),
    { status: 200, headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' } },
  );
});
