enum DeliveryType {
  door2door,    // Courier Guy or Bob Go D2D
  pudo,         // Courier Guy PUDO locker/counter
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
      id:           j['id']?.toString() ?? j['code']?.toString() ?? '',
      name:         j['name']?.toString() ?? '',
      address:      parts.join(', '),
      city:         j['city']?.toString() ?? '',
      type:         j['type']?.toString() ?? 'locker',
      provider_slug: j['provider_slug']?.toString(),
      location_id:  locId is int ? locId : (locId != null ? int.tryParse(locId.toString()) : null),
    );
  }

  String get typeLabel {
    if (provider_slug == 'bobbox') return 'Bob Box Locker';
    if (provider_slug == 'pargo')  return 'Pargo Point';
    switch (type) {
      case 'counter': return 'Kiosk';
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
  /// Bob Go only: provider_slug used to route the shipment (e.g. 'fastway', 'aramex', 'bobbox', 'pargo')
  final String? bobgoProviderSlug;
  /// Bob Go only: service_level_code used to book the shipment (e.g. 'ECO', 'OVN')
  final String? bobgoServiceLevelCode;
  /// Bob Go pickup-point only: location_id for the selected pickup point
  final int? bobgoPickupLocationId;
  /// Bob Go pickup-point only: provider slug of the pickup network ('bobbox' | 'pargo')
  final String? bobgoPickupProviderSlug;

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
  });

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

  bool get isBobGo => provider == 'bobgo';
  bool get isCourierGuy => provider == 'courierguy';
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
  // PUDO (Courier Guy) or Bob Go pickup point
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
