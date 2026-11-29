// CourierGuy TCG API — rates proxy  v22 (multi-supplier)
// Base URL: https://api.portal.thecourierguy.co.za (Shiplogic, confirmed working 2026-11-29)
// For PUDO: single call with smallest parcel (fits all locker sizes) → all available tiers returned.
// For multi-supplier: one rate call per supplier, sum prices by service_level.code (intersection).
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
const PUDO_PROBE_PARCEL = {
  submitted_length_cm: 30,
  submitted_width_cm:  15,
  submitted_height_cm: 7,
  submitted_weight_kg: 0.3,
  parcel_description:  'Herbal Products',
};

function dimensionsLabel(serviceName: string): string {
  const n = serviceName.toLowerCase();
  if (n.includes('extra small') || n.includes('xs')) return 'XS · 60×17×8 cm · max 2 kg';
  if (n.includes('extra large') || n.includes('xl')) return 'XL · 60×41×69 cm · max 20 kg';
  if (n.includes('large'))                            return 'L · 60×41×41 cm · max 15 kg';
  if (n.includes('medium') || n.includes('med'))      return 'M · 60×41×19 cm · max 10 kg';
  if (n.includes('small'))                            return 'S · 60×41×8 cm · max 5 kg';
  return serviceName;
}

interface CollectionAddress {
  name:           string;
  street_address: string;
  suburb:         string;
  city:           string;
  zone:           string;
  code:           string;
  country:        string;
}

type RateRecord = Record<string, unknown>;

function extractRates(data: unknown): RateRecord[] {
  if (Array.isArray(data)) return data as RateRecord[];
  if (data && typeof data === 'object') {
    const d = data as Record<string, unknown>;
    if (Array.isArray(d['rates'])) return d['rates'] as RateRecord[];
  }
  return [];
}

function ratePrice(r: RateRecord): number {
  const v = r['rate'] ?? r['total'] ?? 0;
  return typeof v === 'number' ? v : parseFloat(String(v)) || 0;
}

function rateCode(r: RateRecord): string {
  const level = r['service_level'] as Record<string, unknown> | undefined;
  return String(level?.['code'] ?? r['service_level_code'] ?? '');
}

function rateName(r: RateRecord): string {
  const level = r['service_level'] as Record<string, unknown> | undefined;
  return String(level?.['name'] ?? '');
}

function rateWindow(r: RateRecord): string | null {
  const level = r['service_level'] as Record<string, unknown> | undefined;
  const v = level?.['delivery_window'] ?? r['service_days'];
  return v != null ? String(v) : null;
}

async function fetchRates(
  apiKey: string,
  collectionAddr: Omit<CollectionAddress, 'name'>,
  rateBody: Record<string, unknown>
): Promise<RateRecord[]> {
  const body = { collection_address: collectionAddr, ...rateBody };
  const res = await fetch('https://api.portal.thecourierguy.co.za/rates', {
    method:  'POST',
    headers: { 'Authorization': `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    body:    JSON.stringify(body),
  });
  if (!res.ok) return [];
  const text = await res.text();
  try { return extractRates(JSON.parse(text)); } catch { return []; }
}

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const apiKey = Deno.env.get('COURIER_GUY_API_KEY') || '5abd4a09acb541988e2840ba45504899';

    const body = await req.json();
    const {
      deliveryAddress,
      pudoPointId,
      itemCount = 1,
      collectionAddresses,  // NEW: array of {name, street_address, suburb, city, zone, code, country}
    } = body;

    if (!pudoPointId && !deliveryAddress) {
      return new Response(JSON.stringify({ error: 'deliveryAddress or pudoPointId required' }), {
        status: 400, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // ── Determine collection addresses ───────────────────────────────────────
    const suppliers: CollectionAddress[] = Array.isArray(collectionAddresses) && collectionAddresses.length > 0
      ? collectionAddresses as CollectionAddress[]
      : [{ name: 'DS International', ...DEFAULT_COLLECTION }];

    // ── Build the per-delivery payload ───────────────────────────────────────
    const isPudo = !!pudoPointId;

    const parcel = isPudo
      ? PUDO_PROBE_PARCEL
      : {
          submitted_length_cm: 30,
          submitted_width_cm:  25,
          submitted_height_cm: itemCount > 3 ? 30 : 20,
          submitted_weight_kg: Math.min(itemCount * 0.5, 5),
          parcel_description:  'Herbal Products',
        };

    const deliveryPayload: Record<string, unknown> = {
      parcels: [parcel],
      ...(isPudo
        ? { delivery_pickup_point_id: pudoPointId, delivery_pickup_point_provider: 'tcg-locker' }
        : { delivery_address: deliveryAddress }),
    };

    // ── Single supplier — legacy path (no breakdown needed) ──────────────────
    if (suppliers.length === 1) {
      const { name: _n, ...addr } = suppliers[0];
      const rawRates = await fetchRates(apiKey, addr, deliveryPayload);

      if (isPudo) {
        // Deduplicate by code, annotate with _dimensions
        const seen = new Set<string>();
        const rates: unknown[] = [];
        for (const r of rawRates) {
          const code = rateCode(r);
          if (!code || seen.has(code)) continue;
          seen.add(code);
          rates.push({ ...r, _dimensions: dimensionsLabel(rateName(r)) });
        }
        return new Response(JSON.stringify({ rates }), {
          status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
        });
      }

      // D2D single supplier — return raw so Flutter can use existing parser
      return new Response(JSON.stringify({ rates: rawRates }), {
        status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    // ── Multi-supplier: parallel rate calls, sum by service code ─────────────
    const perSupplierRates = await Promise.all(
      suppliers.map(async ({ name, ...addr }) => {
        const rates = await fetchRates(apiKey, addr, deliveryPayload);
        return { supplierName: name, rates };
      })
    );

    // Build intersection map: only service codes offered by ALL suppliers
    // Map: code → { serviceName, deliveryWindow, totalPrice, breakdown[], isPudo }
    type Agg = {
      serviceName:    string;
      deliveryWindow: string | null;
      totalPrice:     number;
      breakdown:      { supplierName: string; price: number }[];
    };

    const agg = new Map<string, Agg>();

    // First pass: collect all codes from first supplier
    const firstRates = perSupplierRates[0].rates;
    for (const r of firstRates) {
      const code = rateCode(r);
      if (!code) continue;
      const price = ratePrice(r);
      agg.set(code, {
        serviceName:    rateName(r),
        deliveryWindow: rateWindow(r),
        totalPrice:     price,
        breakdown:      [{ supplierName: perSupplierRates[0].supplierName, price }],
      });
    }

    // Subsequent suppliers — only keep codes in intersection
    for (let i = 1; i < perSupplierRates.length; i++) {
      const { supplierName, rates } = perSupplierRates[i];
      const supplierMap = new Map<string, number>();
      for (const r of rates) {
        const code = rateCode(r);
        if (code) supplierMap.set(code, ratePrice(r));
      }

      // Drop codes not offered by this supplier
      for (const code of [...agg.keys()]) {
        if (!supplierMap.has(code)) {
          agg.delete(code);
        } else {
          const entry = agg.get(code)!;
          const price = supplierMap.get(code)!;
          entry.totalPrice += price;
          entry.breakdown.push({ supplierName, price });
        }
      }
    }

    // Convert to output format
    const combinedRates = [...agg.entries()].map(([code, v]) => ({
      service_level: {
        code,
        name:             v.serviceName,
        delivery_window:  v.deliveryWindow,
      },
      rate:               v.totalPrice,
      _supplier_breakdown: v.breakdown,
      ...(isPudo ? { _dimensions: dimensionsLabel(v.serviceName) } : {}),
    }));

    return new Response(JSON.stringify({ rates: combinedRates }), {
      status: 200, headers: { ...CORS, 'Content-Type': 'application/json' },
    });

  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
