import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/delivery_models.dart';

/// Calls Bob Go via Supabase Edge Functions (server-side proxy).
/// API key never leaves the server — all requests go through:
///   bobgo-checkout-rates → rates-at-checkout (door + all pickup types) ← PRIMARY
///   bobgo-rates          → legacy D2D rate shopping (kept, not modified)
///   bobgo-pickup-points  → coordinate-based location discovery (future map/browse)
///   bobgo-shipment       → create shipment + get waybill (not modified)
class BobGoService {
  static SupabaseClient get _sb => Supabase.instance.client;

  // ─── Checkout rates (primary pickup flow) ───────────────────────────────

  /// Gets all delivery options (door + pickup-point) via POST /v2/rates-at-checkout.
  ///
  /// Returns all rates; callers filter by [DeliveryQuote.rateType]:
  ///   'door'         → D2D options
  ///   'pickup-point' → Bob Box lockers and Pargo counters
  ///
  /// [service_code] is the unique identifier within the returned list.
  /// Bob Go checkout rates share the same [id]; never use id alone.
  static Future<List<DeliveryQuote>> getCheckoutRates({
    required String street,
    required String suburb,
    required String city,
    required String province,
    required String postalCode,
    int itemCount = 1,
    List<Map<String, dynamic>>? collectionAddresses,
    List<Map<String, dynamic>>? cartItems,
  }) async {
    final body = <String, dynamic>{
      'itemCount': itemCount,
      'deliveryAddress': {
        'street_address': street,
        'local_area':     suburb,
        'city':           city,
        'zone':           _provinceCode(province),
        'code':           postalCode,
        'country':        'ZA',
      },
    };
    if (collectionAddresses != null && collectionAddresses.isNotEmpty) {
      body['collectionAddresses'] = collectionAddresses;
    }
    if (cartItems != null && cartItems.isNotEmpty) {
      body['cartItems'] = cartItems;
    }

    final res = await _sb.functions.invoke('bobgo-checkout-rates', body: body);

    if (res.status != 200) {
      throw Exception('Could not get checkout rates (${res.status})');
    }

    final data = res.data;
    final list = (data is Map && data['rates'] is List)
        ? data['rates'] as List
        : (data is List ? data : <dynamic>[]);

    return list
        .whereType<Map<String, dynamic>>()
        .map(DeliveryQuote.fromCheckoutJson)
        .where((q) => q.price > 0)
        .toList();
  }

  // ─── Pickup points (coordinate-based discovery) ──────────────────────────

  /// Fetches Bob Go pickup locations by coordinates (coordinate-based discovery).
  ///
  /// For the checkout delivery flow, use [getCheckoutRates] instead.
  /// This method is for future map/browse functionality.
  ///
  /// [lat] + [lng] — proximity search around a point
  /// [provider]    — 'bobbox' | 'pargo' | '' (all)
  static Future<List<PickupPoint>> getPickupPoints({
    double? lat,
    double? lng,
    double? minLat,
    double? maxLat,
    double? minLng,
    double? maxLng,
    String provider = '',
    int limit = 20,
  }) async {
    final res = await _sb.functions.invoke(
      'bobgo-pickup-points',
      body: {
        if (lat != null)    'lat':     lat,
        if (lng != null)    'lng':     lng,
        if (minLat != null) 'min_lat': minLat,
        if (maxLat != null) 'max_lat': maxLat,
        if (minLng != null) 'min_lng': minLng,
        if (maxLng != null) 'max_lng': maxLng,
        if (provider.isNotEmpty) 'provider': provider,
        'limit': limit,
      },
    );

    if (res.status != 200) {
      throw Exception('Could not load Bob Go pickup points (${res.status})');
    }

    final raw = res.data;
    final list = (raw is List)
        ? raw
        : (raw is Map && raw['locations'] is List)
            ? raw['locations'] as List
            : (raw is Map && raw['pickup_points'] is List)
                ? raw['pickup_points'] as List
                : <dynamic>[];

    return list
        .whereType<Map<String, dynamic>>()
        .map(PickupPoint.fromJson)
        .toList();
  }

  /// Convenience: Bob Box lockers near a coordinate.
  static Future<List<PickupPoint>> getBobBoxLockers({required double lat, required double lng}) =>
      getPickupPoints(lat: lat, lng: lng, provider: 'bobbox');

  /// Convenience: Pargo collection points near a coordinate.
  static Future<List<PickupPoint>> getPargoPoints({required double lat, required double lng}) =>
      getPickupPoints(lat: lat, lng: lng, provider: 'pargo');

  // ─── Rates ──────────────────────────────────────────────────────────────

  /// Gets D2D delivery quotes from Bob Go.
  ///
  /// Bob Go aggregates multiple couriers (Fastway, Aramex, DPD, etc.)
  /// and returns the cheapest service per courier.
  static Future<List<DeliveryQuote>> getD2DQuote({
    required String street,
    required String suburb,
    required String city,
    required String province,
    required String postalCode,
    int itemCount = 1,
    List<Map<String, dynamic>>? collectionAddresses,
  }) async {
    final body = <String, dynamic>{
      'itemCount': itemCount,
      'deliveryAddress': {
        'street_address': street,
        'local_area':     suburb,
        'city':           city,
        'zone':           _provinceCode(province),
        'code':           postalCode,
        'country':        'ZA',
      },
    };
    if (collectionAddresses != null && collectionAddresses.isNotEmpty) {
      body['collectionAddresses'] = collectionAddresses;
    }

    final res = await _sb.functions.invoke('bobgo-rates', body: body);

    if (res.status != 200) {
      throw Exception('Could not get Bob Go D2D quote (${res.status})');
    }

    return _parseRates(res.data);
  }

  /// Gets pickup-point delivery quotes for a specific Bob Go location.
  ///
  /// [locationId] — the Bob Go numeric location id from [getPickupPoints]
  static Future<List<DeliveryQuote>> getPickupPointQuote({
    required int locationId,
    int itemCount = 1,
    List<Map<String, dynamic>>? collectionAddresses,
  }) async {
    final body = <String, dynamic>{
      'itemCount':            itemCount,
      'pickupPointLocationId': locationId,
    };
    if (collectionAddresses != null && collectionAddresses.isNotEmpty) {
      body['collectionAddresses'] = collectionAddresses;
    }

    final res = await _sb.functions.invoke('bobgo-rates', body: body);

    if (res.status != 200) {
      throw Exception('Could not get Bob Go pickup-point quote (${res.status})');
    }

    return _parseRates(res.data);
  }

  // ─── Shipment ────────────────────────────────────────────────────────────

  /// Creates a Bob Go shipment after an order is confirmed.
  ///
  /// Pass the [quote] returned by [getD2DQuote] or [getPickupPointQuote]
  /// — it carries the [bobgoProviderSlug] and [bobgoServiceLevelCode]
  /// needed to book with the right courier.
  ///
  /// Returns `{ trackingReference, waybillUrl }` or throws on error.
  ///
  /// ⚠️  Only call this after the customer has paid / order is placed.
  static Future<Map<String, String?>> createShipment({
    required String orderId,
    required String orderRef,
    required DeliveryQuote quote,
    required String recipientName,
    required String recipientPhone,
    required String recipientEmail,
    int itemCount = 1,
    // D2D
    String? street,
    String? suburb,
    String? city,
    String? province,
    String? postalCode,
    // Pickup point
    int? pickupPointLocationId,
    Map<String, dynamic>? collectionAddressOverride,
  }) async {
    if (!quote.isBobGo) {
      throw ArgumentError('createShipment called with a non-Bob Go quote');
    }

    final body = <String, dynamic>{
      'orderId':          orderId,
      'orderRef':         orderRef,
      'providerSlug':     quote.bobgoProviderSlug,
      'serviceLevelCode': quote.bobgoServiceLevelCode,
      'recipientName':    recipientName,
      'recipientPhone':   recipientPhone,
      'recipientEmail':   recipientEmail,
      'itemCount':        itemCount,
    };

    if (pickupPointLocationId != null) {
      body['pickupPointLocationId'] = pickupPointLocationId;
    } else if (street != null) {
      body['deliveryAddress'] = {
        'street_address': street,
        'local_area':     suburb ?? '',
        'city':           city ?? '',
        'zone':           _provinceCode(province ?? 'Gauteng'),
        'code':           postalCode ?? '',
        'country':        'ZA',
      };
    }

    if (collectionAddressOverride != null) {
      body['collectionAddressOverride'] = collectionAddressOverride;
    }

    final res = await _sb.functions.invoke('bobgo-shipment', body: body);

    if (res.status != 200) {
      throw Exception('Could not create Bob Go shipment (${res.status})');
    }

    final data = res.data as Map<String, dynamic>? ?? {};
    return {
      'trackingReference': data['trackingReference']?.toString(),
      'waybillUrl':        data['waybillUrl']?.toString(),
    };
  }

  // ─── Helpers ─────────────────────────────────────────────────────────────

  static List<DeliveryQuote> _parseRates(dynamic data) {
    final list = (data is List)
        ? data
        : (data is Map && data['rates'] is List)
            ? data['rates'] as List
            : <dynamic>[];

    return list
        .whereType<Map<String, dynamic>>()
        .map(DeliveryQuote.fromJson)
        .where((q) => q.price > 0)
        .toList()
      ..sort((a, b) => a.price.compareTo(b.price));
  }

  /// Maps SA province name to Bob Go zone code (same as Courier Guy).
  static String _provinceCode(String province) {
    const map = {
      'Gauteng':       'GAU',
      'Western Cape':  'WC',
      'KwaZulu-Natal': 'KZN',
      'Eastern Cape':  'EC',
      'Limpopo':       'LIM',
      'Mpumalanga':    'MP',
      'North West':    'NW',
      'Free State':    'FS',
      'Northern Cape': 'NC',
    };
    return map[province] ?? 'GAU';
  }

  /// Derives the [DeliveryType] for a Bob Go quote, based on pickup
  /// provider slug (for pickup-point quotes).
  static DeliveryType deliveryTypeFor(DeliveryQuote quote, {PickupPoint? pickupPoint}) {
    if (quote.bobgoPickupProviderSlug == 'bobbox') return DeliveryType.bobboxLocker;
    if (quote.bobgoPickupProviderSlug == 'pargo')  return DeliveryType.pargoPoint;
    if (pickupPoint?.provider_slug == 'bobbox')    return DeliveryType.bobboxLocker;
    if (pickupPoint?.provider_slug == 'pargo')     return DeliveryType.pargoPoint;
    if (quote.bobgoPickupLocationId != null)       return DeliveryType.bobboxLocker;
    return DeliveryType.door2door;
  }
}
