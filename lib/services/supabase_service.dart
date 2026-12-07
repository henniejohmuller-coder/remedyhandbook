import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

final supabase = Supabase.instance.client;

class SupabaseService {
  // Expose client for direct access when needed
  static final supabase = Supabase.instance.client;
  // â”€â”€ Auth â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<AuthResponse> signIn(String email, String password) async {
    return await supabase.auth.signInWithPassword(email: email, password: password);
  }

  static Future<AuthResponse> signUp(String email, String password, String fullName) async {
    return await supabase.auth.signUp(
      email: email, password: password,
      data: {'full_name': fullName},
    );
  }

  static Future<void> signOut() async => await supabase.auth.signOut();

  static Future<void> setSessionPersistence(bool persist) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('stay_logged_in', persist);
  }

  static Future<bool> shouldStayLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('stay_logged_in') ?? true;
  }
  static User? get currentUser => supabase.auth.currentUser;
  static bool get isLoggedIn => supabase.auth.currentUser != null;

  // â”€â”€ Profile â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<String> getAppContent(String key) async {
    try {
      final data = await supabase.from('app_content').select('content').eq('key', key).single();
      return data['content'] ?? '';
    } catch (_) { return ''; }
  }

  static Future<Map<String, dynamic>?> getProfile(String userId) async {
    return await supabase.from('profiles').select().eq('id', userId).single();
  }

  static Future<void> updateProfile(String userId, Map<String, dynamic> data) async {
    await supabase.from('profiles').update(data).eq('id', userId);
  }

  static Future<bool> isAdmin(String userId) async {
    final profile = await getProfile(userId);
    return profile?['role'] == 'admin' || profile?['role'] == 'moderator';
  }

  // â”€â”€ Remedies â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  // Simple products cache to avoid repeated fetches
  static List<Map<String, dynamic>>? _productsCache;
  static DateTime? _productsCacheTime;

  static Future<List<Map<String, dynamic>>> getProducts({String? type, bool forceRefresh = false}) async {
    final now = DateTime.now();
    if (!forceRefresh && _productsCache != null && _productsCacheTime != null &&
        now.difference(_productsCacheTime!).inMinutes < 5) {
      if (type != null) return _productsCache!.where((p) => p['type'] == type).toList();
      return _productsCache!;
    }
    final allProducts = <Map<String, dynamic>>[];
    int offset = 0;
    const pageSize = 3000; // load all products in one round-trip (we have ~2800)
    while (true) {
      final page = await supabase.from('products').select().eq('active', true).order('name', ascending: true).range(offset, offset + pageSize - 1);
      final pageList = List<Map<String, dynamic>>.from(page);
      allProducts.addAll(pageList);
      if (pageList.length < pageSize) break;
      offset += pageSize;
    }
    final response = allProducts;
    _productsCache = List<Map<String, dynamic>>.from(response);
    if (type != null) return _productsCache!.where((p) => p['type'] == type).toList();
    return _productsCache!;
  }

  static void clearProductsCache() => _productsCache = null;

  static Future<List<Map<String, dynamic>>> getRemedies({
    String? category, String? illness, String? component,
    String? organ, String? symptom, int? minValidation,
    int? minTradition, double? minUserRating,
    String? difficulty, String? search,
    bool includeInstructions = false,
  }) async {
    var query = supabase.from('remedies_full')
        .select(includeInstructions ? '*, remedy_instructions(*)' : '*')
        .eq('status', 'approved');

    if (category != null && category != 'All') query = query.eq('category_name', category);
    if (illness != null && illness != 'All') query = query.eq('illness_name', illness);
    if (component != null && component != 'All') query = query.ilike('component', '%$component%');
    if (organ != null && organ != 'All') query = query.eq('organ_name', organ);
    if (symptom != null && symptom != 'All') query = query.eq('symptom_name', symptom);
    if (minValidation != null && minValidation > 0) query = query.gte('validation_level', minValidation);
    if (minTradition != null && minTradition > 0) query = query.gte('tradition_rating', minTradition);
    if (minUserRating != null && minUserRating > 0) query = query.gte('avg_user_rating', minUserRating);
    if (difficulty != null && difficulty != 'All') query = query.eq('difficulty', difficulty);
    if (search != null && search.isNotEmpty)
      query = query.or('name.ilike.%$search%,component.ilike.%$search%,function.ilike.%$search%');

    final response = await query.order('name');
    return List<Map<String, dynamic>>.from(response);
  }

  static Future<Map<String, dynamic>?> getRemedyById(String id) async {
    return await supabase.from('remedies_full')
        .select('*, remedy_instructions(*), remedy_reviews(*, profiles(full_name))')
        .eq('id', id).single();
  }

  // â”€â”€ Reviews â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<void> _recalcAverageRating(String remedyId) async {
    try {
      print('_recalcAverageRating calling RPC for remedyId=$remedyId');
      await supabase.rpc('recalc_remedy_rating', params: {'p_remedy_id': remedyId});
      print('_recalcAverageRating RPC completed');
    } catch (e) {
      print('_recalcAverageRating error: $e');
    }
  }

  static Future<void> submitReview({
    required String remedyId, required int rating,
    String? comment, bool isPreparation = false,
  }) async {
    final userId = currentUser?.id;
    print('submitReview: userId=$userId remedyId=$remedyId rating=$rating');
    if (userId == null) { print('ERROR: user not logged in'); return; }
    if (remedyId.isEmpty) { print('ERROR: remedyId is empty'); return; }

    try {
      final existing = await supabase.from('remedy_reviews')
          .select('id')
          .eq('remedy_id', remedyId)
          .eq('user_id', userId)
          .maybeSingle();
      print('existing review: $existing');

      if (existing != null) {
        await supabase.from('remedy_reviews').update({
          'rating': rating, 'comment': comment ?? '',
        }).eq('id', existing['id']);
      } else {
        await supabase.from('remedy_reviews').insert({
          'remedy_id': remedyId, 'user_id': userId,
          'rating': rating, 'comment': comment ?? '',
        });
      }
      // Recalculate average from all reviews and write back to remedies
      await _recalcAverageRating(remedyId);
    } catch (e, stack) {
      print('submitReview ERROR: $e');
      print('stack: $stack');
      rethrow;
    }
  }

  // â”€â”€ Saved Remedies â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<List<Map<String, dynamic>>> getSavedRemedies() async {
    final userId = currentUser?.id;
    if (userId == null) return [];
    final response = await supabase.from('saved_remedies')
        .select('*, remedies_full(*)').eq('user_id', userId);
    return List<Map<String, dynamic>>.from(response);
  }

  static Future<void> saveRemedy(String remedyId) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('saved_remedies').upsert({'user_id': userId, 'remedy_id': remedyId});
  }

  static Future<void> unsaveRemedy(String remedyId) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('saved_remedies').delete().eq('user_id', userId).eq('remedy_id', remedyId);
  }

  static Future<bool> isRemedySaved(String remedyId) async {
    final userId = currentUser?.id;
    if (userId == null) return false;
    final response = await supabase.from('saved_remedies').select()
        .eq('user_id', userId).eq('remedy_id', remedyId);
    return (response as List).isNotEmpty;
  }

  // â”€â”€ Products â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  // â”€â”€ Cart â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  // ── Saved Products ────────────────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> getSavedProducts() async {
    final userId = currentUser?.id;
    if (userId == null) return [];
    final response = await supabase
        .from('saved_products')
        .select('*, products(*)')
        .eq('user_id', userId)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(response as List);
  }

  static Future<void> saveProduct(String productId) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('saved_products').upsert({'user_id': userId, 'product_id': productId});
  }

  static Future<void> unsaveProduct(String productId) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('saved_products').delete().eq('user_id', userId).eq('product_id', productId);
  }

  static Future<bool> isProductSaved(String productId) async {
    final userId = currentUser?.id;
    if (userId == null) return false;
    final response = await supabase.from('saved_products').select()
        .eq('user_id', userId).eq('product_id', productId);
    return (response as List).isNotEmpty;
  }

  static Future<List<Map<String, dynamic>>> getCart() async {
    final userId = currentUser?.id;
    if (userId == null) return [];
    final response = await supabase.from('cart_items')
        .select('*, products(*)').eq('user_id', userId);
    return List<Map<String, dynamic>>.from(response);
  }

  static Future<void> addToCart(String productId, {int quantity = 1}) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    final existing = await supabase.from('cart_items')
        .select('id, quantity').eq('user_id', userId)
        .eq('product_id', productId).maybeSingle();
    if (existing != null) {
      final newQty = ((existing['quantity'] ?? 1) as int) + quantity;
      await supabase.from('cart_items')
          .update({'quantity': newQty}).eq('id', existing['id']);
    } else {
      await supabase.from('cart_items').insert(
          {'user_id': userId, 'product_id': productId, 'quantity': quantity});
    }
  }

  static Future<void> updateCartQuantity(String productId, int quantity) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    if (quantity <= 0) {
      await removeFromCart(productId);
    } else {
      await supabase.from('cart_items')
          .update({'quantity': quantity})
          .eq('user_id', userId).eq('product_id', productId);
    }
  }

  static Future<void> removeFromCart(String productId) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('cart_items').delete()
        .eq('user_id', userId).eq('product_id', productId);
  }

  static Future<void> clearCart() async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('cart_items').delete().eq('user_id', userId);
  }

  // â”€â”€ Orders â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<Map<String, dynamic>> placeOrder({
    required Map<String, dynamic> deliveryDetails,
    required List<Map<String, dynamic>> cartItems,
    required double subtotal, required double shipping, required double total,
  }) async {
    final userId = currentUser?.id;
    if (userId == null) throw Exception('Not logged in');

    final order = await supabase.from('orders').insert({
      'user_id':   userId,
      'full_name': deliveryDetails['full_name'],
      'email':     deliveryDetails['email'],
      'phone':     deliveryDetails['phone'],
      'address':   deliveryDetails['address'],
      'city':      deliveryDetails['city'],
      'postal_code': deliveryDetails['postal_code'],
      'country':   deliveryDetails['country'] ?? 'South Africa',
      'subtotal':  subtotal, 'shipping': shipping, 'total': total,

    }).select().single();

    // Build a supplier name lookup from the suppliers table
    Map<String, String> supplierNames = {};
    try {
      final suppliers = await supabase.from('suppliers').select('id, name');
      for (final s in suppliers as List) {
        supplierNames[s['id'].toString()] = s['name'].toString();
      }
    } catch (_) {}

    final items = cartItems.map((item) {
      final supplierId = item['products']['supplier_id']?.toString();
      return {
        'order_id':      order['id'],
        'product_id':    item['product_id'],
        'product_name':  item['products']['name'],
        'quantity':      item['quantity'],
        'unit_price':    item['products']['price'],
        'cost_price':    item['products']['cost_price'] ?? 0,
        // Snapshot supplier at order time so reports stay accurate if supplier changes later
        'supplier_id':   supplierId,
        'supplier_name': supplierId != null ? supplierNames[supplierId] : null,
      };
    }).toList();

    await supabase.from('order_items').insert(items);
    await clearCart();
    return order;
  }

  static Future<List<Map<String, dynamic>>> getOrders() async {
    final userId = currentUser?.id;
    if (userId == null) return [];
    final response = await supabase.from('orders')
        .select('*, order_items(*)')
        .eq('user_id', userId)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(response);
  }

  // â”€â”€ Admin shop report â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<List<Map<String, dynamic>>> getAllOrders() async {
    final response = await supabase
        .from('orders')
        .select('*, order_items(*)')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(response);
  }

  // â”€â”€ Submissions â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<void> submitRemedy(Map<String, dynamic> data) async {
    final userId = currentUser?.id;
    if (userId == null) return;
    await supabase.from('remedy_submissions').insert({...data, 'user_id': userId});
  }

  static Future<List<Map<String, dynamic>>> getMySubmissions() async {
    final userId = currentUser?.id;
    if (userId == null) return [];
    final response = await supabase
        .from('remedy_submissions')
        .select()
        .eq('user_id', userId)
        .order('submitted_at', ascending: false);
    return List<Map<String, dynamic>>.from(response);
  }

  // â”€â”€ Admin â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<List<Map<String, dynamic>>> getSubmissionsForReview() async {
    final response = await supabase.from('admin_submissions')
        .select().order('submitted_at', ascending: false);
    return List<Map<String, dynamic>>.from(response);
  }

  static Future<void> updateSubmissionStatus(String id, String status, {String? notes}) async {
    await supabase.from('remedy_submissions').update({
      'status': status, 'review_notes': notes,
      'reviewed_by': currentUser?.id,
      'reviewed_at': DateTime.now().toIso8601String(),
    }).eq('id', id);
  }

  // â”€â”€ Dropdowns â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  static Future<List<String>> getIllnesses() async {
    final r = await supabase.from('illnesses').select('name').eq('active', true).order('name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getCategories() async {
    final r = await supabase.from('categories').select('name').eq('active', true).order('name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getSubCategories() async {
    final r = await supabase.from('sub_categories').select('name').eq('active', true).order('name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getSymptoms() async {
    final r = await supabase.from('symptoms').select('name').eq('active', true).order('name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getOrgans() async {
    final r = await supabase.from('organs').select('name').eq('active', true).order('name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getComponents() async {
    final r = await supabase.from('components').select('common_name').eq('active', true).order('common_name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['common_name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getCountries() async {
    final r = await supabase.from('countries').select('name').eq('active', true).order('name');
    // Split any combined values (legacy rows like "Cancer, Diabetes") into atomic items
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getDifficulties() async {
    final r = await supabase.from('difficulties').select('name').eq('active', true).order('name');
    // Dedup â€” legacy CSV import may have created duplicate/garbage rows
    final flat = <String>{};
    for (final e in (r as List)) {
      final raw = (e['name'] as String?) ?? '';
      flat.addAll(raw.split(RegExp(r'[,;]')).map((s) => s.trim()).where((s) => s.isNotEmpty));
    }
    final list = flat.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Future<List<String>> getPlantParts() async {
    final r = await supabase.from('plant_parts').select('name').eq('active', true).order('name');
    return (r as List).map((e) => e['name'] as String).toList();
  }

  static Future<List<String>> getPrepTypes() async {
    final r = await supabase.from('prep_types').select('name').eq('active', true).order('name');
    return (r as List).map((e) => e['name'] as String).toList();
  }
  // â”€â”€ Filter Matrix â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  /// Autocomplete search across all 4 tiers of the filter matrix
  static Future<List<Map<String, dynamic>>> searchFilterMatrix(String query) async {
    if (query.trim().isEmpty) return [];
    try {
      final response = await supabase.rpc('search_filter_matrix', params: {'query': query});
      return List<Map<String, dynamic>>.from(response);
    } catch (_) {
      return [];
    }
  }

  /// Get all unique categories from filter_matrix
  static Future<List<String>> getFilterCategories() async {
    final response = await supabase
        .from('filter_matrix')
        .select('category')
        .order('category');
    final all = List<Map<String, dynamic>>.from(response);
    return all.map((r) => r['category'].toString()).toSet().toList()..sort();
  }

  /// Get subcategories for a given category
  static Future<List<String>> getFilterSubcategories(String category) async {
    final response = await supabase
        .from('filter_matrix')
        .select('subcategory')
        .eq('category', category)
        .order('subcategory');
    final all = List<Map<String, dynamic>>.from(response);
    return all.map((r) => r['subcategory'].toString()).toSet().toList()..sort();
  }

  /// Get illnesses for a given subcategory (optionally filtered by category)
  static Future<List<String>> getFilterIllnesses(String subcategory, {String? category}) async {
    var query = supabase
        .from('filter_matrix')
        .select('illness')
        .eq('subcategory', subcategory);
    if (category != null) query = query.eq('category', category);
    final response = await query.order('illness');
    final all = List<Map<String, dynamic>>.from(response);
    return all.map((r) => r['illness'].toString()).toSet().toList()..sort();
  }

  /// Get symptoms for a given illness
  static Future<List<String>> getFilterSymptoms(String illness) async {
    final response = await supabase
        .from('filter_matrix')
        .select('symptom')
        .eq('illness', illness)
        .order('symptom');
    final all = List<Map<String, dynamic>>.from(response);
    return all.map((r) => r['symptom'].toString()).toSet().toList()..sort();
  }

  /// Get categories that contain a specific symptom (bottom-up)
  static Future<List<Map<String, dynamic>>> getCategoriesForSymptom(String symptom) async {
    final response = await supabase
        .from('filter_matrix')
        .select('category, subcategory, illness')
        .eq('symptom', symptom);
    return List<Map<String, dynamic>>.from(response);
  }

  /// Build product taxonomy matrix from filter_matrix rows that have a SKU
  static Future<List<Map<String, dynamic>>> getProductTaxonomyMatrix() async {
    try {
      final List<Map<String, dynamic>> all = [];
      int from = 0;
      const pageSize = 1000;
      while (true) {
        final page = await supabase
            .from('filter_matrix')
            .select('category, subcategory, illness, symptom')
            .not('sku', 'is', null)
            .order('category').order('subcategory').order('illness').order('symptom')
            .range(from, from + pageSize - 1);
        final pageList = List<Map<String, dynamic>>.from(page);
        all.addAll(pageList);
        if (pageList.length < pageSize) break;
        from += pageSize;
      }
      // Deduplicate into unique taxonomy rows (many SKUs can share same combo)
      final seen = <String>{};
      final rows = <Map<String, dynamic>>[];
      for (final p in all) {
        final key = '${p['category']}|${p['subcategory']}|${p['illness']}|${p['symptom']}';
        if (seen.add(key)) rows.add(Map<String, dynamic>.from(p));
      }
      return rows;
    } catch (e) {
      debugPrint('getProductTaxonomyMatrix error: $e');
      return [];
    }
  }

  /// Get SKUs of products matching the selected taxonomy filters (from filter_matrix)
  static Future<Set<String>> getSkusForTaxonomy({
    String? category,
    String? subcategory,
    String? illness,
    String? symptom,
  }) async {
    try {
      var query = supabase
          .from('filter_matrix')
          .select('sku')
          .not('sku', 'is', null);
      if (category    != null) query = query.eq('category',    category);
      if (subcategory != null) query = query.eq('subcategory', subcategory);
      if (illness     != null) query = query.eq('illness',     illness);
      if (symptom     != null) query = query.eq('symptom',     symptom);
      final result = await query;
      return List<Map<String, dynamic>>.from(result)
          .map((r) => r['sku'].toString())
          .toSet();
    } catch (_) {
      return {};
    }
  }

  /// Count remedies matching the current filter state
  static Future<int> getFilteredRemedyCount({
    String? category,
    String? subcategory,
    String? illness,
    String? symptom,
  }) async {
    try {
      final response = await supabase.rpc('get_filtered_remedy_count', params: {
        'p_category': category,
        'p_subcategory': subcategory,
        'p_illness': illness,
        'p_symptom': symptom,
      });
      return (response as int?) ?? 0;
    } catch (_) {
      return 0;
    }
  }




  /// Get remedies filtered by the 4-tier filter state
  static Future<List<Map<String, dynamic>>> getFilteredRemedies({
    String? category,
    String? subcategory,
    String? illness,
    String? symptom,
    String? search,
  }) async {
    var query = supabase
        .from('remedies_full')
        .select('*')
        .eq('status', 'approved');
    if (category != null)    query = query.eq('filter_category', category);
    if (subcategory != null) query = query.eq('filter_subcategory', subcategory);
    if (illness != null)     query = query.eq('filter_illness', illness);
    if (symptom != null)     query = query.contains('filter_symptoms', [symptom]);
    if (search != null && search.isNotEmpty)
      query = query.or('name.ilike.%$search%,component.ilike.%$search%');
    final response = await query.order('name');
    return List<Map<String, dynamic>>.from(response);
  }

}
