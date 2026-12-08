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
      // Precompute normalised fields once on load so _bestTier() is fast.
      final List<Map<String, dynamic>> enriched = data.map((p) {
        final m = Map<String, dynamic>.from(p);
        m['_normName']  = _normalizeSearch(p['name']);
        m['_normDesc']  = _normalizeSearch(p['description']);
        m['_normHerb']  = _normalizeSearch(p['primary_herb']);
        m['_normCons']  = _normalizeSearch(p['main_constituent']);
        m['_normBrand'] = _normalizeSearch(p['brand']);
        m['_normType']  = _normalizeSearch(p['product_type']);
        m['_normSku']   = _normalizeSearch(p['sku']);
        return m;
      }).toList();

      setState(() {
        _products          = enriched;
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

  // ── Search normalisation & token matching ────────────────────────────────

  /// Normalise a field value or search query to lowercase tokens:
  /// · µ / μ  → 'u'
  /// · "1000 mcg" → "1000mcg"  (number + space + unit collapsed)
  /// · all non-alphanumeric chars → space
  /// · duplicate spaces removed
  static String _normalizeSearch(dynamic value) {
    return (value ?? '')
        .toString()
        .toLowerCase()
        .replaceAll(RegExp(r'[µμ]'), 'u')
        // Collapse number + space + unit: "1000 mcg" → "1000mcg"
        .replaceAllMapped(
          RegExp(r'(\d)\s+(mcg|mg|ml|iu|ug)\b', caseSensitive: false),
          (m) => '${m[1]}${m[2]}',
        )
        // Join letter-digit and digit-letter hyphens so product codes survive:
        //   "B-12" → "b12",  "Q-10" → "q10",  "5-HTP" → "5htp"
        // Letter-letter hyphens ("anti-hangover") stay as separate words.
        .replaceAllMapped(RegExp(r'([a-z])[-_]([0-9])'), (m) => '${m[1]}${m[2]}')
        .replaceAllMapped(RegExp(r'([0-9])[-_]([a-z0-9])'), (m) => '${m[1]}${m[2]}')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// True if [query] matches [token]:
  /// · exact match always passes.
  /// · numeric terms or single chars must match exactly
  ///   (prevents "b1" matching "b12", "1000mcg" matching "5000mcg").
  /// · otherwise prefix match is allowed ("methyl" → "methylcobalamin").
  static bool _matchesToken(String query, String token) {
    if (query == token) return true;
    if (RegExp(r'\d').hasMatch(query) || query.length == 1) return false;
    return token.startsWith(query);
  }

  /// True if every word in [group] matches at least one token in [normText].
  /// [normText] must already be normalised via _normalizeSearch.
  static bool _matchesGroupNorm(List<String> group, String normText) {
    if (normText.isEmpty) return false;
    final tokens = normText.split(' ').where((t) => t.isNotEmpty).toList();
    return group.every((word) => tokens.any((tok) => _matchesToken(word, tok)));
  }

  /// Comma/semicolon-separated OR groups; each group is a list of AND tokens.
  List<List<String>> get _searchGroups => _search
      .split(RegExp(r'[,;]'))
      .map((g) => _normalizeSearch(g))
      .where((g) => g.isNotEmpty)
      .map((g) => g.split(' ').where((w) => w.isNotEmpty).toList())
      .where((g) => g.isNotEmpty)
      .toList();

  // ── Relevance tiers ───────────────────────────────────────────────────────

  /// Best relevance tier (1 = best) across all OR groups, or 99 if no match.
  /// 1  exact name | 2  all words in name | 3  name+sku+constituents+herb
  /// 4  herb+constituent only | 5  brand+category | 6  description only
  int _bestTier(List<List<String>> groups, Map<String, dynamic> p) {
    final nName  = (p['_normName']  ?? '') as String;
    final nSku   = (p['_normSku']   ?? '') as String;
    final nHerb  = (p['_normHerb']  ?? '') as String;
    final nCons  = (p['_normCons']  ?? '') as String;
    final nBrand = (p['_normBrand'] ?? '') as String;
    final nType  = (p['_normType']  ?? '') as String;
    final nDesc  = (p['_normDesc']  ?? '') as String;

    int best = 99;
    for (final group in groups) {
      final groupStr = group.join(' ');
      int tier;
      if (nName == groupStr) {
        tier = 1;
      } else if (_matchesGroupNorm(group, nName)) {
        tier = 2;
      } else if (_matchesGroupNorm(group, '$nName $nSku $nCons $nHerb')) {
        tier = 3;
      } else if (_matchesGroupNorm(group, '$nCons $nHerb')) {
        tier = 4;
      } else if (_matchesGroupNorm(group, '$nBrand $nType')) {
        tier = 5;
      } else if (_matchesGroupNorm(group, nDesc)) {
        tier = 6;
      } else {
        tier = 99;
      }
      if (tier < best) best = tier;
      if (best == 1) break;
    }
    return best;
  }

  // ── Filter helpers ────────────────────────────────────────────────────────

  /// True if [p] passes all active dropdown / tab / SKU / featured filters
  /// (independent of text search).
  bool _passesFilters(Map<String, dynamic> p) {
    final type = (p['type'] ?? '').toString();
    if (_filter != 'All') {
      if (_filter == 'Components'       && type != 'Component')       return false;
      if (_filter == 'Herbal Remedies'  && type != 'Remedy')          return false;
      if (_filter == 'Exercise Support' && type != 'Exercise Support') return false;
    }
    if (_catFilter != 'All' &&
        (p['product_type'] ?? '').toString().trim().toLowerCase() != _catFilter.toLowerCase()) {
      return false;
    }
    if (_brandFilter != 'All' &&
        (p['brand'] ?? '').toString().trim().toLowerCase() != _brandFilter.toLowerCase()) {
      return false;
    }
    if (_taxSkus != null && !_taxSkus!.contains((p['sku'] ?? '').toString())) return false;
    if (_showFeaturedOnly &&
        _featuredProductIds.isNotEmpty &&
        !_featuredProductIds.contains((p['id'] ?? '').toString())) return false;
    return true;
  }

  // ── Filtered lists ────────────────────────────────────────────────────────

  /// Direct matches: tiers 1–5 (name / sku / ingredients / herb / brand).
  /// When browsing (no search), returns all filter-passing products in
  /// featured-first order.
  List<Map<String, dynamic>> get _filtered {
    final groups = _searchGroups;
    final candidates = _products.where(_passesFilters).toList();

    if (groups.isEmpty) {
      // Browsing: featured products first, then A–Z
      return candidates..sort((a, b) {
        final idA = (a['id'] ?? '').toString();
        final idB = (b['id'] ?? '').toString();
        final ri = _featuredProductIds.indexOf(idA);
        final rj = _featuredProductIds.indexOf(idB);
        if (ri != -1 && rj != -1) return ri.compareTo(rj);
        if (ri != -1) return -1;
        if (rj != -1) return 1;
        return (a['_normName'] ?? '').toString()
            .compareTo((b['_normName'] ?? '').toString());
      });
    }

    // Compute tier for each candidate once, then filter and sort.
    final Map<Object?, int> tierOf = {
      for (final p in candidates) p['id']: _bestTier(groups, p),
    };

    return candidates
        .where((p) => (tierOf[p['id']] ?? 99) <= 5)
        .toList()
      ..sort((a, b) {
        final ta = tierOf[a['id']] ?? 99;
        final tb = tierOf[b['id']] ?? 99;
        if (ta != tb) return ta.compareTo(tb);
        return (a['_normName'] ?? '').toString()
            .compareTo((b['_normName'] ?? '').toString());
      });
  }

  /// Description-only matches (tier 6) — shown in "Related Products" section.
  List<Map<String, dynamic>> get _filteredRelated {
    final groups = _searchGroups;
    if (groups.isEmpty) return [];
    return _products
        .where(_passesFilters)
        .where((p) => _bestTier(groups, p) == 6)
        .toList()
      ..sort((a, b) =>
          (a['_normName'] ?? '').toString()
              .compareTo((b['_normName'] ?? '').toString()));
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
                      // Compute once per build — avoids redundant scans of 2,800 products.
                      final filtered = _filtered;
                      final related  = _filteredRelated;

                      if (filtered.isEmpty && related.isEmpty) {
                        final noProductsAtAll = _products.isEmpty;
                        return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(
                            noProductsAtAll ? Icons.storefront_outlined : Icons.search_off,
                            size: 48, color: AppColors.textSecondary,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            noProductsAtAll ? 'No products yet' : 'No matching products found',
                            style: AppTextStyles.heading3,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            noProductsAtAll
                                ? 'Products added via Admin Review will appear here'
                                : 'Try a different search term',
                            style: AppTextStyles.caption,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          TextButton.icon(onPressed: _loadProducts,
                              icon: const Icon(Icons.refresh, size: 16), label: const Text('Refresh')),
                        ]));
                      }

                      // Combined list layout:
                      //   [direct products 0..filtered.length-1]
                      //   [Related Products header, if any related]
                      //   [related products]
                      final bool hasRelated = related.isNotEmpty;
                      final int headerIndex = filtered.length; // header position in item list
                      final int relatedOffset = filtered.length + (hasRelated ? 1 : 0);
                      final int totalItems = relatedOffset + related.length;

                      // Pre-build the A-Z letter→index map (direct matches first, then related).
                      final Map<String, int> letterIndex = {};
                      for (int i = 0; i < filtered.length; i++) {
                        final first = (filtered[i]['name'] ?? '').toString().toUpperCase();
                        if (first.isEmpty) continue;
                        final ch = RegExp(r'[A-Z]').hasMatch(first[0]) ? first[0] : '#';
                        letterIndex.putIfAbsent(ch, () => i);
                      }
                      for (int i = 0; i < related.length; i++) {
                        final first = (related[i]['name'] ?? '').toString().toUpperCase();
                        if (first.isEmpty) continue;
                        final ch = RegExp(r'[A-Z]').hasMatch(first[0]) ? first[0] : '#';
                        letterIndex.putIfAbsent(ch, () => relatedOffset + i);
                      }

                      return Stack(
                        children: [
                          RefreshIndicator(
                            onRefresh: _loadProducts,
                            color: AppColors.primary,
                            child: ListView.builder(
                              controller: _scrollController,
                              itemCount: totalItems,
                              itemBuilder: (context, i) {
                                // Direct match product
                                if (i < filtered.length) {
                                  final p = filtered[i];
                                  return _ProductCard(
                                    product: p,
                                    onTap: () => Navigator.push(context, MaterialPageRoute(
                                        builder: (_) => ProductDetailScreenDB(product: p))),
                                  );
                                }
                                // "Related Products" section header
                                if (i == headerIndex && hasRelated) {
                                  final label = filtered.isEmpty
                                      ? 'Related Products (no direct matches)'
                                      : 'Related Products';
                                  return Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                                    child: Text(
                                      label,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.textSecondary,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  );
                                }
                                // Related product
                                final p = related[i - relatedOffset];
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
