enum DeliveryType {
  door2door,    // Bob Go D2D
  pudo,         // Legacy (unused — kept for compatibility)
  bobboxLocker, // Bob Go Bob Box locker
  pargoPoint,   // Bob Go Pargo collection point
}

class PickupPoint {
  final String id;
  final String name;
  final String address;
  final String city;
  final String type; // 'locker' | 'counter'
  /// Bob Go only: 'bobbox' | 'pargo' — used to route the shipment
  final String? provider_slug;
  /// Bob Go only: numeric location id used in rate + shipment calls
  final int? location_id;

  const PickupPoint({
    required this.id,
    required this.name,
    required this.address,
    required this.city,
    required this.type,
    this.provider_slug,
    this.location_id,
  });

  factory PickupPoint.fromJson(Map<String, dynamic> j) {
    final parts = <String>[];
    if (j['address'] != null && j['address'].toString().isNotEmpty) parts.add(j['address'].toString());
    if (j['suburb']  != null && j['suburb'].toString().isNotEmpty)  parts.add(j['suburb'].toString());

    final locId = j['location_id'];
    return PickupPoint(
      id:            j['id']?.toString() ?? j['code']?.toString() ?? '',
      name:          j['name']?.toString() ?? '',
      address:       parts.join(', '),
      city:          j['city']?.toString() ?? '',
      type:          j['type']?.toString() ?? 'locker',
      provider_slug: j['provider_slug']?.toString(),
      location_id:   locId is int ? locId : (locId != null ? int.tryParse(locId.toString()) : null),
    );
  }

  /// Create a PickupPoint from a Bob Go checkout rate (bobgo-checkout-rates response).
  factory PickupPoint.fromCheckoutRate(DeliveryQuote quote) {
    return PickupPoint(
      id:            quote.serviceCode,
      name:          quote.pickupLocationDisplayName?.isNotEmpty == true
                       ? quote.pickupLocationDisplayName!
                       : quote.serviceName,
      address:       quote.pickupLocationAddress ?? '',
      city:          '',
      type:          quote.bobgoPickupProviderSlug == 'bobbox' ? 'locker' : 'counter',
      provider_slug: quote.bobgoPickupProviderSlug,
      location_id:   quote.bobgoPickupLocationId,
    );
  }

  String get typeLabel {
    if (provider_slug == 'bobbox') return 'Bob Box Locker';
    if (provider_slug == 'pargo')  return 'Pargo Point';
    switch (type) {
      case 'counter': return 'Counter';
      default:        return 'Locker';
    }
  }

  String get displayAddress => [address, city].where((s) => s.isNotEmpty).join(', ');
}

class DeliveryQuote {
  final String serviceCode;
  final String serviceName;
  final double price; // VAT inclusive, sum across all suppliers
  final String? deliveryDays;
  final String? dimensions; // e.g. "Medium · 35×25×15 cm · up to 0.5 kg"
  /// Per-supplier price breakdown: [{name: 'DS International', price: 142.0}, ...]
  final List<Map<String, dynamic>>? supplierBreakdown;
  /// 'courierguy' | 'bobgo' — which logistics provider issued this quote
  final String provider;
  /// Bob Go only: provider_slug used to route the shipment (e.g. 'fastway', 'aramex')
  final String? bobgoProviderSlug;
  /// Bob Go only: service_level_code used to book the shipment (e.g. 'ECO', 'OVN')
  final String? bobgoServiceLevelCode;
  /// Bob Go pickup-point only: location_id for the selected pickup point
  final int? bobgoPickupLocationId;
  /// Bob Go pickup-point only: provider slug of the pickup network ('bobbox' | 'pargo')
  final String? bobgoPickupProviderSlug;
  // ── Checkout rate fields (bobgo-checkout-rates) ───────────────────────────
  /// 'door' | 'pickup-point' — Bob Go checkout rate type (null for legacy quotes)
  final String? rateType;
  /// ISO date string: earliest estimated delivery date
  final String? minDeliveryDate;
  /// ISO date string: latest estimated delivery date
  final String? maxDeliveryDate;
  /// Distance in km from delivery address to this pickup point
  final double? pickupLocationDistance;
  /// Human-readable network name: 'Bob Box' | 'Pargo'
  final String? pickupLocationNetwork;
  /// Location display name parsed from service_name (e.g. "Checkers Stellenbosch")
  final String? pickupLocationDisplayName;
  /// Street address of the pickup point, parsed from description
  final String? pickupLocationAddress;
  /// Trading hours string parsed from description (e.g. "Mon–Fri: 9am–7pm, Sat: 9am–5pm")
  final String? pickupLocationTradingHours;

  const DeliveryQuote({
    required this.serviceCode,
    required this.serviceName,
    required this.price,
    this.deliveryDays,
    this.dimensions,
    this.supplierBreakdown,
    this.provider = 'courierguy',
    this.bobgoProviderSlug,
    this.bobgoServiceLevelCode,
    this.bobgoPickupLocationId,
    this.bobgoPickupProviderSlug,
    this.rateType,
    this.minDeliveryDate,
    this.maxDeliveryDate,
    this.pickupLocationDistance,
    this.pickupLocationNetwork,
    this.pickupLocationDisplayName,
    this.pickupLocationAddress,
    this.pickupLocationTradingHours,
  });

  /// Parses a legacy bobgo-rates response (D2D quotes).
  factory DeliveryQuote.fromJson(Map<String, dynamic> j) {
    final level = j['service_level'] as Map<String, dynamic>? ?? {};

    List<Map<String, dynamic>>? breakdown;
    final raw = j['_supplier_breakdown'];
    if (raw is List) {
      breakdown = raw.whereType<Map<String, dynamic>>().toList();
    }

    final locationId = j['pickup_point_location_id'];

    return DeliveryQuote(
      serviceCode:           level['code']?.toString() ?? j['service_level_code']?.toString() ?? '',
      serviceName:           level['name']?.toString() ?? '',
      price:                 ((j['rate'] ?? j['total'] ?? 0) as num).toDouble(),
      deliveryDays:          level['delivery_window']?.toString() ?? j['service_days']?.toString(),
      dimensions:            j['_dimensions']?.toString(),
      supplierBreakdown:     breakdown,
      provider:              j['provider']?.toString() ?? 'courierguy',
      bobgoProviderSlug:     j['bobgo_provider_slug']?.toString(),
      bobgoServiceLevelCode: j['bobgo_service_level_code']?.toString(),
      bobgoPickupLocationId: locationId is int ? locationId : (locationId != null ? int.tryParse(locationId.toString()) : null),
      bobgoPickupProviderSlug: j['pickup_provider_slug']?.toString(),
    );
  }

  /// Parses a Bob Go rates-at-checkout response item (bobgo-checkout-rates).
  /// Uses service_code as the unique identifier (rates share the same id).
  factory DeliveryQuote.fromCheckoutJson(Map<String, dynamic> j) {
    final locationId     = j['pickup_point_location_id'];
    final distanceRaw    = j['pickup_point_location_distance'];
    final totalPrice     = j['total_price'];

    return DeliveryQuote(
      // service_code is unique within a rates-at-checkout response
      serviceCode:              j['service_code']?.toString() ?? '',
      serviceName:              j['service_name']?.toString() ?? '',
      price:                    ((totalPrice ?? j['base_rate'] ?? 0) as num).toDouble(),
      deliveryDays:             null, // use min/maxDeliveryDate instead
      provider:                 'bobgo',
      bobgoProviderSlug:        j['provider_slug']?.toString(),
      bobgoServiceLevelCode:    j['service_level_code']?.toString(),
      bobgoPickupLocationId:    locationId is int ? locationId : (locationId != null ? int.tryParse(locationId.toString()) : null),
      bobgoPickupProviderSlug:  j['delivery_location_provider_slug']?.toString(),
      rateType:                 j['type']?.toString(),           // 'door' | 'pickup-point'
      minDeliveryDate:          j['min_delivery_date']?.toString(),
      maxDeliveryDate:          j['max_delivery_date']?.toString(),
      pickupLocationDistance:   distanceRaw != null ? (distanceRaw as num).toDouble() : null,
      pickupLocationNetwork:    j['location_network']?.toString(),
      pickupLocationDisplayName: j['location_display_name']?.toString(),
      pickupLocationAddress:    j['location_address']?.toString(),
      pickupLocationTradingHours: j['location_trading_hours']?.toString(),
    );
  }

  bool get isBobGo => provider == 'bobgo';
  bool get isCourierGuy => provider == 'courierguy';
  bool get isDoorRate => rateType == 'door';
  bool get isPickupRate => rateType == 'pickup-point';
}

class DeliverySelection {
  final DeliveryType type;
  final DeliveryQuote quote;
  // D2D fields
  final String? street;
  final String? suburb;
  final String? city;
  final String? province;
  final String? postalCode;
  // Pickup point
  final PickupPoint? pudoPoint;

  const DeliverySelection({
    required this.type,
    required this.quote,
    this.street,
    this.suburb,
    this.city,
    this.province,
    this.postalCode,
    this.pudoPoint,
  });

  bool get isPickupPoint =>
      type == DeliveryType.pudo ||
      type == DeliveryType.bobboxLocker ||
      type == DeliveryType.pargoPoint;

  bool get isDoor2Door =>
      type == DeliveryType.door2door;

  String get summaryLine {
    if (isPickupPoint && pudoPoint != null) {
      return '${pudoPoint!.typeLabel}: ${pudoPoint!.name}';
    }
    final parts = [street, suburb, city].where((s) => s != null && s!.isNotEmpty).toList();
    return parts.join(', ');
  }
}
