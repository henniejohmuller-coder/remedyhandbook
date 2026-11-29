// CourierGuy TCG API — waybill creation proxy
// Base URL: https://api.portal.thecourierguy.co.za (Shiplogic, confirmed working 2026-11-29)
// POST /shipments — creates a shipment and returns waybill/tracking numbers

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const DEFAULT_COLLECTION = {
  street:     '1 Example Road',
  suburb:     'Sandton',
  city:       'Johannesburg',
  postalCode: '2196',
  zone:       'GAU',
  country:    'ZA',
  type:       'business',
};

const DEFAULT_COLLECTION_CONTACT = {
  name:  'Remedy Handbook',
  phone: '+27000000000',
  email: 'orders@remedyhandbook.com',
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

    const collectionContact = (() => {
      const raw = Deno.env.get('COLLECTION_CONTACT_JSON');
      try { return raw ? JSON.parse(raw) : DEFAULT_COLLECTION_CONTACT; }
      catch { return DEFAULT_COLLECTION_CONTACT; }
    })();

    const body = await req.json();
    const {
      serviceCode,
      recipientName,
      recipientPhone,
      recipientEmail,
      deliveryAddress,  // D2D address object
      pudoPointId,      // PUDO locker code e.g. "CG10"
      itemCount = 1,
      orderRef,
    } = body;

    if (!serviceCode || !recipientName || (!deliveryAddress && !pudoPointId)) {
      return new Response(
        JSON.stringify({ error: 'serviceCode, recipientName, and deliveryAddress or pudoPointId are required' }),
        { status: 400, headers: { ...CORS, 'Content-Type': 'application/json' } },
      );
    }

    const parcel = {
      length: 30,
      width:  25,
      height: itemCount > 3 ? 30 : 20,
      weight: Math.min(itemCount * 0.5, 5),
      packaging: 'parcel',
      description: 'Herbal Products',
    };

    const shipmentBody: Record<string, unknown> = {
      service_level_code:   serviceCode,
      customer_reference:   orderRef ?? undefined,
      collection_address:   collectionAddress,
      collection_contact:   collectionContact,
      delivery_contact: {
        name:  recipientName,
        phone: recipientPhone ?? '',
        email: recipientEmail ?? '',
      },
      parcels: [parcel],
    };

    if (pudoPointId) {
      // Shiplogic format: pickup_point_id + provider (not delivery_address.terminal_id)
      shipmentBody['delivery_pickup_point_id'] = pudoPointId;
      shipmentBody['delivery_pickup_point_provider'] = 'tcg-locker';
    } else {
      shipmentBody['delivery_address'] = deliveryAddress;
    }

    console.log('Creating TCG shipment, body:', JSON.stringify(shipmentBody).substring(0, 400));

    const cgRes = await fetch('https://api.portal.thecourierguy.co.za/shipments', {
      method: 'POST',
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json',
      },
      body: JSON.stringify(shipmentBody),
    });

    console.log('TCG shipments status:', cgRes.status);
    const text = await cgRes.text();
    console.log('TCG shipments response (first 500):', text.substring(0, 500));

    let data: Record<string, unknown>;
    try { data = JSON.parse(text); }
    catch { data = { raw: text }; }

    if (!cgRes.ok) {
      return new Response(JSON.stringify({ error: 'TCG shipment error', details: data }), {
        status: cgRes.status, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    const waybillNumber  = (data['waybill_number'] ?? data['shipment_reference'] ?? data['id'] ?? null)?.toString() ?? null;
    const trackingNumber = (data['tracking_reference'] ?? waybillNumber)?.toString() ?? null;

    return new Response(
      JSON.stringify({ waybillNumber, trackingNumber, raw: data }),
      { status: 200, headers: { ...CORS, 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    console.error('courierguy-waybill error:', String(err));
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
