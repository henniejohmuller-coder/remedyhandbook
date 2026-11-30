import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/shared_widgets.dart';
import '../models/delivery_models.dart';
import '../services/bobgo_service.dart';
import '../services/courierguy_service.dart';
import '../services/supabase_service.dart';
import 'checkout_screen.dart';

class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key});

  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  // ── Provider ─────────────────────────────────────────────────────────────
  /// 'bobgo' | 'courierguy'
  String _shippingProvider = 'bobgo';

  // ── Method ───────────────────────────────────────────────────────────────
  DeliveryType _method = DeliveryType.door2door;

  // ── Address form controllers (shared between providers and tabs) ─────────
  final _streetCtrl = TextEditingController();
  final _suburbCtrl = TextEditingController();
  final _cityCtrl   = TextEditingController();
  final _postalCtrl = TextEditingController();
  String _province  = 'Gauteng';

  // ── Bob Go state ─────────────────────────────────────────────────────────
  /// Pickup filter for Bob Go: 'all' | 'locker' | 'counter'
  String _pudoType = 'all';
  List<DeliveryQuote> _checkoutRates = [];

  // ── Courier Guy state ─────────────────────────────────────────────────────
  /// Pickup filter for CG: 'locker' | 'counter'
  String _cgPudoType = 'locker';
  final _cgSearchCtrl = TextEditingController();
  List<PickupPoint> _cgPoints     = [];
  PickupPoint?       _cgSelectedPoint;
  bool               _cgSearching = false;
  String?            _cgSearchError;

  // ── Shared quote / D2D state ─────────────────────────────────────────────
  List<DeliveryQuote> _quotes      = [];
  DeliveryQuote?      _selectedQuote;
  bool                _loadingQuote = false;
  String?             _quoteError;

  int    _itemCount    = 1;
  double _discountPct  = 0;
  List<Map<String, dynamic>> _supplierAddresses = [];

  @override
  void initState() {
    super.initState();
    _loadItemCount();
    _prefillAddress();
    _loadDiscount();
    _loadSupplierAddresses();
    _streetCtrl.addListener(_invalidateRates);
    _suburbCtrl.addListener(_invalidateRates);
    _cityCtrl.addListener(_invalidateRates);
    _postalCtrl.addListener(_invalidateRates);
  }

  void _invalidateRates() {
    final hasRates = _checkoutRates.isNotEmpty || _quotes.isNotEmpty ||
        _cgPoints.isNotEmpty || _selectedQuote != null;
    if (hasRates && mounted) {
      setState(() {
        _checkoutRates    = [];
        _quotes           = [];
        _selectedQuote    = null;
        _quoteError       = null;
        _cgPoints         = [];
        _cgSelectedPoint  = null;
        _cgSearchError    = null;
      });
    }
  }

  void _resetProviderState() {
    _checkoutRates   = [];
    _quotes          = [];
    _selectedQuote   = null;
    _quoteError      = null;
    _cgPoints        = [];
    _cgSelectedPoint = null;
    _cgSearchError   = null;
    _pudoType        = 'all';
    _cgPudoType      = 'locker';
    _method          = DeliveryType.door2door;
  }

  Future<void> _loadSupplierAddresses() async {
    try {
      final cartItems = await SupabaseService.getCart();
      final supplierIds = <String>{};
      for (final item in cartItems) {
        final sid = item['products']?['supplier_id']?.toString();
        if (sid != null && sid.isNotEmpty) supplierIds.add(sid);
      }
      if (supplierIds.isEmpty) return;
      final rows = await SupabaseService.supabase
          .from('suppliers')
          .select('id, name, street_address, suburb, city, zone, code, country')
          .inFilter('id', supplierIds.toList());
      if (rows is List && rows.isNotEmpty && mounted) {
        setState(() {
          _supplierAddresses = rows.map((r) => {
            'name':           r['name']?.toString() ?? '',
            'street_address': r['street_address']?.toString() ?? '',
            'suburb':         r['suburb']?.toString() ?? '',
            'city':           r['city']?.toString() ?? '',
            'zone':           r['zone']?.toString() ?? 'GAU',
            'code':           r['code']?.toString() ?? '',
            'country':        r['country']?.toString() ?? 'ZA',
          }).toList();
        });
      }
    } catch (_) {}
  }

  Future<void> _loadDiscount() async {
    final userId = SupabaseService.supabase.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final data = await SupabaseService.supabase
          .from('profiles').select('discount_pct').eq('id', userId).single();
      if (mounted) setState(() => _discountPct = ((data['discount_pct'] ?? 0) as num).toDouble());
    } catch (_) {}
  }

  Future<void> _prefillAddress() async {
    try {
      final userId = SupabaseService.currentUser?.id;
      if (userId == null) return;
      final profile = await SupabaseService.getProfile(userId);
      if (profile == null) return;
      final addr   = profile['shipping_address'] as Map? ?? {};
      final street = addr['address1']?.toString() ?? profile['address']?.toString() ?? '';
      final suburb = addr['suburb']?.toString() ?? profile['suburb']?.toString() ?? '';
      final city   = addr['city']?.toString() ?? profile['city']?.toString() ?? '';
      final postal = addr['postal_code']?.toString() ?? profile['postal_code']?.toString() ?? '';
      final prov   = addr['province']?.toString() ?? profile['province']?.toString() ?? '';
      if (!mounted) return;
      _streetCtrl.removeListener(_invalidateRates);
      _suburbCtrl.removeListener(_invalidateRates);
      _cityCtrl.removeListener(_invalidateRates);
      _postalCtrl.removeListener(_invalidateRates);
      setState(() {
        if (street.isNotEmpty) _streetCtrl.text = street;
        if (suburb.isNotEmpty) _suburbCtrl.text = suburb;
        if (city.isNotEmpty)   _cityCtrl.text   = city;
        if (postal.isNotEmpty) _postalCtrl.text  = postal;
        if (prov.isNotEmpty && _provinces.contains(prov)) _province = prov;
      });
      _streetCtrl.addListener(_invalidateRates);
      _suburbCtrl.addListener(_invalidateRates);
      _cityCtrl.addListener(_invalidateRates);
      _postalCtrl.addListener(_invalidateRates);
    } catch (_) {}
  }

  static const _provinces = [
    'Gauteng', 'Western Cape', 'KwaZulu-Natal', 'Eastern Cape',
    'Limpopo', 'Mpumalanga', 'North West', 'Free State', 'Northern Cape',
  ];

  @override
  void dispose() {
    _streetCtrl.dispose();
    _suburbCtrl.dispose();
    _cityCtrl.dispose();
    _postalCtrl.dispose();
    _cgSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadItemCount() async {
    try {
      final items = await SupabaseService.getCart();
      final count = items.fold<int>(0, (s, i) => s + ((i['quantity'] ?? 1) as int));
      if (mounted) setState(() => _itemCount = count.clamp(1, 99));
    } catch (_) {}
  }

  // ── Bob Go filtered pickup rates ──────────────────────────────────────────
  List<DeliveryQuote> get _filteredPickupRates {
    final all = _checkoutRates.where((q) => q.isPickupRate).toList();
    if (_pudoType == 'locker')  return all.where((q) => q.bobgoPickupProviderSlug == 'bobbox').toList();
    if (_pudoType == 'counter') return all.where((q) => q.bobgoPickupProviderSlug == 'pargo').toList();
    return all;
  }

  // ── Validation ────────────────────────────────────────────────────────────
  bool _validateAddress() {
    if (_streetCtrl.text.trim().isEmpty ||
        _cityCtrl.text.trim().isEmpty   ||
        _postalCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Please fill in street address, city and postal code'),
        backgroundColor: Colors.red,
      ));
      return false;
    }
    return true;
  }

  // ── API calls — Bob Go ────────────────────────────────────────────────────
  Future<void> _getCheckoutRates() async {
    if (!_validateAddress()) return;
    setState(() { _loadingQuote = true; _quoteError = null; _checkoutRates = []; _selectedQuote = null; });
    try {
      final rates = await BobGoService.getCheckoutRates(
        street:    _streetCtrl.text.trim(),
        suburb:    _suburbCtrl.text.trim(),
        city:      _cityCtrl.text.trim(),
        province:  _province,
        postalCode: _postalCtrl.text.trim(),
        itemCount: _itemCount,
        collectionAddresses: _supplierAddresses.isNotEmpty ? _supplierAddresses : null,
      );
      if (!mounted) return;
      setState(() {
        _checkoutRates = rates;
        _loadingQuote  = false;
        final filtered = _filteredPickupRates;
        if (filtered.length == 1) _selectedQuote = filtered.first;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _quoteError = 'Could not retrieve pickup options. Please check your address and try again.'; _loadingQuote = false; });
    }
  }

  static final _fallbackQuote = DeliveryQuote(
    serviceCode: 'FLAT', serviceName: 'Standard Delivery', price: 130, deliveryDays: '3–5 business days',
  );

  Future<void> _getD2DQuote() async {
    if (!_validateAddress()) return;
    setState(() { _loadingQuote = true; _quoteError = null; _quotes = []; _selectedQuote = null; });
    try {
      final quotes = _shippingProvider == 'courierguy'
          ? await CourierGuyService.getD2DQuote(
              street:    _streetCtrl.text.trim(),
              suburb:    _suburbCtrl.text.trim(),
              city:      _cityCtrl.text.trim(),
              province:  _province,
              postalCode: _postalCtrl.text.trim(),
              itemCount: _itemCount,
              supplierAddresses: _supplierAddresses.isNotEmpty ? _supplierAddresses : null,
            )
          : await BobGoService.getD2DQuote(
              street:    _streetCtrl.text.trim(),
              suburb:    _suburbCtrl.text.trim(),
              city:      _cityCtrl.text.trim(),
              province:  _province,
              postalCode: _postalCtrl.text.trim(),
              itemCount: _itemCount,
              collectionAddresses: _supplierAddresses.isNotEmpty ? _supplierAddresses : null,
            );
      if (!mounted) return;
      if (quotes.isEmpty) {
        setState(() { _quotes = [_fallbackQuote]; _selectedQuote = _fallbackQuote; _loadingQuote = false; });
      } else {
        setState(() { _quotes = quotes; _selectedQuote = quotes.first; _loadingQuote = false; });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() { _quotes = [_fallbackQuote]; _selectedQuote = _fallbackQuote; _loadingQuote = false; });
    }
  }

  // ── API calls — Courier Guy PUDO ──────────────────────────────────────────
  Future<void> _searchCGPickupPoints() async {
    final q = _cgSearchCtrl.text.trim();
    if (q.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Enter a suburb or city to search'),
        backgroundColor: Colors.red,
      ));
      return;
    }
    setState(() { _cgSearching = true; _cgSearchError = null; _cgPoints = []; _cgSelectedPoint = null; _selectedQuote = null; });
    try {
      final points = await CourierGuyService.getPickupPoints(search: q, type: _cgPudoType);
      if (!mounted) return;
      setState(() { _cgPoints = points; _cgSearching = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _cgSearchError = 'Could not load pickup points. Please try again.'; _cgSearching = false; });
    }
  }

  Future<void> _selectCGPoint(PickupPoint point) async {
    setState(() { _cgSelectedPoint = point; _selectedQuote = null; _loadingQuote = true; _quoteError = null; });
    try {
      final quotes = await CourierGuyService.getPudoQuote(
        pudoPointId: point.id,
        itemCount: _itemCount,
        supplierAddresses: _supplierAddresses.isNotEmpty ? _supplierAddresses : null,
      );
      if (!mounted) return;
      final q = quotes.isNotEmpty ? quotes.first : _fallbackQuote;
      setState(() { _selectedQuote = q; _loadingQuote = false; });
    } catch (_) {
      if (!mounted) return;
      setState(() { _selectedQuote = _fallbackQuote; _loadingQuote = false; });
    }
  }

  // ── Confirm ───────────────────────────────────────────────────────────────
  void _confirm() {
    if (_selectedQuote == null) return;

    DeliverySelection selection;

    if (_method == DeliveryType.door2door) {
      selection = DeliverySelection(
        type:       DeliveryType.door2door,
        quote:      _selectedQuote!,
        street:     _streetCtrl.text.trim(),
        suburb:     _suburbCtrl.text.trim(),
        city:       _cityCtrl.text.trim(),
        province:   _province,
        postalCode: _postalCtrl.text.trim(),
      );
    } else if (_shippingProvider == 'courierguy') {
      selection = DeliverySelection(
        type:      DeliveryType.pudo,
        quote:     _selectedQuote!,
        pudoPoint: _cgSelectedPoint,
      );
    } else {
      final point = _selectedQuote!.bobgoPickupLocationId != null
          ? PickupPoint.fromCheckoutRate(_selectedQuote!)
          : null;
      final deliveryType = BobGoService.deliveryTypeFor(_selectedQuote!, pickupPoint: point);
      selection = DeliverySelection(
        type:      deliveryType,
        quote:     _selectedQuote!,
        pudoPoint: point,
      );
    }

    Navigator.push(context, MaterialPageRoute(
      builder: (_) => CheckoutScreen(deliverySelection: selection),
    ));
  }

  // ── Build ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isCG    = _shippingProvider == 'courierguy';
    final isD2D   = _method == DeliveryType.door2door;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              YellowAppBar(title: 'Delivery', subtitle: 'Choose how to receive your order', showBack: true),
              if (_discountPct > 0)
                Positioned.fill(
                  child: Align(
                    alignment: const Alignment(0.3, 0.0),
                    child: Transform.rotate(
                      angle: -0.52,
                      child: _DiscountStamp(pct: _discountPct),
                    ),
                  ),
                ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                // ── Provider selector ────────────────────────────────────
                _sectionLabel('Shipping provider'),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: _ProviderCard(
                      value:    'courierguy',
                      selected: isCG,
                      title:    'The Courier Guy',
                      sub:      'Door & PUDO',
                      icon:     Icons.local_shipping_outlined,
                      onTap: () => setState(() { _resetProviderState(); _shippingProvider = 'courierguy'; }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ProviderCard(
                      value:    'bobgo',
                      selected: !isCG,
                      title:    'Bob Go',
                      sub:      'Locker & Pargo',
                      icon:     Icons.inventory_2_outlined,
                      onTap: () => setState(() { _resetProviderState(); _shippingProvider = 'bobgo'; }),
                    ),
                  ),
                ]),

                const SizedBox(height: 20),

                // ── Method selector ──────────────────────────────────────
                _MethodCard(
                  icon: Icons.home_outlined,
                  label: 'To my door',
                  sub: 'Standard delivery',
                  selected: isD2D,
                  onTap: () => setState(() {
                    _method = DeliveryType.door2door;
                    _quotes = []; _selectedQuote = null; _quoteError = null; _checkoutRates = [];
                    _cgPoints = []; _cgSelectedPoint = null;
                  }),
                ),
                const SizedBox(height: 10),
                _MethodCard(
                  icon: Icons.inventory_2_outlined,
                  label: 'Pickup Point',
                  sub: isCG ? 'PUDO Locker or Counter' : 'Locker, counter or Pargo',
                  selected: !isD2D,
                  onTap: () => setState(() {
                    _method = DeliveryType.pudo;
                    _quotes = []; _selectedQuote = null; _quoteError = null; _checkoutRates = [];
                  }),
                ),

                const SizedBox(height: 20),

                // ── Address fields ───────────────────────────────────────
                _sectionLabel('Delivery address'),
                const SizedBox(height: 10),
                _field('Street address', _streetCtrl, hint: '12 Main Street'),
                const SizedBox(height: 10),
                _field('Suburb', _suburbCtrl, hint: 'Sandton'),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _field('City', _cityCtrl, hint: 'Johannesburg')),
                  const SizedBox(width: 10),
                  Expanded(child: _field('Postal code', _postalCtrl, hint: '2196', keyboard: TextInputType.number)),
                ]),
                const SizedBox(height: 10),
                _ProvinceDropdown(
                  value: _province,
                  onChanged: (v) => setState(() {
                    _province = v!;
                    _quotes = []; _checkoutRates = []; _selectedQuote = null;
                    _cgPoints = []; _cgSelectedPoint = null;
                  }),
                ),

                const SizedBox(height: 16),

                // ── Method-specific content ──────────────────────────────
                if (isD2D) ...[
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: _loadingQuote
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.dark))
                          : const Icon(Icons.local_shipping_outlined, size: 18),
                      label: Text(_loadingQuote ? 'Getting quote…' : 'Get delivery quote',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      onPressed: _loadingQuote ? null : _getD2DQuote,
                      style: _primaryButtonStyle,
                    ),
                  ),
                  if (_quoteError != null) ...[
                    const SizedBox(height: 16),
                    _ErrorBanner(_quoteError!),
                  ],
                  if (_quotes.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    _sectionLabel('Delivery options'),
                    const SizedBox(height: 10),
                    ..._quotes.map((q) => _QuoteTile(
                      quote: q,
                      selected: _selectedQuote?.serviceCode == q.serviceCode,
                      onTap: () => setState(() => _selectedQuote = q),
                    )),
                  ],
                ] else if (isCG) ...[
                  // ── Courier Guy PUDO pickup ──────────────────────────
                  _sectionLabel('Type'),
                  const SizedBox(height: 8),
                  Row(children: [
                    _TypeChip(label: 'Locker',  value: 'locker',  group: _cgPudoType, onTap: (v) => setState(() { _cgPudoType = v; _cgPoints = []; _cgSelectedPoint = null; _selectedQuote = null; })),
                    const SizedBox(width: 8),
                    _TypeChip(label: 'Counter', value: 'counter', group: _cgPudoType, onTap: (v) => setState(() { _cgPudoType = v; _cgPoints = []; _cgSelectedPoint = null; _selectedQuote = null; })),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: TextField(
                          controller: _cgSearchCtrl,
                          style: const TextStyle(fontSize: 13),
                          decoration: _inputDecoration('Search by suburb or city', prefixIcon: Icons.search),
                          onSubmitted: (_) => _searchCGPickupPoints(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      width: 44,
                      child: ElevatedButton(
                        onPressed: _cgSearching ? null : _searchCGPickupPoints,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: EdgeInsets.zero, elevation: 0,
                        ),
                        child: _cgSearching
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.dark))
                            : const Icon(Icons.search, color: AppColors.dark, size: 20),
                      ),
                    ),
                  ]),
                  if (_cgSearchError != null) ...[
                    const SizedBox(height: 10),
                    _ErrorBanner(_cgSearchError!),
                  ],
                  ..._buildCGPickupSection(),
                ] else ...[
                  // ── Bob Go pickup ────────────────────────────────────
                  _sectionLabel('Type'),
                  const SizedBox(height: 8),
                  Row(children: [
                    _TypeChip(label: 'All',     value: 'all',     group: _pudoType, onTap: (v) => setState(() { _pudoType = v; _selectedQuote = null; })),
                    const SizedBox(width: 8),
                    _TypeChip(label: 'Locker',  value: 'locker',  group: _pudoType, onTap: (v) => setState(() { _pudoType = v; _selectedQuote = null; })),
                    const SizedBox(width: 8),
                    _TypeChip(label: 'Counter', value: 'counter', group: _pudoType, onTap: (v) => setState(() { _pudoType = v; _selectedQuote = null; })),
                  ]),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: _loadingQuote
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.dark))
                          : const Icon(Icons.search, size: 18),
                      label: Text(_loadingQuote ? 'Finding options…' : 'Find pickup options near this address',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      onPressed: _loadingQuote ? null : _getCheckoutRates,
                      style: _primaryButtonStyle,
                    ),
                  ),
                  if (_quoteError != null) ...[
                    const SizedBox(height: 10),
                    _ErrorBanner(_quoteError!),
                  ],
                  ..._buildPickupSection(),
                ],

                const SizedBox(height: 24),
              ]),
            ),
          ),

          // ── Bottom bar ───────────────────────────────────────────────────
          if (_selectedQuote != null)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.07), blurRadius: 8, offset: const Offset(0, -2))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        _cgSelectedPoint?.name.isNotEmpty == true
                            ? _cgSelectedPoint!.name
                            : (_selectedQuote!.pickupLocationDisplayName?.isNotEmpty == true
                                ? _selectedQuote!.pickupLocationDisplayName!
                                : _selectedQuote!.serviceName),
                        style: AppTextStyles.heading3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (_selectedQuote!.minDeliveryDate != null)
                        Text(_formatDateRange(_selectedQuote!.minDeliveryDate, _selectedQuote!.maxDeliveryDate),
                            style: AppTextStyles.caption)
                      else if (_selectedQuote!.deliveryDays != null)
                        Text(_selectedQuote!.deliveryDays!, style: AppTextStyles.caption),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Text('R${_selectedQuote!.price.toStringAsFixed(2)}', style: AppTextStyles.heading2),
                ]),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _confirm,
                    style: _primaryButtonStyle,
                    child: const Text('Confirm & Continue to Checkout',
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  ),
                ),
              ]),
            ),
        ]),
      ),
    );
  }

  // ── Bob Go pickup section ─────────────────────────────────────────────────
  List<Widget> _buildPickupSection() {
    if (_checkoutRates.isEmpty) return [];
    final filtered = _filteredPickupRates;
    if (filtered.isEmpty) {
      final typeLabel = _pudoType == 'locker' ? 'locker' : _pudoType == 'counter' ? 'counter' : 'pickup';
      return [
        const SizedBox(height: 14),
        _EmptyState('No $typeLabel options available for this address. Try a different filter or address.'),
      ];
    }
    return [
      const SizedBox(height: 16),
      _sectionLabel('${filtered.length} pickup option${filtered.length == 1 ? '' : 's'} near your address'),
      const SizedBox(height: 8),
      ...filtered.map((q) => _CheckoutPickupTile(
        quote: q,
        selected: _selectedQuote?.serviceCode == q.serviceCode,
        onTap: () => setState(() => _selectedQuote = q),
      )),
    ];
  }

  // ── Courier Guy PUDO section ──────────────────────────────────────────────
  List<Widget> _buildCGPickupSection() {
    if (_cgPoints.isEmpty) return [];
    return [
      const SizedBox(height: 16),
      _sectionLabel('${_cgPoints.length} ${_cgPudoType == 'locker' ? 'locker' : 'counter'}${_cgPoints.length == 1 ? '' : 's'} found'),
      const SizedBox(height: 8),
      ..._cgPoints.map((p) {
        final isSelected = _cgSelectedPoint?.id == p.id;
        return GestureDetector(
          onTap: () => _selectCGPoint(p),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isSelected ? AppColors.lightYellow : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isSelected ? AppColors.primary : Colors.grey.shade200, width: isSelected ? 1.5 : 1),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)],
            ),
            child: Row(children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: Colors.indigo.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
                child: Icon(_cgPudoType == 'locker' ? Icons.lock_outline : Icons.storefront_outlined,
                    size: 18, color: Colors.indigo),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.name, style: AppTextStyles.heading3, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(p.displayAddress, style: AppTextStyles.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
              if (isSelected && _loadingQuote)
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              else if (isSelected && _selectedQuote != null)
                Text('R${_selectedQuote!.price.toStringAsFixed(2)}', style: AppTextStyles.heading3)
              else
                Icon(isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: isSelected ? AppColors.dark : AppColors.textSecondary, size: 20),
            ]),
          ),
        );
      }),
    ];
  }

  // ── Helpers ───────────────────────────────────────────────────────────────
  Widget _sectionLabel(String text) => Text(text, style: AppTextStyles.heading3);

  Widget _field(String label, TextEditingController ctrl, {String? hint, TextInputType keyboard = TextInputType.text}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.dark)),
      const SizedBox(height: 6),
      SizedBox(
        height: 44,
        child: TextField(
          controller: ctrl,
          keyboardType: keyboard,
          style: const TextStyle(fontSize: 13),
          decoration: _inputDecoration(hint ?? label),
        ),
      ),
    ]);
  }

  InputDecoration _inputDecoration(String hint, {IconData? prefixIcon}) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: AppColors.textSecondary.withOpacity(0.7), fontSize: 13),
    prefixIcon: prefixIcon != null ? Icon(prefixIcon, size: 20, color: AppColors.textSecondary) : null,
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
  );

  static final _primaryButtonStyle = ElevatedButton.styleFrom(
    backgroundColor: AppColors.primary, foregroundColor: AppColors.dark,
    minimumSize: const Size(double.infinity, 44),
    padding: const EdgeInsets.symmetric(vertical: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    elevation: 0,
  );
}

/// Formats a date range from ISO date strings.
String _formatDateRange(String? minDate, String? maxDate) {
  if (minDate == null) return '';
  try {
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    final min = DateTime.parse(minDate);
    if (maxDate != null && maxDate != minDate) {
      final max = DateTime.parse(maxDate);
      if (min.month == max.month) return 'Est. ${min.day}–${max.day} ${months[min.month - 1]}';
      return 'Est. ${min.day} ${months[min.month - 1]} – ${max.day} ${months[max.month - 1]}';
    }
    return 'Est. ${min.day} ${months[min.month - 1]}';
  } catch (_) { return ''; }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _ProviderCard extends StatelessWidget {
  final String value, title, sub;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _ProviderCard({required this.value, required this.title, required this.sub, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? AppColors.primary : Colors.grey.shade300, width: selected ? 1.5 : 1),
          boxShadow: selected ? [] : [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)],
        ),
        child: Row(children: [
          Icon(icon, size: 18, color: AppColors.dark),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.dark)),
              Text(sub, style: TextStyle(fontSize: 11, color: AppColors.dark.withOpacity(0.65))),
            ]),
          ),
          if (selected) const Icon(Icons.check_circle, size: 16, color: AppColors.dark),
        ]),
      ),
    );
  }
}

class _MethodCard extends StatelessWidget {
  final IconData icon;
  final String label, sub;
  final bool selected;
  final VoidCallback onTap;
  const _MethodCard({required this.icon, required this.label, required this.sub, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? AppColors.primary : Colors.grey.shade300, width: selected ? 1.5 : 1),
          boxShadow: selected ? [] : [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)],
        ),
        child: Row(children: [
          Icon(icon, size: 20, color: AppColors.dark),
          const SizedBox(width: 10),
          Expanded(
            child: Text('$label  ·  $sub',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.dark)),
          ),
          if (selected) const Icon(Icons.check_circle_outline, size: 18, color: AppColors.dark),
        ]),
      ),
    );
  }
}

class _TypeChip extends StatelessWidget {
  final String label, value, group;
  final ValueChanged<String> onTap;
  const _TypeChip({required this.label, required this.value, required this.group, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final sel = value == group;
    return GestureDetector(
      onTap: () => onTap(value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: sel ? AppColors.primary : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: sel ? AppColors.primary : Colors.grey.shade300),
        ),
        child: Text(label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: sel ? AppColors.dark : AppColors.textSecondary)),
      ),
    );
  }
}

class _CheckoutPickupTile extends StatelessWidget {
  final DeliveryQuote quote;
  final bool selected;
  final VoidCallback onTap;
  const _CheckoutPickupTile({required this.quote, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isLocker     = quote.bobgoPickupProviderSlug == 'bobbox';
    final networkColor = isLocker ? Colors.blue : Colors.deepOrange;
    final networkIcon  = isLocker ? Icons.inventory_2_outlined : Icons.storefront_outlined;
    final displayName  = quote.pickupLocationDisplayName?.isNotEmpty == true ? quote.pickupLocationDisplayName! : quote.serviceName;
    final networkName  = quote.pickupLocationNetwork?.isNotEmpty == true ? quote.pickupLocationNetwork! : (isLocker ? 'Bob Box' : 'Pargo');
    final distanceStr  = quote.pickupLocationDistance != null ? '${quote.pickupLocationDistance!.toStringAsFixed(1)} km away' : null;
    final dateStr      = _formatDateRange(quote.minDeliveryDate, quote.maxDeliveryDate);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.lightYellow : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? AppColors.primary : Colors.grey.shade200, width: selected ? 1.5 : 1),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 40, height: 40,
              decoration: BoxDecoration(color: networkColor.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
              child: Icon(networkIcon, size: 22, color: networkColor),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(displayName, style: AppTextStyles.heading3, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Row(children: [
                  _NetworkBadge(networkName, color: networkColor),
                  if (distanceStr != null) ...[const SizedBox(width: 6), Text(distanceStr, style: AppTextStyles.caption)],
                ]),
                if (quote.pickupLocationAddress?.isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  Text(quote.pickupLocationAddress!, style: AppTextStyles.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
                ],
                if (quote.pickupLocationTradingHours?.isNotEmpty == true) ...[
                  const SizedBox(height: 3),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.access_time, size: 12, color: AppColors.textSecondary)),
                    const SizedBox(width: 4),
                    Expanded(child: Text(quote.pickupLocationTradingHours!,
                        style: const TextStyle(fontSize: 11, color: AppColors.textSecondary), maxLines: 3, overflow: TextOverflow.ellipsis)),
                  ]),
                ],
                if (dateStr.isNotEmpty) ...[const SizedBox(height: 2), Text(dateStr, style: AppTextStyles.caption)],
              ]),
            ),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('R${quote.price.toStringAsFixed(2)}', style: AppTextStyles.heading3),
              const SizedBox(height: 6),
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: selected ? AppColors.dark : AppColors.textSecondary, size: 20),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _NetworkBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _NetworkBadge(this.label, {required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
    );
  }
}

class _QuoteTile extends StatelessWidget {
  final DeliveryQuote quote;
  final bool selected;
  final VoidCallback onTap;
  const _QuoteTile({required this.quote, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? AppColors.lightYellow : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? AppColors.primary : Colors.grey.shade200, width: selected ? 1.5 : 1),
        ),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(quote.serviceName, style: AppTextStyles.heading3),
            if (quote.dimensions != null) ...[
              const SizedBox(height: 2),
              Text(quote.dimensions!, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary, fontWeight: FontWeight.w500)),
            ] else if (quote.deliveryDays != null)
              Text(quote.deliveryDays!, style: AppTextStyles.caption),
          ])),
          Text('R${quote.price.toStringAsFixed(2)}', style: AppTextStyles.heading3),
          const SizedBox(width: 8),
          Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              color: selected ? AppColors.dark : AppColors.textSecondary, size: 20),
        ]),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String message;
  const _EmptyState(this.message);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(children: [
        Icon(Icons.info_outline, color: AppColors.textSecondary, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary))),
      ]),
    );
  }
}

class _ProvinceDropdown extends StatelessWidget {
  final String value;
  final ValueChanged<String?> onChanged;
  const _ProvinceDropdown({required this.value, required this.onChanged});

  static const _provinces = [
    'Gauteng', 'Western Cape', 'KwaZulu-Natal', 'Eastern Cape',
    'Limpopo', 'Mpumalanga', 'North West', 'Free State', 'Northern Cape',
  ];

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Province', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.dark)),
      const SizedBox(height: 6),
      DropdownButtonFormField<String>(
        value: value,
        onChanged: onChanged,
        decoration: InputDecoration(
          filled: true, fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
        ),
        style: const TextStyle(fontSize: 13, color: AppColors.dark),
        items: _provinces.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
      ),
    ]);
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;
  const _ErrorBanner(this.message);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFFFEBEE), borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        const Icon(Icons.error_outline, color: Colors.red, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: const TextStyle(fontSize: 12, color: Colors.red))),
      ]),
    );
  }
}

class _DiscountStamp extends StatelessWidget {
  final double pct;
  const _DiscountStamp({required this.pct});

  @override
  Widget build(BuildContext context) {
    final label = pct % 1 == 0 ? '${pct.toInt()}%' : '$pct%';
    return Opacity(
      opacity: 0.88,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFB71C1C), width: 2),
          borderRadius: BorderRadius.circular(3),
          color: Colors.transparent,
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('12 MONTH', style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: Color(0xFFB71C1C), letterSpacing: 1.0, height: 1.2)),
          Text('$label DISCOUNT', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFFB71C1C), letterSpacing: 0.8, height: 1.2)),
        ]),
      ),
    );
  }
}
