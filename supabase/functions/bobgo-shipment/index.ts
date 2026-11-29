// Bob Go API — shipment creation + waybill proxy
// POST to create a shipment, then GET the waybill PDF URL.
// NEVER called without explicit order placement approval.

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

// Default collection address (Willow Wellness warehouse)
const DEFAULT_COLLECTION_ADDRESS = {
  street_address: '8 Handel Road',
  local_area:     'Ormonde',
  city:           'Johannesburg',
  zone:           'GAU',
  code:           '2091',
  country:        'ZA',
};

const DEFAULT_COLLECTION_CONTACT = {
  name:  'Willow Wellness',
  phone: '+27110000000',
  email: 'dispatch@willowwellness.co.za',
};

serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const apiKey  = Deno.env.get('BOBGO_API_KEY') ?? '';
    const baseUrl = Deno.env.get('BOBGO_BASE_URL') ?? 'https://api.bobgo.co.za/v2';

    // Allow overriding collection address/contact from secrets (like Courier Guy does)
    let collectionAddress = DEFAULT_COLLECTION_ADDRESS;
    let collectionContact = DEFAULT_COLLECTION_CONTACT;

    const collAddrJson = Deno.env.get('COLLECTION_ADDRESS_JSON');
    const collContJson = Deno.env.get('COLLECTION_CONTACT_JSON');
    if (collAddrJson) {
      try { collectionAddress = JSON.parse(collAddrJson); } catch { /* use default */ }
    }
    if (collContJson) {
      try { collectionContact = JSON.parse(collContJson); } catch { /* use default */ }
    }

    if (!apiKey) {
      return new Response(JSON.stringify({ error: 'BOBGO_API_KEY not configured' }), {
        status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
      });
    }

    const body = await req.json();
    const {
      orderId,
      orderRef,
      providerSlug,          // e.g. 'fastway', 'aramex', 'bobbox', 'pargo'
      serviceLevelCode,      // e.g. 'ECO', 'OVN', 'PARCEL'
      recipientName,
      recipientPhone,
      recipientEmail,
      itemCount = 1,
      // D2D
      deliveryAddress,       // { street_address, local_area, city, zone, code, country }
      // Pickup point
      pickupPointLocationId, // number — Bob Go location_id
      // Optional multi-supplier collection
      collectionAddressOverride,
    } = body;

    if (!providerSlug || !serviceLevelCode) {
      return new Response(
        JSON.stringify({ error: 'providerSlug and serviceLevelCode are required' }),
        { status: 400, headers: { ...CORS, 'Content-Type': 'application/json' } },
      );
    }

    const parcel = {
      description: `Order ${orderRef ?? orderId}`,
      length_cm:   30,
      width_cm:    25,
      height_cm:   itemCount > 3 ? 30 : 20,
      weight_kg:   Math.min(itemCount * 0.5, 5),
      quantity:    1,
    };

    const shipmentBody: Record<string, unknown> = {
      provider_slug:       providerSlug,
      service_level_code:  serviceLevelCode,
      collection_address:  collectionAddressOverride ?? collectionAddress,
      collection_contact:  collectionContact,
      delivery_contact: {
        name:  recipientName,
        phone: recipientPhone,
        email: recipientEmail,
      },
      items: [parcel],
      reference: orderRef ?? orderId,
      customer_reference: orderId,
    };

    // Delivery destination: D2D or pickup point
    if (pickupPointLocationId) {
      shipmentBody.delivery_pickup_point_location_id = pickupPointLocationId;
    } else if (deliveryAddress) {
      shipmentBody.delivery_address = deliveryAddress;
    } else {
      return new Response(
        JSON.stringify({ error: 'Either deliveryAddress or pickupPointLocationId is required' }),
        { status: 400, headers: { ...CORS, 'Content-Type': 'application/json' } },
      );
    }

    // Create shipment
    const shipRes = await fetch(`${baseUrl}/shipments`, {
      method:  'POST',
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json',
      },
      body: JSON.stringify(shipmentBody),
    });

    if (!shipRes.ok) {
      const errText = await shipRes.text().catch(() => '');
      console.log('BobGo shipment error:', shipRes.status, errText);
      return new Response(
        JSON.stringify({ error: `BobGo shipment failed: ${shipRes.status}`, detail: errText }),
        { status: 500, headers: { ...CORS, 'Content-Type': 'application/json' } },
      );
    }

    const shipData = await shipRes.json().catch(() => ({}));
    const trackingRef: string = shipData?.tracking_reference ?? shipData?.id ?? '';

    if (!trackingRef) {
      return new Response(
        JSON.stringify({ error: 'Shipment created but no tracking_reference returned', raw: shipData }),
        { status: 500, headers: { ...CORS, 'Content-Type': 'application/json' } },
      );
    }

    // Fetch waybill
    const waybillRes = await fetch(
      `${baseUrl}/shipments/waybill?tracking_references[]=${encodeURIComponent(trackingRef)}`,
      {
        headers: {
          'Authorization': `Bearer ${apiKey}`,
          'Content-Type':  'application/json',
        },
      },
    );

    let waybillUrl: string | null = null;
    if (waybillRes.ok) {
      const wb = await waybillRes.json().catch(() => ({}));
      // Bob Go returns { waybill_url } or similar
      waybillUrl = wb?.waybill_url ?? wb?.url ?? null;
    } else {
      console.log('BobGo waybill fetch error:', waybillRes.status);
    }

    return new Response(
      JSON.stringify({
        trackingReference: trackingRef,
        waybillUrl,
        shipment: {
          provider_slug:      providerSlug,
          service_level_code: serviceLevelCode,
          tracking_reference: trackingRef,
        },
      }),
      { status: 200, headers: { ...CORS, 'Content-Type': 'application/json' } },
    );

  } catch (err) {
    console.error('bobgo-shipment error:', String(err));
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500, headers: { ...CORS, 'Content-Type': 'application/json' },
    });
  }
});
