import 'dart:async';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/shared_widgets.dart';
import '../services/supabase_service.dart';
import 'product_detail_screen.dart';

class ShopScreen extends StatefulWidget {
  final String? initialSearch;
  final String? initialType;
  // SKU-based filter from Find screen (Shop Products mode via filter_matrix)
  final Set<String>? initialTaxonomySkus;
  // Taxonomy context so we can load featured products for this combination
  final String? taxCategory;
  final String? taxSubcategory;
  final String? taxIllness;
  final String? taxSymptom;

  const ShopScreen({
    super.key,
    this.initialSearch,
    this.initialType,
    this.initialTaxonomySkus,
    this.taxCategory,
    this.taxSubcategory,
    this.taxIllness,
    this.taxSymptom,
  });

  static VoidCallback? _reloadCallback;
  static void reload() => _reloadCallback?.call();

  // Persisted filter state — survives tab switches
  static String _savedFilter      = 'All';
  static String _savedSearch      = '';
  static String _savedCatFilter   = 'All';
  static String _savedBrandFilter = 'All';

  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

class _ShopScreenState extends State<ShopScreen> {
  String _filter      = ShopScreen._savedFilter;
  String _search      = ShopScreen._savedSearch;
  String _catFilter   = ShopScreen._savedCatFilter;
  String _brandFilter = ShopScreen._savedBrandFilter;
  // SKU filter from Find → Shop Products (via filter_matrix)
  Set<String>? _taxSkus;
  // Featured product IDs (ordered) for this taxonomy combination
  List<String> _featuredProductIds = [];
  bool _showFeaturedOnly = false;
  List<Map<String, dynamic>> _products = [];
  List<String> _catOptions   = ['All'];
  List<String> _brandOptions = ['All'];
  bool _loading = true;
  double _discountPct = 0;
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    ShopScreen._reloadCallback = _loadProducts;
    _loadDiscount();
    // Restore search controller text from saved state
    _searchController.text = _search;
    // If navigated from Find → Shop Products, receive matching SKUs
    if (widget.initialTaxonomySkus != null && widget.initialTaxonomySkus!.isNotEmpty) {
      _taxSkus = widget.initialTaxonomySkus;
      _showFeaturedOnly = true;
    }
    if (widget.initialSearch != null && widget.initialSearch!.isNotEmpty) {
      _search = widget.initialSearch!;
      _searchController.text = widget.initialSearch!;
    }
    if (widget.initialType == 'Component')        _filter = 'Components';
    if (widget.initialType == 'Remedy')           _filter = 'Herbal Remedies';
    if (widget.initialType == 'Exercise Support') _filter = 'Exercise Support';
    _loadProducts();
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

  void _setFilter(String v)      => setState(() { _filter      = ShopScreen._savedFilter      = v; });
  void _setSearch(String v) {
    // Update controller state immediately (no visual lag)
    ShopScreen._savedSearch = v;
    // Debounce the expensive setState/filter rebuild by 300 ms
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _search = v);
    });
  }

  /// Types available given the currently selected brand (bottom-up: brand → narrows type).
  List<String> get _availableTypeOptions {
    var source = _products;
    if (_taxSkus != null) {
      source = source.where((p) => _taxSkus!.contains((p['sku'] ?? '').toString())).toList();
    }
    if (_brandFilter != 'All') {
      source = source.where((p) =>
        (p['brand'] ?? '').toString().trim().toLowerCase() == _brandFilter.toLowerCase()
      ).toList();
    }
    final types = source
        .map((p) => (p['product_type'] ?? '').toString().trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList()..sort();
    return ['All', ...types];
  }

  /// Brands available given the currently selected type (top-down: type → narrows brand).
  List<String> get _availableBrandOptions {
    var source = _products;
    if (_taxSkus != null) {
      source = source.where((p) => _taxSkus!.contains((p['sku'] ?? '').toString())).toList();
    }
    if (_catFilter != 'All') {
      source = source.where((p) =>
        (p['product_type'] ?? '').toString().trim().toLowerCase() == _catFilter.toLowerCase()
      ).toList();
    }
    final brands = source
        .map((p) => (p['brand'] ?? '').toString().trim())
        .where((b) => b.isNotEmpty)
        .toSet()
        .toList()..sort();
    return ['All', ...brands];
  }

  void _setCatFilter(String v) {
    setState(() {
      _catFilter = ShopScreen._savedCatFilter = v;
      // If the selected brand is no longer available for this type, reset it.
      if (_brandFilter != 'All' && !_availableBrandOptions.contains(_brandFilter)) {
        _brandFilter = ShopScreen._savedBrandFilter = 'All';
      }
    });
  }

  void _setBrandFilter(String v) {
    setState(() {
      _brandFilter = ShopScreen._savedBrandFilter = v;
      // If the selected type is no longer available for this brand, reset it.
      if (_catFilter != 'All' && !_availableTypeOptions.contains(_catFilter)) {
        _catFilter = ShopScreen._savedCatFilter = 'All';
      }
    });
  }

  @override
  void dispose() {
    ShopScreen._reloadCallback = null;
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadProducts() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final data = await SupabaseService.getProducts();

      // Load featured product IDs for this taxonomy (if coming from Find)
      List<String> featuredIds = [];
      if (widget.taxCategory != null) {
        try {
          final rows = await SupabaseService.supabase
              .from('filter_matrix_featured_products')
              .select('rank, product_id')
              .eq('category',    widget.taxCategory!)
              .eq('subcategory', widget.taxSubcategory ?? '')
              .eq('illness',     widget.taxIllness ?? '')
              .eq('symptom',     widget.taxSymptom ?? '')
              .order('rank');
          featuredIds = (rows as List).map((r) => r['product_id'].toString()).toList();
        } catch (_) {}
      }

      if (!mounted) return;
      final catList = data.map((p) => (p['product_type'] ?? '').toString().trim()).where((c) => c.isNotEmpty).toSet().toList()..sort();
      final brandList = data.map((p) => (p['brand'] ?? '').toString().trim()).where((b) => b.isNotEmpty).toSet().toList()..sort();
      setState(() {
        _products          = data;
        _featuredProductIds = featuredIds;
        _catOptions        = ['All', ...catList];
        _brandOptions      = ['All', ...brandList];
        _loading           = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Split search input by comma or semicolon into individual terms.
  List<String> get _searchTerms => _search
      .split(RegExp(r'[,;]'))
      .map((t) => t.trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toList();

  List<Map<String, dynamic>> get _filtered {
    final terms = _searchTerms;
    return _products.where((p) {
      final type = (p['type'] ?? '').toString();

      // Tab filter
      final matchFilter = _filter == 'All'
          || (_filter == 'Components'       && type == 'Component')
          || (_filter == 'Herbal Remedies'  && type == 'Remedy')
          || (_filter == 'Exercise Support' && type == 'Exercise Support');

      // Search: name, SKU, primary herb, main constituent, brand.
      // Description is intentionally excluded — it's a long narrative that
      // causes false positives (every multivitamin matches "b12", "vitamin c"
      // etc. because those appear in ingredient lists within the description).
      final bool matchSearch;
      if (terms.isEmpty) {
        matchSearch = true;
      } else {
        final haystack = [
          p['name']             ?? '',
          p['sku']              ?? '',
          p['primary_herb']     ?? '',
          p['main_constituent'] ?? '',
          p['brand']            ?? '',
        ].join(' ').toLowerCase();
        matchSearch = terms.any((term) {
          if (haystack.contains(term)) return true;
          // Word-level fallback: tokenise on whitespace and punctuation,
          // then require ALL words to appear (AND logic).
          final words = term.split(RegExp(r'[\s\(\)\[\]/\-,;]+'))
              .where((w) => w.length > 1)
              .toList();
          if (words.isEmpty) return false;
          return words.every((w) => haystack.contains(w));
        });
      }

      // Type dropdown filter
      final matchCat = _catFilter == 'All'
          || (p['product_type'] ?? '').toString().trim().toLowerCase()
              == _catFilter.toLowerCase();

      // Brand dropdown filter
      final matchBrand = _brandFilter == 'All'
          || (p['brand'] ?? '').toString().trim().toLowerCase()
              == _brandFilter.toLowerCase();

      // SKU filter from Find → Shop Products (via filter_matrix)
      final matchTaxSku = _taxSkus == null || _taxSkus!.contains((p['sku'] ?? '').toString());

      // Featured-only view: show only the ranked products for this taxonomy.
      // If no featured products are defined yet, fall back to showing all SKU-matched products.
      final matchFeatured = !_showFeaturedOnly ||
          _featuredProductIds.isEmpty ||
          _featuredProductIds.contains((p['id'] ?? '').toString());

      return matchFilter && matchSearch && matchCat && matchBrand && matchTaxSku && matchFeatured;
    }).toList()
      ..sort((a, b) {
        final nameA = (a['name'] ?? '').toString().toLowerCase();
        final nameB = (b['name'] ?? '').toString().toLowerCase();

        if (terms.isNotEmpty) {
          // During a search: relevance overrides featured rank.
          // Name matches sort before description-only matches.
          final aNameMatch = terms.any((t) => nameA.contains(t));
          final bNameMatch = terms.any((t) => nameB.contains(t));
          if (aNameMatch && !bNameMatch) return -1;
          if (!aNameMatch && bNameMatch) return 1;
          // Alphabetical within the same relevance tier
          return nameA.compareTo(nameB);
        }

        // Browsing (no search): featured products first in rank order
        final idA = (a['id'] ?? '').toString();
        final idB = (b['id'] ?? '').toString();
        final ri = _featuredProductIds.indexOf(idA);
        final rj = _featuredProductIds.indexOf(idB);
        if (ri != -1 && rj != -1) return ri.compareTo(rj);
        if (ri != -1) return -1;
        if (rj != -1) return 1;
        // Alphabetical A–Z for non-featured
        return nameA.compareTo(nameB);
      });
  }

  int get _totalTaxCount => _taxSkus == null
      ? _products.length
      : _products.where((p) => _taxSkus!.contains((p['sku'] ?? '').toString())).length;

  void _showSearchDropdown(BuildContext context, String label, List<String> options,
      String current, ValueChanged<String> onChanged) {
    final searchCtrl = TextEditingController();
    List<String> filtered = List.from(options);
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          title: Text('Select $label',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          content: SizedBox(
            width: double.maxFinite, height: 400,
            child: Column(children: [
              TextField(
                controller: searchCtrl, autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Search $label...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12),
                onChanged: (q) => setDlg(() {
                  filtered = options.where((s) => s.toLowerCase().contains(q.toLowerCase())).toList();
                }),
              ),
              const SizedBox(height: 8),
              Expanded(child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (_, i) => InkWell(
                  onTap: () { onChanged(filtered[i]); Navigator.pop(ctx); },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                    child: Row(children: [
                      if (current == filtered[i]) ...[
                        const Icon(Icons.check, size: 14, color: AppColors.primary),
                        const SizedBox(width: 4),
                      ],
                      Expanded(child: Text(filtered[i], style: TextStyle(
                        fontSize: 12,
                        color: current == filtered[i] ? AppColors.primary : AppColors.dark,
                        fontWeight: current == filtered[i] ? FontWeight.w600 : FontWeight.normal,
                      ))),
                    ]),
                  ),
                ),
              )),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                YellowAppBar(
                  title: 'Shop',
                  subtitle: _discountPct > 0
                      ? '${_discountPct % 1 == 0 ? _discountPct.toInt() : _discountPct}% 12 month discount'
                      : 'Natural health products',
                ),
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

            // ── Taxonomy filter banner (shown when arriving from Find → Shop Products) ──
            if (_taxSkus != null && _taxSkus!.isNotEmpty)
              Container(
                color: AppColors.primary.withOpacity(0.12),
                padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
                child: Row(children: [
                  const Icon(Icons.filter_alt, size: 14, color: AppColors.dark),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      [
                        widget.taxCategory,
                        widget.taxSubcategory,
                        widget.taxIllness,
                        widget.taxSymptom,
                      ].where((s) => s != null && s.isNotEmpty).join(' › ')
                      + ' (${_taxSkus!.length} products)',
                      style: const TextStyle(fontSize: 11, color: AppColors.dark, fontWeight: FontWeight.w500),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => setState(() { _taxSkus = null; }),
                    child: const Icon(Icons.close, size: 16, color: AppColors.dark),
                  ),
                ]),
              ),

            const SizedBox(height: 12),

            // Search
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                height: 44,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.grey.shade200),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)]),
                child: TextField(
                  controller: _searchController,
                  onChanged: _setSearch,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(fontSize: 12),
                  decoration: InputDecoration(
                    hintText: 'Search by name, ingredient, category... (use , or ;)',
                    hintStyle: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    prefixIcon: const Icon(Icons.search, size: 18, color: AppColors.textSecondary),
                    suffixIcon: _search.isNotEmpty
                        ? GestureDetector(
                            onTap: () { _searchController.clear(); _setSearch(''); },
                            child: const Icon(Icons.close, size: 18, color: AppColors.textSecondary))
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Type + Brand dropdowns
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  // Brand (left)
                  Expanded(
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _brandFilter != 'All'
                              ? AppColors.primary : Colors.grey.shade200),
                        boxShadow: [BoxShadow(
                            color: Colors.black.withOpacity(0.03), blurRadius: 4)],
                      ),
                      child: GestureDetector(
                        onTap: () => _showSearchDropdown(
                          context, 'Brand', _availableBrandOptions, _brandFilter,
                          _setBrandFilter),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          child: Row(children: [
                            Expanded(child: RichText(
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                style: const TextStyle(fontSize: 12),
                                children: [
                                  TextSpan(
                                    text: 'Brand: ',
                                    style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontWeight: FontWeight.normal),
                                  ),
                                  TextSpan(
                                    text: _brandFilter == 'All' ? 'All' : _brandFilter,
                                    style: TextStyle(
                                        color: _brandFilter != 'All' ? AppColors.dark : AppColors.textSecondary,
                                        fontWeight: _brandFilter != 'All' ? FontWeight.w600 : FontWeight.normal),
                                  ),
                                ],
                              ),
                            )),
                            _brandFilter != 'All'
                                ? GestureDetector(
                                    onTap: () => _setBrandFilter('All'),
                                    child: const Icon(Icons.close, size: 16, color: AppColors.textSecondary))
                                : const Icon(Icons.keyboard_arrow_down, size: 16, color: AppColors.textSecondary),
                          ]),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Type (right)
                  Expanded(
                    child: Container(
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _catFilter != 'All'
                              ? AppColors.primary : Colors.grey.shade200),
                        boxShadow: [BoxShadow(
                            color: Colors.black.withOpacity(0.03), blurRadius: 4)],
                      ),
                      child: GestureDetector(
                        onTap: () => _showSearchDropdown(
                          context, 'Type', _availableTypeOptions, _catFilter,
                          _setCatFilter),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          child: Row(children: [
                            Expanded(child: RichText(
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                style: const TextStyle(fontSize: 12),
                                children: [
                                  TextSpan(
                                    text: 'Type: ',
                                    style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontWeight: FontWeight.normal),
                                  ),
                                  TextSpan(
                                    text: _catFilter == 'All' ? 'All' : _catFilter,
                                    style: TextStyle(
                                        color: _catFilter != 'All' ? AppColors.dark : AppColors.textSecondary,
                                        fontWeight: _catFilter != 'All' ? FontWeight.w600 : FontWeight.normal),
                                  ),
                                ],
                              ),
                            )),
                            _catFilter != 'All'
                                ? GestureDetector(
                                    onTap: () => _setCatFilter('All'),
                                    child: const Icon(Icons.close, size: 16, color: AppColors.textSecondary))
                                : const Icon(Icons.keyboard_arrow_down, size: 16, color: AppColors.textSecondary),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Top-picks banner — only when arriving from Find with taxonomy
            if (_taxSkus != null && _taxSkus!.isNotEmpty && !_loading)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.lightYellow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.primary.withOpacity(0.4)),
                  ),
                  child: Row(children: [
                    Icon(
                      _showFeaturedOnly ? Icons.star : Icons.list,
                      size: 16, color: AppColors.dark,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _showFeaturedOnly
                            ? _featuredProductIds.isEmpty
                                ? 'No top picks set yet — tap "Show all"'
                                : 'Showing ${_featuredProductIds.length} top pick${_featuredProductIds.length == 1 ? '' : 's'} of $_totalTaxCount products'
                            : 'Showing all $_totalTaxCount matching products',
                        style: const TextStyle(fontSize: 12, color: AppColors.dark),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => setState(() => _showFeaturedOnly = !_showFeaturedOnly),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppColors.dark,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          _showFeaturedOnly ? 'Show all' : 'Top picks',
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700,
                              color: AppColors.primary),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),

            // Grid
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : Builder(builder: (context) {
                      // Compute once per build — avoids 30+ redundant scans of 2,800 products.
                      final filtered = _filtered;
                      if (filtered.isEmpty) {
                        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.storefront_outlined, size: 48, color: AppColors.textSecondary),
                          const SizedBox(height: 8),
                          const Text('No products yet', style: AppTextStyles.heading3),
                          const SizedBox(height: 4),
                          const Text('Products added via Admin Review will appear here', style: AppTextStyles.caption, textAlign: TextAlign.center),
                          const SizedBox(height: 16),
                          TextButton.icon(onPressed: _loadProducts,
                              icon: const Icon(Icons.refresh, size: 16), label: const Text('Refresh')),
                        ]));
                      }
                      // Pre-build the A-Z letter→index map once (27 × n avoided).
                      final Map<String, int> letterIndex = {};
                      for (int i = 0; i < filtered.length; i++) {
                        final first = (filtered[i]['name'] ?? '').toString().toUpperCase();
                        if (first.isEmpty) continue;
                        final ch = RegExp(r'[A-Z]').hasMatch(first[0]) ? first[0] : '#';
                        letterIndex.putIfAbsent(ch, () => i);
                      }
                      return Stack(
                        children: [
                          RefreshIndicator(
                            onRefresh: _loadProducts,
                            color: AppColors.primary,
                            child: ListView.builder(
                              controller: _scrollController,
                              itemCount: filtered.length,
                              itemBuilder: (context, i) {
                                final p = filtered[i];
                                return _ProductCard(
                                  product: p,
                                  onTap: () => Navigator.push(context, MaterialPageRoute(
                                      builder: (_) => ProductDetailScreenDB(product: p))),
                                );
                              },
                            ),
                          ),
                          // A-Z index
                          Positioned(
                            right: 0, top: 0, bottom: 0, width: 20,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ#'.split('');
                                return Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: letters.map((letter) {
                                    final hasMatch = letterIndex.containsKey(letter);
                                    return Expanded(
                                      child: GestureDetector(
                                        onTap: () {
                                          final idx = letterIndex[letter];
                                          if (idx != null) {
                                            _scrollController.animateTo(
                                              idx * 120.0,
                                              duration: const Duration(milliseconds: 300),
                                              curve: Curves.easeOut,
                                            );
                                          }
                                        },
                                        child: Center(
                                          child: Text(
                                            letter,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: hasMatch ? AppColors.dark : Colors.grey.shade300,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                );
                              },
                            ),
                          ),
                        ],
                      );
                    }),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Product Card ──────────────────────────────────────────────────────────

class _ProductCard extends StatelessWidget {
  final Map<String, dynamic> product;
  final VoidCallback onTap;
  const _ProductCard({required this.product, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final name     = product['name']        ?? '';
    final type     = product['type']        ?? '';
    final category = product['product_type'] ?? '';
    final brand    = product['brand']       ?? '';
    final desc     = product['description'] ?? '';
    final price    = num.tryParse(product['price']?.toString() ?? '0')?.toDouble() ?? 0.0;
    final imageUrl = product['image_url']   ?? '';
    final isComp   = type == 'Component';
    final isExercise = type == 'Exercise Support';
    final stock    = product['stock'] as int?;
    final inStock  = stock == null || stock > 0;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6)],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Small image left
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 60,
                height: 60,
                child: imageUrl.isNotEmpty
                    ? Image.network(
                        imageUrl,
                        fit: BoxFit.contain,
                        alignment: Alignment.center,
                        errorBuilder: (_, __, ___) =>
                            _placeholder(isComp),
                      )
                    : _placeholder(isComp),
              ),
            ),
            const SizedBox(width: 12),
            // Info - centre
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(name,
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.dark),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: isComp ? AppColors.lightGreen : AppColors.lightYellow,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(isComp ? 'Component' : 'Herbal Remedies',
                            style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: isComp ? AppColors.herbGreen : AppColors.dark)),
                      ),
                    ],
                  ),
                  if (category.isNotEmpty || brand.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      [if (category.isNotEmpty) category, if (brand.isNotEmpty) brand].join(' · '),
                      style: AppTextStyles.caption,
                    ),
                  ],
                  if (desc.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(desc,
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 4),
                  Text('R${price.toInt()}',
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: AppColors.dark)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // Add button right
            ElevatedButton(
              onPressed: inStock ? onTap : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: inStock ? AppColors.primary : Colors.grey.shade200,
                foregroundColor: inStock ? AppColors.dark : Colors.grey.shade400,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                elevation: 0,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(inStock ? '+ Add' : 'Out',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(bool isComp) {
    return Container(
      color: isComp ? AppColors.lightGreen : AppColors.lightYellow,
      child: Icon(isComp ? Icons.eco : Icons.science,
          size: 28,
          color: isComp ? AppColors.herbGreen : AppColors.primary),
    );
  }
}
// ── Discount stamp ────────────────────────────────────────────────────────────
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
            const Text('12 MONTH',
              style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900,
                color: Color(0xFFB71C1C), letterSpacing: 1.0, height: 1.2)),
            Text('$label DISCOUNT',
              style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
                color: Color(0xFFB71C1C), letterSpacing: 0.8, height: 1.2)),
          ],
        ),
      ),
    );
  }
}
