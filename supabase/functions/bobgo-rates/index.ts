// Bob Go API — rates proxy
// POST /v2/rates-at-checkout
// Returns normalized DeliveryQuote-compatible JSON for door-to-door and pickup-point rates.
// Supports multi-supplier: one rate call per collection address, cheapest D2D wins.

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const DEFAULT_COLLECTION = {
  street_address: '8 Handel Road',
  local_area:     'Ormonde',
  city:           'Johannesburg',
  zone:           'Gauteng',
  code:           '2091',
  country:        'ZA',
  type:           'business',
};

interface BobGoRate {
  id:                             number;
  service_name:                   string;
  service_code:                   string;
  total_price:                    number;
  min_delivery_date:              string | null;
  max_delivery_date:              string | null;
  type:                           string; // 'door' | 'pickup-point' | 'in-store-pickup'
  provider_slug:                  string;
  service_level_code:             string;
  pickup_point_location_id:       number | null;
  delivery_location_provider_slug: string | null;
  pickup_point_location_distance: number | null;
}

function deliveryWindow(rate: BobGoRate): string | null {
  if (rate.min_delivery_date && rate.max_delivery_date) {
    const min = new Date(rate.min_delivery_date);
    const max = new Date(rate.max_delivery_date);
    const today = new Date();
    const minDays = Math.ceil((min.getTime() - today.getTime()) / 86400000);
    const maxDays = Math.ceil((max.getTime() - today.getTime()) / 86400000);
    if (minDays === maxDays) return `${minDays} day${minDays !== 1 ? 's' : ''}`;
    return `${minDays}–${maxDays} days`;
  }
  return null;
}

function pickupProviderLabel(slug: string | null): string {
  if (slug === 'bobbox') return 'Bob Box Locker';
  if (slug === 'pargo') return 'Pargo Collection Point';
  return slug ?? '';
}

async function fetchBobGoRates(
  apiKey: string,
  baseUrl: string,
  collectionAddress: Record<string, unknown>,
  deliveryPayload: Record<string, unknown>,
  itemCount: number,
): Promise<BobGoRate[]> {
  const parcel = {
    description: 'Herbal Products',
    length_cm:   30,
    width_cm:    25,
    height_cm:   itemCount > 3 ? 30 : 20,
    weight_kg:   Math.min(itemCount * 0.5, 5),
    quantity:    1,
  };

  const body = {
    collection_address: collectionAddress,
    items: [parcel],
    ...deliveryPayload,
  };

  const res = await fetch(`${baseUrl}/rates-at-checkout`, {
    method:  'POST',
    headers: {
      'Authorization': `Bearer ${apiKey}`,
      'Content-Type':  'application/json',
    },
    body: JSON.stringify(body),
  });

  if (!res.ok) {
    console.log('BobGo rates error:', res.status, await res.text().catch(() => ''));
    return [];
  }

  const data = await res.json().catch(() => ({}));
  const rates = data?.rates;
  return Array.isArray(rates) ? rates : [];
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

    const body = await req.json();
    const {
      itemCount = 1,
      deliveryAddress,       // D2D: { street_address, local_area, city, zone, code, country }
      pickupPointLocationId, // Pickup-point delivery
      collectionAddresses,   // Optional: array of { name, street_address, local_area, city, zone, code, country }
    } = body;

    const suppliers: Array<{ name: string; [k: string]: unknown }> =
      Array.isArray(collectionAddresses) && collectionAddresses.length > 0
        ? collectionAddresses
        : [{ name: 'Default', ...DEFAULT_COLLECTION }];

    const isPickup = !!pickupPointLocationId;

    // Build delivery payload
    const deliveryPayload: Record<string, unknown> = isPickup
      ? { delivery_pickup_point_location_id: pickupPointLocationId }
      : { delivery_address: deliveryAddress };

    if (isPickup) {
      // For pickup points we don't need multi-supplier summing — just use first supplier
      const { name: _n, ...addr } = suppliers[0];
      const rates = await fetchBobGoRates(apiKey, baseUrl, addr, deliveryPayload, itemCount);

      const normalized = rates
        .filter(r => r.type === 'pickup-point')
        .map(r => ({
          service_level: {
            code:             `bobgo:${r.provider_slug}:${r.service_level_code}`,
            name:             r.service_name,
            delivery_window:  deliveryWindow(r),
          },
          rate:               r.total_price,
          provider:           'bobgo',
          bobgo_provider_slug:     r.provider_slug,
          bobgo_service_level_code: r.service_level_code,
          bobgo_rate_id:      r.id,
          bobgo_type:         r.type,
          pickup_point_location_id: r.pickup_point_location_id,
          pickup_provider_slug:     r.delivery_location_provider_slug,
          _dimensions: pickupProviderLabel(r.delivery_location_provider_slug),
        }));

      return new Response(JSON.stringify({ rates: normalized }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // D2D — multi-supplier: sum prices by composite key (provider_slug:service_level_code)
    if (suppliers.length === 1) {
      const { name: _n, ...addr } = suppliers[0];
      const rates = await fetchBobGoRates(apiKey, baseUrl, addr, deliveryPayload, itemCount);

      const normalized = rates
        .filter(r => r.type === 'door')
        .map(r => ({
          service_level: {
            code:            `bobgo:${r.provider_slug}:${r.service_level_code}`,
            name:            r.service_name,
            delivery_window: deliveryWindow(r),
          },
          rate:               r.total_price,
          provider:           'bobgo',
          bobgo_provider_slug:     r.provider_slug,
          bobgo_service_level_code: r.service_level_code,
          bobgo_rate_id:      r.id,
          bobgo_type:         r.type,
        }));

      return new Response(JSON.stringify({ rates: normalized }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // Multi-supplier D2D: parallel calls, sum by composite key
    const perSupplier = await Promise.all(
      suppliers.map(async ({ name, ...addr }) => {
        const rates = await fetchBobGoRates(apiKey, baseUrl, addr, deliveryPayload, itemCount);
        return { supplierName: name as string, rates: rates.filter(r => r.type === 'door') };
      })
    );

    type Agg = {
      serviceName:      string;
      window:           string | null;
      totalPrice:       number;
      providerSlug:     string;
      serviceLevelCode: string;
      rateId:           number;
      breakdown:        { supplierName: string; price: number }[];
    };
    const agg = new Map<string, Agg>();

    for (const r of perSupplier[0].rates) {
      const key = `${r.provider_slug}:${r.service_level_code}`;
      agg.set(key, {
        serviceName:      r.service_name,
        window:           deliveryWindow(r),
        totalPrice:       r.total_price,
        providerSlug:     r.provider_slug,
        serviceLevelCode: r.service_level_code,
        rateId:           r.id,
        breakdown:        [{ supplierName: perSupplier[0].supplierName, price: r.total_price }],
      });
    }

    for (let i = 1; i < perSupplier.length; i++) {
      const { supplierName, rates } = perSupplier[i];
      const supplierMap = new Map(rates.map(r => [`${r.provider_slug}:${r.service_level_code}`, r.total_price]));
      for (const key of [...agg.keys()]) {
        if (!supplierMap.has(key)) {
          agg.delete(key);
        } else {
          const entry = agg.get(key)!;
          const price = supplierMap.get(key)!;
          entry.totalPrice += price;
          entry.breakdown.push({ supplierName, price });
        }
      }
    }

    const combined = [...agg.entries()].map(([key, v]) => ({
      service_level: {
        code:            `bobgo:${key}`,
        name:            v.serviceName,
        delivery_window: v.window,
      },
      rate:               v.totalPrice,
      provider:           'bobgo',
      bobgo_provider_slug:     v.providerSlug,
      bobgo_service_level_code: v.serviceLevelCode,
      bobgo_rate_id:      v.rateId,
      bobgo_type:         'door',
      _supplier_breakdown: v.breakdown,
    }));

    return new Response(JSON.stringify({ rates: combined }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
    });

  } catch (err) {
    console.error('bobgo-rates error:', String(err));
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
