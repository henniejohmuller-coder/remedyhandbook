// CourierGuy TCG API — rates proxy
// Base URL: https://api-tcg.co.za
// POST /rates — returns service level options with pricing

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

// Default collection address — override with COLLECTION_ADDRESS_JSON secret
const DEFAULT_COLLECTION = {
  street:      '1 Example Road',
  suburb:      'Sandton',
  city:        'Johannesburg',
  postalCode:  '2196',
  zone:        'GAU',
  country:     'ZA',
  type:        'business',
};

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

    const parcel = {
      length: 30,
      width:  25,
      height: itemCount > 3 ? 30 : 20,
      weight: Math.min(itemCount * 0.5, 5),
      packaging: 'parcel',
    };

    const rateBody: Record<string, unknown> = {
      collection_address: collectionAddress,
      parcels: [parcel],
    };

    if (pudoPointId) {
      // PUDO locker: delivery_address is just the terminal_id
      rateBody['delivery_address'] = { terminal_id: pudoPointId };
    } else if (deliveryAddress) {
      rateBody['delivery_address'] = deliveryAddress;
    } else {
      return new Response(JSON.stringify({ error: 'deliveryAddress or pudoPointId required' }), {
        status: 400, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    console.log('Calling TCG rates, body:', JSON.stringify(rateBody).substring(0, 300));

    const cgRes = await fetch('https://api-tcg.co.za/rates', {
      method: 'POST',
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json',
      },
      body: JSON.stringify(rateBody),
    });

    console.log('TCG rates status:', cgRes.status);
    const text = await cgRes.text();
    console.log('TCG rates response (first 500):', text.substring(0, 500));

    let data: unknown;
    try { data = JSON.parse(text); }
    catch { data = { raw: text }; }

    return new Response(JSON.stringify(data), {
      status: cgRes.status,
      headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  } catch (err) {
    console.error('courierguy-rates error:', String(err));
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
