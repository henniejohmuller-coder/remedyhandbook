import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../theme/app_theme.dart';
import '../widgets/shared_widgets.dart';
import '../services/supabase_service.dart';
import '../services/courierguy_service.dart';
import '../services/bobgo_service.dart';
import '../models/delivery_models.dart';
import 'order_confirmation_screen.dart';
import 'payfast_screen.dart';
import 'cart_screen.dart';

class CheckoutScreen extends StatefulWidget {
  final DeliverySelection? deliverySelection;
  const CheckoutScreen({super.key, this.deliverySelection});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _paying  = false;
  String? _savedToken;
  String? _savedTokenBackup;
  bool _oneclickChecked = false;
  double _discountPct  = 0;
  int?   _enrollmentId;

  final _nameController    = TextEditingController();
  final _emailController   = TextEditingController();
  final _phoneController   = TextEditingController();
  final _addressController  = TextEditingController();
  final _cityController     = TextEditingController();
  final _postalController   = TextEditingController();
  final _provinceController = TextEditingController();
  final _specialController  = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadCart();
    _loadSavedToken();
    _loadDiscount();
    _prefillProfile();
    _applyDeliverySelection();
  }

  void _applyDeliverySelection() {
    final sel = widget.deliverySelection;
    if (sel == null) return;
    if (sel.isDoor2Door) {
      _addressController.text  = [sel.street, sel.suburb].where((s) => s != null && s!.isNotEmpty).join(', ');
      _cityController.text     = sel.city ?? '';
      _postalController.text   = sel.postalCode ?? '';
      _provinceController.text = sel.province ?? '';
    } else if (sel.isPickupPoint && sel.pudoPoint != null) {
      // Any pickup point (CG PUDO, Bob Box locker, Pargo): pre-fill with point details
      _addressController.text  = sel.pudoPoint!.name;
      _cityController.text     = sel.pudoPoint!.city;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _addressController.dispose();
    _cityController.dispose();
    _postalController.dispose();
    _provinceController.dispose();
    _specialController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedToken() async {
    try {
      final userId = SupabaseService.supabase.auth.currentUser?.id;
      if (userId == null) return;
      final data = await SupabaseService.supabase
          .from('profiles').select('payfast_token,payfast_token_status,payfast_oneclick_enabled,payfast_oneclick_asked_at')
          .eq('id', userId).single();
      final hasToken = data['payfast_token'] != null && data['payfast_token_status'] == 'active';
      final oneclickEnabled = data['payfast_oneclick_enabled'] == true;
      if (hasToken) {
        setState(() => _savedTokenBackup = data['payfast_token']);
        if (oneclickEnabled) {
          setState(() { _savedToken = data['payfast_token']; _oneclickChecked = true; });
        } else if (mounted) {
          // Has token but one-click disabled - ask user
          final enable = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: AppColors.dark,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Text('One-click payments?',
                  style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
              content: const Text('Enable one-click payments? Your saved card will be charged automatically on future orders.',
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('No thanks', style: TextStyle(color: Colors.white54))),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary, foregroundColor: AppColors.dark),
                  child: const Text('Yes, enable')),
              ],
            ),
          );
          if (enable == true) {
            await SupabaseService.supabase.from('profiles')
                .update({'payfast_oneclick_enabled': true})
                .eq('id', userId);
            setState(() { _oneclickChecked = true; _savedToken = _savedTokenBackup; });
          }
          await SupabaseService.supabase.from('profiles')
              .update({'payfast_oneclick_asked_at': DateTime.now().toIso8601String()})
              .eq('id', userId);
        }
      } else if (mounted) {
        // New user - no token yet, ask if they want one-click
        final enable = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.dark,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('One-click payments?',
                style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
            content: const Text('Enable one-click payments after this payment? Your card will be saved for instant future payments.',
                style: TextStyle(color: Colors.white70, fontSize: 13)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('No thanks', style: TextStyle(color: Colors.white54))),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary, foregroundColor: AppColors.dark),
                child: const Text('Yes, enable')),
            ],
          ),
        );
        if (enable == true) setState(() => _oneclickChecked = true);
        await SupabaseService.supabase.from('profiles')
            .update({'payfast_oneclick_asked_at': DateTime.now().toIso8601String()})
            .eq('id', userId);
      }
    } catch (_) {}
  }

  Future<void> _loadDiscount() async {
    final userId = SupabaseService.supabase.auth.currentUser?.id;
    if (userId == null) return;
    final data = await SupabaseService.supabase
        .from('profiles')
        .select('enrollment_id, discount_pct')
        .eq('id', userId)
        .single();
    if (mounted) {
      setState(() {
        _enrollmentId = data['enrollment_id'] as int?;
        _discountPct  = ((data['discount_pct'] ?? 0) as num).toDouble();
      });
    }
  }

  Future<void> _loadCart() async {
    final items = await SupabaseService.getCart();
    setState(() { _items = items; _loading = false; });
  }

  Future<void> _prefillProfile() async {
    try {
      final userId = SupabaseService.currentUser?.id;
      if (userId == null) return;
      final profile = await SupabaseService.getProfile(userId);
      // Try shipping_address first, fallback to flat profile fields
      final addr = profile?['shipping_address'] as Map? ?? {};
      setState(() {
        _nameController.text     = addr['full_name']   ?? profile?['full_name'] ?? '';
        _emailController.text    = SupabaseService.currentUser?.email ?? '';
        _phoneController.text    = addr['phone']       ?? profile?['phone'] ?? '';
        _addressController.text  = addr['address1']            ?? profile?['address'] ?? '';
        _cityController.text     = addr['city']                 ?? profile?['city'] ?? '';
        _postalController.text   = addr['postal_code']          ?? '';
        _provinceController.text = addr['province']             ?? '';
        _specialController.text  = addr['special_instructions'] ?? '';
      });
    } catch (_) {}
  }

  double get subtotal => _items.fold(0, (s, i) {
    final product = i['products'];
    if (product == null) return s;
    final price = ((product['price'] ?? 0) as num).toDouble();
    final qty   = (i['quantity'] ?? 1) as int;
    return s + price * qty;
  });
  double get discountAmount => _discountPct > 0 ? subtotal * _discountPct / 100 : 0;
  double get discountedSubtotal => subtotal - discountAmount;
  double get shipping => widget.deliverySelection?.quote.price ?? 130;
  double get total    => discountedSubtotal + shipping;

  /// Creates a waybill/shipment after order placement.
  /// Routes to Bob Go or Courier Guy based on the selected quote.
  /// Silently logs on failure — order already exists, so we don't block the user.
  Future<void> _createWaybill(String orderId, String orderRef) async {
    final sel = widget.deliverySelection;
    if (sel == null || sel.quote.serviceCode == 'FLAT') return; // flat-rate fallback, no waybill

    final itemCount = _items.fold<int>(0, (s, i) => s + ((i['quantity'] ?? 1) as int)).clamp(1, 99);
    final recipientName  = _nameController.text.trim();
    final recipientPhone = _phoneController.text.trim();
    final recipientEmail = _emailController.text.trim();

    try {
      Map<String, String?> result;
      String deliveryTypeStr;

      if (sel.quote.isBobGo) {
        // ── Bob Go shipment ──────────────────────────────────────────────
        result = await BobGoService.createShipment(
          orderId:              orderId,
          orderRef:             orderRef,
          quote:                sel.quote,
          recipientName:        recipientName,
          recipientPhone:       recipientPhone,
          recipientEmail:       recipientEmail,
          itemCount:            itemCount,
          pickupPointLocationId: sel.isPickupPoint ? sel.pudoPoint?.location_id : null,
          street:               sel.street,
          suburb:               sel.suburb,
          city:                 sel.city,
          province:             sel.province,
          postalCode:           sel.postalCode,
        );
        deliveryTypeStr = sel.isPickupPoint ? 'pickup_point' : 'door2door';
      } else {
        // ── Courier Guy waybill ──────────────────────────────────────────
        result = await CourierGuyService.createWaybill(
          orderId:        orderId,
          serviceCode:    sel.quote.serviceCode,
          recipientName:  recipientName,
          recipientPhone: recipientPhone,
          recipientEmail: recipientEmail,
          orderRef:       orderRef,
          itemCount:      itemCount,
          pudoPointId:    sel.type == DeliveryType.pudo ? sel.pudoPoint?.id : null,
          street:         sel.street,
          suburb:         sel.suburb,
          city:           sel.city,
          province:       sel.province,
          postalCode:     sel.postalCode,
        );
        deliveryTypeStr = sel.type == DeliveryType.pudo ? 'pudo' : 'door2door';
      }

      // Persist waybill & tracking on the order row
      final updates = <String, dynamic>{
        'waybill_number':  result['waybillNumber'] ?? result['waybillUrl'],
        'tracking_number': result['trackingNumber'] ?? result['trackingReference'],
        'delivery_type':   deliveryTypeStr,
        'courier_service': sel.quote.serviceName,
        'courier_provider': sel.quote.provider,
      };

      if (sel.isPickupPoint && sel.pudoPoint != null) {
        updates['pudo_point_id']   = sel.pudoPoint!.id;
        updates['pudo_point_name'] = sel.pudoPoint!.name;
      } else {
        updates['delivery_address'] = {
          'street':     sel.street,
          'suburb':     sel.suburb,
          'city':       sel.city,
          'province':   sel.province,
          'postalCode': sel.postalCode,
        };
      }

      await SupabaseService.supabase.from('orders').update(updates).eq('id', orderId);
    } catch (e) {
      // Non-fatal: order is confirmed, waybill can be created manually
      debugPrint('Waybill/shipment creation failed (non-fatal): $e');
    }
  }

  Future<void> _payWithToken() async {
    if (_nameController.text.isEmpty || _addressController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill in all required fields'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _paying = true);
    try {
      final orderResult = await SupabaseService.placeOrder(
        deliveryDetails: {
          'full_name':   _nameController.text.trim(),
          'email':       _emailController.text.trim(),
          'phone':       _phoneController.text.trim(),
          'address':     _addressController.text.trim(),
          'city':        _cityController.text.trim(),
          'postal_code': _postalController.text.trim(),
          'country':     'South Africa',
        },
        cartItems: _items, subtotal: subtotal, shipping: shipping, total: total,
      );
      final orderId  = orderResult['id']?.toString() ?? '';
      final orderRef = orderResult['order_number']?.toString() ?? orderId;
      // Fire waybill creation (non-fatal)
      await _createWaybill(orderId, orderRef);
      await SupabaseService.supabase.rpc('process_token_payment', params: {
        'p_token': _savedToken,
        'p_amount': (total * 100).round(),
        'p_item_name': 'Remedy Handbook Order',
        'p_order_id': orderId,
      });
      // If user opted in to one-click, save preference after payment
      if (_oneclickChecked) {
        final userId = SupabaseService.supabase.auth.currentUser?.id;
        if (userId != null) {
          await SupabaseService.supabase.from('profiles')
              .update({'payfast_oneclick_enabled': true})
              .eq('id', userId);
        }
      }
      CartBadge.update(0);
      CartScreen.reload();
      setState(() => _paying = false);
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        Navigator.push(context, MaterialPageRoute(builder: (_) => const OrderConfirmationScreen()));
      }
    } catch (e) {
      setState(() => _paying = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Payment failed: ' + e.toString()), backgroundColor: Colors.red));
    }
  }

  Future<void> _pay() async {
    if (_nameController.text.isEmpty || _addressController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill in all required fields'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _paying = true);
    try {
      final orderResult = await SupabaseService.placeOrder(
        deliveryDetails: {
          'full_name':   _nameController.text.trim(),
          'email':       _emailController.text.trim(),
          'phone':       _phoneController.text.trim(),
          'address':     _addressController.text.trim(),
          'city':        _cityController.text.trim(),
          'postal_code': _postalController.text.trim(),
          'country':     'South Africa',
        },
        cartItems: _items,
        subtotal: subtotal,
        shipping: shipping,
        total: total,
      );
      final orderId2  = orderResult['id']?.toString() ?? '';
      final orderRef2 = orderResult['order_number']?.toString() ?? orderId2;
      // Fire waybill creation (non-fatal)
      await _createWaybill(orderId2, orderRef2);
      setState(() => _paying = false);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => PayFastScreen(
          productName: 'Remedy Handbook Order',
          amount: total,
          orderId: orderResult['id']?.toString() ?? '',
        ),
      ));
      if (mounted) {
        if (kIsWeb) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Complete payment in browser. Return here after payment.'),
              backgroundColor: AppColors.dark, duration: Duration(seconds: 8)));
        } else {
          Navigator.of(context).popUntil((route) => route.isFirst);
          Navigator.push(context, MaterialPageRoute(builder: (_) => const OrderConfirmationScreen()));
        }
      }
    } catch (e) {
      setState(() => _paying = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Order failed: ' + e.toString()), backgroundColor: Colors.red));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                YellowAppBar(title: 'Checkout', subtitle: 'Almost there!', showBack: true),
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
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

                        // Delivery summary (from delivery screen)
                        if (widget.deliverySelection != null) ...[
                          _DeliverySummaryCard(selection: widget.deliverySelection!),
                          const SizedBox(height: 16),
                        ],

                        // Contact & address details
                        const SectionLabel('DELIVERY DETAILS'),
                        _inputField('Full name *', _nameController, 'e.g. Maria Smit'),
                        const SizedBox(height: 10),
                        _inputField('Email *', _emailController, 'e.g. maria@email.com'),
                        const SizedBox(height: 10),
                        _inputField('Phone *', _phoneController, 'e.g. +27 82 123 4567'),
                        const SizedBox(height: 10),
                        _inputField('Address *', _addressController, 'e.g. 12 Rose Street'),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(child: _inputField('City', _cityController, 'Cape Town')),
                          const SizedBox(width: 10),
                          Expanded(child: _inputField('Province', _provinceController, 'Western Cape')),
                        ]),
                        const SizedBox(height: 10),
                        Row(children: [
                          Expanded(child: _inputField('Postal code', _postalController, '8001')),
                          const SizedBox(width: 10),
                          Expanded(child: _inputField('Country', TextEditingController(text: 'South Africa'), 'South Africa')),
                        ]),
                        const SizedBox(height: 10),
                        _inputField('Special instructions', _specialController, 'e.g. Leave at gate', maxLines: 2),
                        const SizedBox(height: 16),

                        // Cart items
                        const SectionLabel('ORDER ITEMS'),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10),
                              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6)]),
                          child: Column(children: [
                            ..._items.map((item) {
                              final product = (item['products'] as Map?)?.cast<String, dynamic>() ?? {};
                              final name    = (product['name'] ?? '').toString();
                              final price   = ((product['price'] ?? 0) as num).toDouble();
                              final qty     = (item['quantity'] ?? 1) as int;
                              if (name.isEmpty) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                  Expanded(child: Text('$name x$qty', style: AppTextStyles.body, overflow: TextOverflow.ellipsis)),
                                  Text('R${(price * qty).toInt()}', style: AppTextStyles.body),
                                ]),
                              );
                            }),
                          ]),
                        ),
                        const SizedBox(height: 12),

                        // Totals
                        const SectionLabel('ORDER SUMMARY'),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10),
                              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6)]),
                          child: Column(children: [
                            // Subtotal
                            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                              const Text('Subtotal', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                              Text('R${subtotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                            ]),
                            if (_discountPct > 0) ...[
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(children: [
                                    const Icon(Icons.local_offer, size: 14, color: Colors.green),
                                    const SizedBox(width: 6),
                                    Text(
                                      '12 month discount'
                                      ' (#${_enrollmentId ?? ''}  ·  ${_discountPct % 1 == 0 ? _discountPct.toInt() : _discountPct}%)',
                                      style: const TextStyle(fontSize: 13, color: Colors.green, fontWeight: FontWeight.w600),
                                    ),
                                  ]),
                                  Text(
                                    '- R${discountAmount.toStringAsFixed(2)}',
                                    style: const TextStyle(fontSize: 13, color: Colors.green, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              // Product total after discount
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                const Text('Product Total', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.dark)),
                                Text('R${discountedSubtotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.dark)),
                              ]),
                            ],
                            const SizedBox(height: 6),
                            // Delivery
                            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                              const Text('Delivery', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                              Text(
                                shipping == 0 ? 'FREE' : 'R${shipping.toInt()}',
                                style: TextStyle(fontSize: 13, color: shipping == 0 ? Colors.green : AppColors.textSecondary, fontWeight: shipping == 0 ? FontWeight.w600 : FontWeight.normal),
                              ),
                            ]),
                            const Divider(height: 20),
                            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                              const Text('Total', style: AppTextStyles.heading3),
                              Text('R${total.toStringAsFixed(2)}', style: AppTextStyles.heading2),
                            ]),
                          ]),
                        ),
                        const SizedBox(height: 20),

                        // Pay button
                        // Always show one-click checkbox
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: _oneclickChecked,
                                  activeColor: AppColors.dark,
                                  onChanged: (val) async {
                                    if (val == true) {
                                      if (_savedTokenBackup != null) {
                                        // Existing token - enable one-click
                                        final userId = SupabaseService.supabase.auth.currentUser?.id;
                                        if (userId != null) {
                                          await SupabaseService.supabase.from('profiles')
                                              .update({'payfast_oneclick_enabled': true})
                                              .eq('id', userId);
                                          setState(() { _oneclickChecked = true; _savedToken = _savedTokenBackup; });
                                        }
                                      } else {
                                        // New user - explain one-click
                                        if (mounted) {
                                          await showDialog(
                                            context: context,
                                            builder: (ctx) => AlertDialog(
                                              backgroundColor: AppColors.dark,
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                              title: const Text('One-click payments',
                                                  style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
                                              content: const Text('After your first payment, your card will be saved for one-click payments on future orders.',
                                                  style: TextStyle(color: Colors.white70, fontSize: 13)),
                                              actions: [
                                                ElevatedButton(
                                                  onPressed: () => Navigator.pop(ctx),
                                                  style: ElevatedButton.styleFrom(
                                                      backgroundColor: AppColors.primary, foregroundColor: AppColors.dark),
                                                  child: const Text('OK')),
                                              ],
                                            ),
                                          );
                                          setState(() => _oneclickChecked = true);
                                        }
                                      }
                                    } else {
                                      // Disable one-click - show popup
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          backgroundColor: AppColors.dark,
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                          title: const Text('Switch to normal payment?',
                                              style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
                                          content: const Text('You will be redirected to PayFast to complete payment.',
                                              style: TextStyle(color: Colors.white70, fontSize: 13)),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(ctx, false),
                                              child: const Text('Cancel', style: TextStyle(color: Colors.white54))),
                                            ElevatedButton(
                                              onPressed: () => Navigator.pop(ctx, true),
                                              style: ElevatedButton.styleFrom(
                                                  backgroundColor: AppColors.primary, foregroundColor: AppColors.dark),
                                              child: const Text('Yes, switch')),
                                          ],
                                        ),
                                      );
                                      if (confirm == true) {
                                        final userId = SupabaseService.supabase.auth.currentUser?.id;
                                        if (userId != null) {
                                          await SupabaseService.supabase.from('profiles')
                                              .update({'payfast_oneclick_enabled': false})
                                              .eq('id', userId);
                                          setState(() { _oneclickChecked = false; _savedToken = null; });
                                        }
                                      }
                                    }
                                  },
                                ),
                                const Text('One-click payment', style: TextStyle(fontSize: 13, color: AppColors.dark)),
                              ],
                            ),
                          ),

                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            onPressed: _paying ? null : (_savedToken != null ? _payWithToken : _pay),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.dark, foregroundColor: Colors.white,
                              minimumSize: const Size(double.infinity, 44),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation: 0,
                            ),
                            child: _paying
                                ? const SizedBox(width: 20, height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                    Text(_savedToken != null ? 'One-click Pay R\  ' : 'Pay R\ securely  ',
                                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(4)),
                                      child: const Text('PayFast', style: TextStyle(color: AppColors.dark, fontSize: 11, fontWeight: FontWeight.bold)),
                                    ),
                                  ]),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: Text(
                            'Redirected to PayFast to complete payment\nsecurely.',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.caption,
                          ),
                        ),
                        const SizedBox(height: 24),
                      ]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inputField(String label, TextEditingController controller, String hint, {int maxLines = 1}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.dark)),
      const SizedBox(height: 6),
      maxLines == 1
          ? SizedBox(
              height: 44,
              child: TextField(
                controller: controller,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  filled: true, fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                ),
              ),
            )
          : TextField(
              controller: controller,
              maxLines: maxLines,
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                filled: true, fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Colors.grey.shade300)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              ),
            ),
    ]);
  }
}

class _DeliverySummaryCard extends StatelessWidget {
  final DeliverySelection selection;
  const _DeliverySummaryCard({required this.selection});

  @override
  Widget build(BuildContext context) {
    final isPickup = selection.isPickupPoint;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.lightGreen,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.green.shade200),
      ),
      child: Row(children: [
        Icon(isPickup ? Icons.inventory_2_outlined : Icons.local_shipping_outlined,
            color: Colors.green.shade700, size: 22),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(selection.quote.serviceName,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.dark)),
          Text(selection.summaryLine,
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              overflow: TextOverflow.ellipsis),
          if (selection.quote.deliveryDays != null)
            Text(selection.quote.deliveryDays!,
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
        ])),
        Text('R${selection.quote.price.toStringAsFixed(2)}',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppColors.dark)),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('12 MONTH', style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: Color(0xFFB71C1C), letterSpacing: 1.0, height: 1.2)),
            Text('$label DISCOUNT', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Color(0xFFB71C1C), letterSpacing: 0.8, height: 1.2)),
          ],
        ),
      ),
    );
  }
}





















