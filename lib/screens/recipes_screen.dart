import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/shared_widgets.dart';
import '../widgets/highlighted_text.dart';
import '../widgets/nav_highlight.dart';
import '../services/supabase_service.dart';
import '../models/filter_state.dart';
import 'category_screen.dart';
import 'recipe_detail_screen.dart';
import 'shop_screen.dart';
import 'product_detail_screen.dart';
class RecipesScreen extends StatefulWidget {
  const RecipesScreen({super.key});

  // Static callback so other screens can trigger a reload
  static VoidCallback? _reloadCallback;
  static void reload() => _reloadCallback?.call();

  // Static callback for applying filters from Category screen
  static void Function(FilterState)? _applyFiltersCallback;

  // What the user has searched for on this page. It is kept while they visit
  // other pages and stays until they press Clear (or remove the search words
  // one by one), or a new Find search replaces it.
  static FilterState _savedFilters = const FilterState();
  static List<String> _savedTerms = <String>[];
  static String _savedQuery = '';

  /// A new Find search: it replaces everything this page was showing,
  /// including the search words the user had added here.
  static void applyFilters(FilterState fs) {
    _savedFilters = fs;
    _savedTerms = <String>[];
    _savedQuery = '';
    _applyFiltersCallback?.call(fs);
  }

  /// The Find page was cleared: clear everything this page was keeping too.
  static void clearAll() => applyFilters(const FilterState());

  @override
  State<RecipesScreen> createState() => _RecipesScreenState();
}

class _RecipesScreenState extends State<RecipesScreen>
    with SingleTickerProviderStateMixin {
  // ── Legacy multi-select filter strings (kept for search chips) ────────────
  String _selectedType        = '';
  String _selectedOrgan       = '';
  String _selectedCountry     = '';
  String _selectedHerb        = '';
  int _minValidation  = 0;
  int _minTraditional = 0;
  int _minUserRating  = 0;
  String _difficulty  = 'All';

  // ── Cascading dropdowns (mirror CategoryScreen logic) ────────────────────
  String? _selCategory;
  String? _selSubcategory;
  String? _selIllness;
  String? _selSymptom;
  // ── Filter-matrix rows (loaded once, drives cascading options) ───────────
  List<Map<String, dynamic>> _matrixRows = [];

  // ── Derived cascading options (same logic as CategoryScreen) ─────────────
  List<String> get _catOptions =>
      _sorted(_matrixRows.map((r) => r['category'].toString()).toSet());

  List<String> get _subOptions {
    var rows = _matrixRows;
    if (_selCategory != null) rows = rows.where((r) => r['category'] == _selCategory).toList();
    return _sorted(rows.map((r) => r['subcategory'].toString()).toSet());
  }

  List<String> get _illnessOptions {
    var rows = _matrixRows;
    if (_selCategory    != null) rows = rows.where((r) => r['category']    == _selCategory).toList();
    if (_selSubcategory != null) rows = rows.where((r) => r['subcategory'] == _selSubcategory).toList();
    return _sorted(rows.map((r) => r['illness'].toString()).toSet());
  }

  List<String> get _symptomOptions {
    var rows = _matrixRows;
    if (_selCategory    != null) rows = rows.where((r) => r['category']    == _selCategory).toList();
    if (_selSubcategory != null) rows = rows.where((r) => r['subcategory'] == _selSubcategory).toList();
    if (_selIllness     != null) rows = rows.where((r) => r['illness']     == _selIllness).toList();
    return _sorted(rows.map((r) => r['symptom'].toString()).toSet());
  }

  List<String> _sorted(Set<String> items) =>
      items.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  bool get _hasMatrixFilter =>
      _selCategory != null || _selSubcategory != null ||
      _selIllness  != null || _selSymptom     != null;

  // ── Remedy counts per dropdown option (same as CategoryScreen) ───────────
  String _norm(dynamic v) => (v ?? '').toString().trim().toLowerCase();

  int _countForCategory(String cat) =>
      _allRemedies.where((r) => _norm(r['filter_category']) == _norm(cat)).length;

  int _countForSubcategory(String sub) {
    var rems = _allRemedies;
    if (_selCategory != null) rems = rems.where((r) => _norm(r['filter_category']) == _norm(_selCategory)).toList();
    return rems.where((r) => _norm(r['filter_subcategory']) == _norm(sub)).length;
  }

  int _countForIllness(String ill) {
    var rems = _allRemedies;
    if (_selCategory    != null) rems = rems.where((r) => _norm(r['filter_category'])    == _norm(_selCategory)).toList();
    if (_selSubcategory != null) rems = rems.where((r) => _norm(r['filter_subcategory']) == _norm(_selSubcategory)).toList();
    return rems.where((r) => _norm(r['filter_illness']) == _norm(ill)).length;
  }

  int _countForSymptom(String sym) {
    var rems = _allRemedies;
    if (_selCategory    != null) rems = rems.where((r) => _norm(r['filter_category'])    == _norm(_selCategory)).toList();
    if (_selSubcategory != null) rems = rems.where((r) => _norm(r['filter_subcategory']) == _norm(_selSubcategory)).toList();
    if (_selIllness     != null) rems = rems.where((r) => _norm(r['filter_illness'])     == _norm(_selIllness)).toList();
    return rems.where((r) {
      final syms = r['filter_symptoms'];
      if (syms is List) return syms.any((s) => _norm(s) == _norm(sym));
      return false;
    }).length;
  }

  // ── Search ────────────────────────────────────────────────────────────────
  String _searchQuery = '';
  final ScrollController _scrollController = ScrollController();
  List<String> _searchTerms = [];
  FilterState _activeFilters = const FilterState();
  bool _loading = true;
  String _encouragement = '';
  double _discountPct = 0;
  final TextEditingController _searchController = TextEditingController();

  // ── Data ──────────────────────────────────────────────────────────────────
  List<Map<String, dynamic>> _allRemedies = [];
  // Junction table: remedy_id → list of extra filter groups
  Map<String, List<Map<String, dynamic>>> _filterGroupsByRemedyId = {};
  Map<String, Set<String>> _remedyProductIds = {};
  // True once the product links have been read. Until then (or if reading them
  // fails) the Buy buttons stay on; afterwards a button is greyed out when the
  // remedy has no component / remedy product linked.
  bool _linksLoaded = false;
  // Legacy flat lists (kept for herb/organ/country dropdowns)
  List<String> _organs     = ['All'];
  List<String> _countries  = ['All'];
  List<String> _herbs      = ['All'];

  @override
  void initState() {
    super.initState();
    // Pick up what the user had here when they left this page
    _activeFilters = RecipesScreen._savedFilters;
    _searchTerms = List<String>.of(RecipesScreen._savedTerms);
    _searchQuery = RecipesScreen._savedQuery;
    _searchController.text = _searchQuery;
    RecipesScreen._applyFiltersCallback = (fs) {
      if (!mounted) return;
      setState(() {
        _activeFilters = fs;
        _searchTerms = <String>[];
        _searchQuery = '';
        _searchController.clear();
      });
    };
    RecipesScreen._reloadCallback = _loadData;
    _runPulse();
    _loadData();
    _loadDiscount();
    SupabaseService.getAppContent('home_encouragement').then((text) {
      if (mounted) setState(() => _encouragement = text);
    });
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

  @override
  void dispose() {
    // Keep the search for when the user comes back to this page
    RecipesScreen._savedFilters = _activeFilters;
    RecipesScreen._savedTerms = List<String>.of(_searchTerms);
    RecipesScreen._savedQuery = _searchQuery;
    RecipesScreen._reloadCallback = null;
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ── A–Z bar ───────────────────────────────────────────────────────────────
  // The list only builds the cards near the screen, and the cards differ in
  // height (long names and extra badges wrap), so where a letter starts cannot
  // be worked out from a fixed card height. Every card gets a key instead.
  // A tap moves the list close to the wanted card, repeats using the real card
  // heights until that card has been built, then slides it to the top edge.
  final Map<int, GlobalKey> _cardKeys = {};
  int _letterJump = 0; // changes on every tap, so an older jump stops itself

  GlobalKey _cardKey(int index) =>
      _cardKeys.putIfAbsent(index, () => GlobalKey());

  void _scrollToRemedy(int index) {
    if (!_scrollController.hasClients) return;
    final int jump = ++_letterJump;
    if (index <= 0) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
      return;
    }
    _stepToRemedy(index, jump, 0);
  }

  void _stepToRemedy(int index, int jump, int attempt) {
    if (!mounted || jump != _letterJump || !_scrollController.hasClients) return;

    // The wanted card has been built (on screen or just beside it):
    // slide it to the top edge.
    final BuildContext? wanted = _cardKeys[index]?.currentContext;
    if (wanted != null) {
      Scrollable.ensureVisible(
        wanted,
        alignment: 0.0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
      return;
    }
    if (attempt >= 10) return;

    // Which cards are built right now, and how tall are they?
    int first = -1;
    int count = 0;
    double total = 0;
    for (final MapEntry<int, GlobalKey> e in _cardKeys.entries) {
      final double? h = e.value.currentContext?.size?.height;
      if (h == null) continue;
      if (first < 0 || e.key < first) first = e.key;
      total += h;
      count++;
    }

    void lookAgainAfterNextFrame() {
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _stepToRemedy(index, jump, attempt + 1));
    }

    if (count == 0) {
      lookAgainAfterNextFrame();
      return;
    }

    // Move by the number of cards still in between, using their average height.
    // The first built card sits in the spare area above the screen, so the card
    // at the top edge is about the second one.
    final ScrollPosition pos = _scrollController.position;
    final int atTop = first == 0 ? 0 : first + 1;
    final double goal = (pos.pixels + (index - atTop) * (total / count))
        .clamp(pos.minScrollExtent, pos.maxScrollExtent)
        .toDouble();
    if ((goal - pos.pixels).abs() < 1) return;
    _scrollController.jumpTo(goal);
    lookAgainAfterNextFrame();
  }

  Future<void> _runPulse() async {
    for (int i = 0; i < 2; i++) {
      if (!mounted) return;
      if (!mounted) return;
    }
  }

  // Lightweight refresh - only reload remedies, keep filters/lookups cached
  Future<void> _refreshRemediesOnly() async {
    try {
      final remedies = await SupabaseService.getRemedies();
      final products = await _loadAllProductsForFlags();
      if (!mounted) return;
      setState(() {
        _allRemedies = remedies.map((r) => {
          ...r,
          '_has_component': products.any((p) => (p['linked_remedy_id']?.toString() == r['id']?.toString() || _remedyProductIds[r['id']?.toString()]?.contains(p['id']?.toString()) == true) && p['type'] == 'Component'),
          '_has_remedy':    products.any((p) => (p['linked_remedy_id']?.toString() == r['id']?.toString() || _remedyProductIds[r['id']?.toString()]?.contains(p['id']?.toString()) == true) && p['type'] == 'Remedy'),
        }).toList();
      });
    } catch (_) {}
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      // ── 2 queries instead of 11: remedies + filter matrix ────────────────
      final results = await Future.wait<dynamic>([
        SupabaseService.getRemedies(),
        _loadFilterMatrix(),
      ]);

      if (!mounted) return;
      final remedies = results[0] as List<Map<String, dynamic>>;
      setState(() {
        _allRemedies = remedies.map((r) => {...r,
          '_has_component': false, // filled in by background product load
          '_has_remedy':    false,
        }).toList();
        _linksLoaded = false;
        // Derive organs/countries/herbs from loaded remedies (no extra queries)
        final orgSet  = remedies.map((r) => (r['organ_name'] ?? '').toString().trim()).where((v) => v.isNotEmpty).toSet();
        final ctrySet = remedies.map((r) => (r['origin']     ?? '').toString().trim()).where((v) => v.isNotEmpty).toSet();
        final herbSet = remedies.map((r) => (r['component']  ?? '').toString().trim()).where((v) => v.isNotEmpty).toSet();
        _organs    = ['All', ...orgSet.toList()..sort()];
        _countries = ['All', ...ctrySet.toList()..sort()];
        _herbs     = ['All', ...herbSet.toList()..sort()];
        _loading = false;
      });

      // Load products and junction-table filter groups in the background
      _loadProductsBackground();
      _loadFilterGroups();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Loads filter_matrix with pagination (same as CategoryScreen).
  Future<List<Map<String, dynamic>>> _loadFilterMatrix() async {
    final List<Map<String, dynamic>> all = [];
    int from = 0;
    const pageSize = 1000;
    while (true) {
      final page = await SupabaseService.supabase
          .from('filter_matrix')
          .select('category, subcategory, illness, symptom')
          .order('category').order('subcategory').order('illness').order('symptom')
          .range(from, from + pageSize - 1);
      final pageList = List<Map<String, dynamic>>.from(page);
      all.addAll(pageList);
      if (pageList.length < pageSize) break;
      from += pageSize;
    }
    if (mounted) setState(() => _matrixRows = all);
    return all;
  }

  /// Background product load — does NOT block the initial screen render.
  Future<void> _loadProductsBackground() async {
    try {
      final products = await _loadAllProductsForFlags();
      final rpList = await _loadAllRemedyProductLinks();
      final Map<String, Set<String>> rpMap = {};
      for (final rp in rpList) {
        final rid = rp['remedy_id']?.toString() ?? '';
        final pid = rp['product_id']?.toString() ?? '';
        rpMap.putIfAbsent(rid, () => <String>{}).add(pid);
      }
      if (!mounted) return;
      setState(() {
        _remedyProductIds = rpMap;
        _linksLoaded = true;
        _allRemedies = _allRemedies.map((r) => {
          ...r,
          '_has_component': products.any((p) =>
              (p['linked_remedy_id']?.toString() == r['id']?.toString() ||
               rpMap[r['id']?.toString()]?.contains(p['id']?.toString()) == true) &&
              p['type'] == 'Component'),
          '_has_remedy': products.any((p) =>
              (p['linked_remedy_id']?.toString() == r['id']?.toString() ||
               rpMap[r['id']?.toString()]?.contains(p['id']?.toString()) == true) &&
              p['type'] == 'Remedy'),
        }).toList();
      });
    } catch (_) {}
  }

  /// Every active product, but only the three fields this list needs. One
  /// request is capped by the server (1,000 rows by default), so read it page
  /// by page; a single request can silently miss rows.
  Future<List<Map<String, dynamic>>> _loadAllProductsForFlags() async {
    final List<Map<String, dynamic>> all = [];
    int from = 0;
    const pageSize = 1000;
    while (true) {
      final page = await SupabaseService.supabase
          .from('products')
          .select('id, type, linked_remedy_id')
          .eq('active', true)
          .order('id')
          .range(from, from + pageSize - 1);
      final pageList = List<Map<String, dynamic>>.from(page);
      if (pageList.isEmpty) break;
      all.addAll(pageList);
      from += pageList.length; // the server may return fewer rows than asked for
    }
    return all;
  }

  /// Every remedy <-> product link, read page by page (same reason as above).
  Future<List<Map<String, dynamic>>> _loadAllRemedyProductLinks() async {
    final List<Map<String, dynamic>> all = [];
    int from = 0;
    const pageSize = 1000;
    while (true) {
      final page = await SupabaseService.supabase
          .from('remedy_products')
          .select('remedy_id, product_id')
          .order('id')
          .range(from, from + pageSize - 1);
      final pageList = List<Map<String, dynamic>>.from(page);
      if (pageList.isEmpty) break;
      all.addAll(pageList);
      from += pageList.length;
    }
    return all;
  }

  /// Load extra filter memberships from the junction table (fire-and-forget).
  Future<void> _loadFilterGroups() async {
    try {
      final data = await SupabaseService.supabase
          .from('remedy_filter_groups')
          .select('remedy_id, filter_category, filter_subcategory, filter_illness, filter_symptoms');
      final map = <String, List<Map<String, dynamic>>>{};
      for (final row in List<Map<String, dynamic>>.from(data)) {
        final rid = row['remedy_id']?.toString() ?? '';
        if (rid.isEmpty) continue;
        map.putIfAbsent(rid, () => []).add(row);
      }
      if (mounted) setState(() => _filterGroupsByRemedyId = map);
    } catch (_) {}
  }

  /// Returns true if [filterRow] (a remedy or junction row with filter_* fields)
  /// matches the given [FilterState].
  bool _filterRowMatchesState(Map<String, dynamic> filterRow, FilterState fs) {
    if (fs.category != null &&
        (filterRow['filter_category'] ?? '').toString().toLowerCase() != fs.category!.toLowerCase()) return false;
    if (fs.subcategory != null &&
        (filterRow['filter_subcategory'] ?? '').toString().toLowerCase() != fs.subcategory!.toLowerCase()) return false;
    if (fs.illness != null &&
        (filterRow['filter_illness'] ?? '').toString().toLowerCase() != fs.illness!.toLowerCase()) return false;
    if (fs.symptom != null) {
      final rawSyms = filterRow['filter_symptoms'];
      final syms = rawSyms is List
          ? rawSyms.map((s) => s.toString().toLowerCase().trim()).toList()
          : <String>[];
      if (!syms.any((s) => s == fs.symptom!.toLowerCase().trim())) return false;
    }
    return true;
  }

  /// Returns true if [filterRow] matches the in-screen cascading dropdown selections.
  bool _filterRowMatchesDropdowns(Map<String, dynamic> filterRow) {
    if (_selCategory != null &&
        (filterRow['filter_category'] ?? '').toString().toLowerCase() != _selCategory!.toLowerCase()) return false;
    if (_selSubcategory != null &&
        (filterRow['filter_subcategory'] ?? '').toString().toLowerCase() != _selSubcategory!.toLowerCase()) return false;
    if (_selIllness != null &&
        (filterRow['filter_illness'] ?? '').toString().toLowerCase() != _selIllness!.toLowerCase()) return false;
    if (_selSymptom != null) {
      final rawSyms = filterRow['filter_symptoms'];
      final syms = rawSyms is List
          ? rawSyms.map((s) => s.toString().toLowerCase().trim()).toList()
          : <String>[];
      if (!syms.any((s) => s == _selSymptom!.toLowerCase().trim())) return false;
    }
    return true;
  }

  // Multi-select filter match: true if no filter is set, or if ANY selected
  // chip overlaps with ANY value already on the remedy (remedy fields may
  // themselves hold several comma-separated values).
  bool _matchesMulti(dynamic remedyValue, String selectedCsv) {
    if (selectedCsv.trim().isEmpty) return true;
    final remedyItems = (remedyValue ?? '').toString()
        .split(RegExp(r'[,;]')).map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty).toSet();
    final selectedItems = selectedCsv
        .split(RegExp(r'[,;]')).map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty);
    return selectedItems.any((s) => remedyItems.contains(s));
  }

  /// What the user searched for here (pinned words + what is typed), marked
  /// in the remedy cards and on the remedy page.
  List<String> get _highlightTerms =>
      <String>[..._searchTerms, ...searchHighlightTerms(_searchQuery)];

  List<Map<String, dynamic>> get _filtered {
    return _allRemedies.where((r) {
      final component   = (r['component'] ?? '').toString().toLowerCase();
      final category    = (r['category_name'] ?? '').toString();

      // ── Filter matrix filters from Category screen ───────────────────────
      if (!_activeFilters.isEmpty) {
        // Check primary filter fields; if no match, check junction table groups
        if (!_filterRowMatchesState(r, _activeFilters)) {
          final groups = _filterGroupsByRemedyId[r['id']?.toString()] ?? [];
          if (!groups.any((g) => _filterRowMatchesState(g, _activeFilters))) return false;
        }
      }

      // ── In-screen cascading dropdown filters (same field matching) ───────
      if (_hasMatrixFilter) {
        if (!_filterRowMatchesDropdowns(r)) {
          final groups = _filterGroupsByRemedyId[r['id']?.toString()] ?? [];
          if (!groups.any((g) => _filterRowMatchesDropdowns(g))) return false;
        }
      }

      // Live search field  filters as you type
      if (_searchQuery.isNotEmpty) {
        final terms = _searchQuery.split(RegExp(r'[;\s]+')).map((t) => t.trim().toLowerCase()).where((t) => t.isNotEmpty).toList();
        final fields = [r['name'], component, r['illness_name'], r['category_name'], r['sub_category_name'], r['symptom_name'], r['organ_name'], r['origin'], r['function'], r['mechanism'], r['constituent']]
            .map((v) => (v ?? '').toString().toLowerCase()).toList();
        final matches = terms.any((term) => fields.any((field) => field.contains(term)));
        if (!matches) return false;
      }
      // Committed search terms  ALL must match (AND logic)
      for (final term in _searchTerms) {
        final q = term.toLowerCase();
        final matches =
          (r['name']             ?? '').toString().toLowerCase().contains(q) ||
          component.contains(q) ||
          (r['illness_name']     ?? '').toString().toLowerCase().contains(q) ||
          (r['category_name']    ?? '').toString().toLowerCase().contains(q) ||
          (r['sub_category_name']?? '').toString().toLowerCase().contains(q) ||
          (r['symptom_name']     ?? '').toString().toLowerCase().contains(q) ||
          (r['organ_name']       ?? '').toString().toLowerCase().contains(q) ||
          (r['origin']           ?? '').toString().toLowerCase().contains(q) ||
          (r['function']         ?? '').toString().toLowerCase().contains(q) ||
          (r['mechanism']        ?? '').toString().toLowerCase().contains(q) ||
          (r['constituent']      ?? '').toString().toLowerCase().contains(q);
        if (!matches) return false;
      }

      if (!_matchesMulti(r['type'], _selectedType)) return false;
      if (_selectedHerb.trim().isNotEmpty &&
          !_selectedHerb.split(RegExp(r'[,;]')).map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty)
              .any((s) => component.contains(s))) return false;
      if (!_matchesMulti(r['organ_name'], _selectedOrgan)) return false;
      if (!_matchesMulti(r['origin'], _selectedCountry)) return false;
      if (_minValidation  > 0 && (r['validation_level']  ?? 0) < _minValidation) return false;
      if (_minTraditional > 0 && (r['tradition_rating']  ?? 0) < _minTraditional) return false;
      if (_minUserRating  > 0 && ((r['avg_user_rating']  ?? 0.0) as num) < _minUserRating) return false;
      if (_difficulty != 'All' && (r['difficulty'] ?? '').toString().toLowerCase() != _difficulty.toLowerCase()) return false;
      return true;
    }).toList()
      ..sort((a, b) {
        final filtered = !_activeFilters.isEmpty || _hasMatrixFilter;
        if (filtered) {
          // Highest validation_level first; name alphabetically as tiebreaker
          final lvlA = (a['validation_level'] ?? 0) as int;
          final lvlB = (b['validation_level'] ?? 0) as int;
          if (lvlB != lvlA) return lvlB.compareTo(lvlA);
        }
        return (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString());
      });
  }

  List<String> get _activeChips {
    final chips = <String>[];
    for (final t in _searchTerms) chips.add('Search: $t x');
    if (_searchQuery.isNotEmpty) chips.add('Search: $_searchQuery x');
    for (final v in _splitCsv(_selectedType))   chips.add('$v x');
    for (final v in _splitCsv(_selectedHerb))   chips.add('$v x');
    for (final v in _splitCsv(_selectedOrgan))  chips.add('$v x');
    for (final v in _splitCsv(_selectedCountry))chips.add('$v x');
    if (_minValidation  > 0) chips.add('Validation $_minValidation+ x');
    if (_minTraditional > 0) chips.add('Traditional $_minTraditional+ x');
    if (_minUserRating  > 0) chips.add('Rating $_minUserRating+ x');
    if (_difficulty != 'All') chips.add('$_difficulty x');
    return chips;
  }

  List<String> _splitCsv(String csv) => csv
      .split(RegExp(r'[,;]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  String _removeFromCsv(String csv, String item) =>
      _splitCsv(csv).where((e) => e != item).join(', ');

  void _removeChip(String chip) {
    if (!mounted) return;
    setState(() {
      if (chip.startsWith('Search: ')) {
        // The chip text is 'Search: <word> x'. Cut off 'Search: ' in front and
        // ' x' at the end to get the pinned word back. The old cut (4 and 3) took
        // the wrong letters, so a word pinned with Enter was never found and its
        // chip would not close.
        final term = chip.substring('Search: '.length, chip.length - 2);
        if (_searchTerms.contains(term)) _searchTerms.remove(term);
        else { _searchQuery = ''; _searchController.clear(); }
        return;
      }
      if (chip.startsWith('Validation'))  { _minValidation = 0; return; }
      if (chip.startsWith('Traditional')) { _minTraditional = 0; return; }
      if (chip.startsWith('Rating'))      { _minUserRating = 0; return; }
      if (chip == '$_difficulty x')       { _difficulty = 'All'; return; }

      final item = chip.substring(0, chip.length - 2);
      if (_splitCsv(_selectedType).contains(item))    { _selectedType    = _removeFromCsv(_selectedType, item);    return; }
      if (_splitCsv(_selectedHerb).contains(item))    { _selectedHerb    = _removeFromCsv(_selectedHerb, item);    return; }
      if (_splitCsv(_selectedOrgan).contains(item))   { _selectedOrgan   = _removeFromCsv(_selectedOrgan, item);   return; }
      if (_splitCsv(_selectedCountry).contains(item)) { _selectedCountry = _removeFromCsv(_selectedCountry, item); return; }
    });
  }

  void _goToProduct(BuildContext context, Map<String, dynamic> remedy, bool isHerb) {
    final componentStr = (remedy['component'] ?? '').toString();
    // The Shop needs the type exactly as the database keeps it ('Component' or
    // 'Remedy'), not the names shown on screen; with those the filter never
    // switched on and the Shop listed every kind of product.
    final type = isHerb ? 'Component' : 'Remedy';
    // 3 = the Shop item of the bottom menu is marked while this page is open
    NavHighlight.push(context, 3, MaterialPageRoute(
      builder: (_) => ShopScreen(
        initialSearch: componentStr,
        initialType: type,
      )));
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
                  title: 'Herbal Remedies',
                  subtitle: '${_filtered.length} herbal remedies - evidence-rated',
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
            if (_encouragement.isNotEmpty)
              EncouragementBanner(text: _encouragement),
            const SizedBox(height: 12),
            // Active filter chips from Category screen
            if (!_activeFilters.isEmpty)
              _ActiveFilterBar(
                filters: _activeFilters,
                onEdit: () async {
                  // This is the Find page: 1 = the Find item of the menu is marked
                  final result = await NavHighlight.push<FilterState>(
                    context,
                    1,
                    MaterialPageRoute<FilterState>(builder: (_) => CategoryScreen(initialFilters: _activeFilters)),
                  );
                  if (result != null && mounted) setState(() => _activeFilters = result);
                },
                onClear: () => setState(() => _activeFilters = const FilterState()),
                onRemoveTier: (tier) {
                  setState(() {
                    switch (tier) {
                      case 1: _activeFilters = _activeFilters.withoutBelow(0); break;
                      case 2: _activeFilters = _activeFilters.copyWith(clearSubcategory: true, clearIllness: true, clearSymptom: true); break;
                      case 3: _activeFilters = _activeFilters.copyWith(clearIllness: true, clearSymptom: true); break;
                      case 4: _activeFilters = _activeFilters.copyWith(clearSymptom: true); break;
                    }
                  });
                },
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade200),
                    ),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      textInputAction: TextInputAction.search,
                      style: const TextStyle(fontSize: 12),
                      onSubmitted: (v) {
                        final term = v.trim();
                        if (term.isNotEmpty && !_searchTerms.contains(term)) {
                          setState(() {
                            _searchTerms.add(term);
                            _searchQuery = '';
                            _searchController.clear();
                          });
                        } else {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        }
                      },
                      decoration: InputDecoration(
                        hintText: _searchTerms.isEmpty
                            ? 'Search remedies, press Enter to pin filter'
                            : 'Add another filter',
                        hintStyle: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        prefixIcon: const Icon(Icons.search, color: AppColors.textSecondary, size: 20),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? GestureDetector(
                                onTap: () => setState(() { _searchQuery = ''; _searchController.clear(); }),
                                child: const Icon(Icons.close, size: 16, color: AppColors.textSecondary))
                            : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      ),
                    ),
                  ),
                  if (_activeChips.isEmpty && !_hasMatrixFilter)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 2),
                      child: Text(
                        'Type a keyword - press Enter to pin - tap chip to remove',
                        style: TextStyle(fontSize: 10, color: AppColors.textSecondary),
                      ),
                    ),
                ],
              ),
            ),
            // Active chips - always visible
            if (_activeChips.isNotEmpty) ...[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: _activeChips.map((chip) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      label: Text(
                        chip.endsWith(' x') ? chip.substring(0, chip.length - 2) : chip,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.dark),
                      ),
                      backgroundColor: AppColors.primary,
                      deleteIconColor: AppColors.dark,
                      side: BorderSide.none,
                      onDeleted: () => _removeChip(chip),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  )).toList(),
                ),
              ),
            ],
            // Collapsible filter panel + recipe list in one scroll view
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : Stack(
                      children: [
                        RefreshIndicator(
                          onRefresh: _loadData,
                          color: AppColors.primary,
                          child: CustomScrollView(
                            controller: _scrollController,
                            slivers: [
                            const SliverToBoxAdapter(child: SizedBox(height: 12)),
                            // Results count - always shows total and filtered
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: Text(
                                  _filtered.length == _allRemedies.length
                                      ? '${_allRemedies.length} ${_allRemedies.length == 1 ? 'remedy' : 'remedies'} available'
                                      : '${_filtered.length} of ${_allRemedies.length} ${_allRemedies.length == 1 ? 'remedy' : 'remedies'} found',
                                  style: AppTextStyles.caption,
                                ),
                              ),
                            ),
                            const SliverToBoxAdapter(child: SizedBox(height: 8)),
                            // Recipe list
                            if (_filtered.isEmpty)
                              SliverToBoxAdapter(
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(height: 40),
                                      const Text('No remedies match your filters', style: AppTextStyles.caption),
                                      const SizedBox(height: 12),
                                      TextButton.icon(
                                        onPressed: _loadData,
                                        icon: const Icon(Icons.refresh, size: 16),
                                        label: const Text('Refresh'),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            else
                              SliverPadding(
                                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                                sliver: SliverList(
                                  delegate: SliverChildBuilderDelegate(
                                    (context, i) {
                                      final remedy = _filtered[i];
                                      return Padding(
                                        key: _cardKey(i),
                                        padding: const EdgeInsets.only(bottom: 12),
                                        child: _RemedyCardDB(
                                          remedy: remedy,
                                          highlightTerms: _highlightTerms,
                                          onTap: () => Navigator.push(
                                            context,
                                            MaterialPageRoute(builder: (_) => RecipeDetailScreenDB(remedy: remedy, highlightTerms: _highlightTerms)),
                                          ).then((_) => _refreshRemediesOnly()),
                                          hasComponent: remedy['_has_component'] == true,
                                          hasRemedy:    remedy['_has_remedy'] == true,
                                          linksKnown:   _linksLoaded,
                                          onBuyHerb:   () => _goToProduct(context, remedy, true),
                                          onBuyRemedy: () => _goToProduct(context, remedy, false),
                                        ),
                                      );
                                    },
                                    childCount: _filtered.length,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    // A-Z index slider
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: 20,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ#'.split('');
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: letters.map((letter) {
                              final hasMatch = _filtered.any((r) {
                                final name = (r['name'] ?? '').toString().toUpperCase();
                                if (letter == '#') return name.isNotEmpty && !RegExp(r'[A-Z]').hasMatch(name[0]);
                                return name.startsWith(letter);
                              });
                              return Expanded(
                                child: GestureDetector(
                                  onTap: () {
                                    final idx = _filtered.indexWhere((r) {
                                      final name = (r['name'] ?? '').toString().toUpperCase();
                                      if (letter == '#') return name.isNotEmpty && !RegExp(r'[A-Z]').hasMatch(name[0]);
                                      return name.startsWith(letter);
                                    });
                                    if (idx >= 0) _scrollToRemedy(idx);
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
                ),
            ),
          ],
        ),
      ),
    );
  }

}


// ── _RecipesDropdown — identical behaviour to CategoryScreen's _Dropdown ───
// Dark-background styling (white text) — panel sits on AppColors.dark, same as
// AppColors.dark, same as the CategoryScreen table header.
class _RecipesDropdown extends StatelessWidget {
  final String label;
  final String? value;
  final List<String> items;
  final ValueChanged<String?> onChanged;
  final bool enabled;
  final Map<String, int> counts;

  const _RecipesDropdown({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.enabled = true,
    this.counts = const {},
  });

  void _showSearch(BuildContext context) {
    final searchCtrl = TextEditingController();
    List<String> filtered = List.from(items);
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          title: Text('Select $label',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          content: SizedBox(
            width: double.maxFinite,
            height: 400,
            child: Column(children: [
              TextField(
                controller: searchCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Search $label...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 12),
                onChanged: (q) => setDlg(() {
                  filtered = items
                      .where((s) => s.toLowerCase().contains(q.toLowerCase()))
                      .toList();
                }),
              ),
              const SizedBox(height: 4),
              InkWell(
                onTap: () { onChanged(null); Navigator.pop(ctx); },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  child: Row(children: [
                    const Icon(Icons.clear, size: 14, color: AppColors.textSecondary),
                    const SizedBox(width: 6),
                    Text('All $label',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  ]),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (_, i) => InkWell(
                    onTap: () { onChanged(filtered[i]); Navigator.pop(ctx); },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                      child: Row(children: [
                        if (value == filtered[i]) ...[
                          const Icon(Icons.check, size: 14, color: AppColors.primary),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(filtered[i],
                              style: TextStyle(
                                fontSize: 12,
                                color: value == filtered[i] ? AppColors.primary : AppColors.dark,
                                fontWeight: value == filtered[i] ? FontWeight.w600 : FontWeight.normal,
                              )),
                        ),
                        if (counts.containsKey(filtered[i]))
                          Text('${counts[filtered[i]] ?? 0}',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.red, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveValue = (value != null && items.contains(value)) ? value : null;
    final textColor = effectiveValue != null ? AppColors.primary : Colors.white70;
    return GestureDetector(
      onTap: enabled ? () => _showSearch(context) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(children: [
          Expanded(
            child: Text(
              effectiveValue ?? label,
              style: TextStyle(
                fontSize: 10,
                color: enabled ? textColor : Colors.white38,
                fontWeight: effectiveValue != null ? FontWeight.w700 : FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Icon(Icons.keyboard_arrow_down, size: 12,
              color: enabled ? Colors.white70 : Colors.white38),
        ]),
      ),
    );
  }
}

// -- Tappable Star Filter Row ----------------------------------------------


class _RemedyCardDB extends StatelessWidget {
  final Map<String, dynamic> remedy;
  final VoidCallback onTap;
  final VoidCallback onBuyHerb;
  final VoidCallback onBuyRemedy;
  final bool hasComponent;   // a component product is linked to this remedy
  final bool hasRemedy;      // a remedy product is linked to this remedy
  final bool linksKnown;     // hasComponent / hasRemedy have been worked out
  final List<String> highlightTerms;

  const _RemedyCardDB({
    required this.remedy,
    required this.onTap,
    required this.onBuyHerb,
    required this.onBuyRemedy,
    this.hasComponent = false,
    this.hasRemedy = false,
    this.linksKnown = false,
    this.highlightTerms = const <String>[],
  });

  // A switched-off button does nothing at all: without this, a tap on it would
  // fall through to the card and open the remedy page.
  Widget _inertIf(bool off, Widget button) => off
      ? GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}, child: button)
      : button;

  Widget _buildRatingRow(String label, int stars, {bool showNumber = false, String number = ''}) {
    return Row(children: [
      SizedBox(width: 70, child: Text(label, style: AppTextStyles.label)),
      ...List.generate(5, (i) => Icon(
        i < stars ? Icons.star : Icons.star_border,
        size: 13,
        color: i < stars ? AppColors.starColor : Colors.grey.shade300,
      )),
      if (showNumber) ...[const SizedBox(width: 4), Text(number, style: AppTextStyles.caption)],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final name       = remedy['name'] ?? '';
    final component  = remedy['component'] ?? '';
    final origin     = remedy['origin'] ?? '';
    final category   = remedy['category_name'] ?? remedy['category'] ?? '';
    final tradition  = (remedy['tradition_rating'] ?? 0) as int;
    final validation = (remedy['validation_level'] ?? 1) as int;
    final rating     = ((remedy['avg_user_rating'] ?? 0.0) as num).toDouble();
    final votes      = (remedy['total_votes'] ?? 0) as int;
    final difficulty = remedy['difficulty'] ?? '';
    final imageUrl   = remedy['image_url'] ?? '';
    // Greyed out when nothing is linked to buy (only once the links are known)
    final canBuyHerb   = !linksKnown || hasComponent;
    final canBuyRemedy = !linksKnown || hasRemedy;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6)],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Name always on top - full width so long names wrap freely
            HighlightedText(
                text: name.toString(),
                terms: highlightTerms,
                style: AppTextStyles.heading3,
                softWrap: true),
            const SizedBox(height: 6),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Left - description
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        HighlightedText(
                            text: '$component${origin.isNotEmpty ? ' - $origin' : ''}',
                            terms: highlightTerms,
                            style: AppTextStyles.caption),
                        const SizedBox(height: 8),
                        _buildRatingRow('Traditional', tradition),
                        const SizedBox(height: 4),
                        _buildRatingRow('Validation', validation),
                        const SizedBox(height: 4),
                        _buildRatingRow('User rating', rating.round(),
                            showNumber: true, number: '${rating.toStringAsFixed(1)} - $votes votes'),
                        const SizedBox(height: 8),
                        Wrap(spacing: 6, runSpacing: 4, children: [
                          TagBadge(label: 'Level $validation', color: AppColors.levelBadge),
                          if (difficulty.isNotEmpty)
                            TagBadge(label: difficulty, color: AppColors.lightGreen, textColor: Colors.green.shade700),
                          if (category.isNotEmpty)
                            TagBadge(
                              label: category,
                              color: category == 'Cancer' ? const Color(0xFFFFECB3) : AppColors.lightYellow,
                              textColor: category == 'Cancer' ? Colors.orange.shade800 : AppColors.dark,
                            ),
                          if ((remedy['efficacy'] ?? 0) > 0)
                            TagBadge(
                              label: '${remedy['efficacy']}% efficacy',
                              color: const Color(0xFFE8F5E9),
                              textColor: Color(0xFF2E7D32),
                            ),
                        ]),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Right - image stretches full height
                  RemedyImage(
                    url: imageUrl,
                    width: 120,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // A Buy button is greyed out and cannot be pressed when nothing is
            // linked to buy. (Only once the links are known: until then both stay on.)
            Row(children: [
              Expanded(
                child: _inertIf(!canBuyHerb, OutlinedButton(
                  onPressed: canBuyHerb ? onBuyHerb : null,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    side: BorderSide(color: canBuyHerb ? AppColors.dark : Colors.grey.shade300),
                  ),
                  child: Text('Buy Component',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                      color: canBuyHerb ? AppColors.dark : Colors.grey.shade400)),
                )),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _inertIf(!canBuyRemedy, ElevatedButton(
                  onPressed: canBuyRemedy ? onBuyRemedy : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.dark,
                    disabledBackgroundColor: Colors.grey.shade200,
                    disabledForegroundColor: Colors.grey.shade400,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  child: const Text('Buy Remedy', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                )),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

// -- Rating Row ------------------------------------------------------------

class _RatingRow extends StatelessWidget {
  final String label;
  final int stars;
  final int max;
  final bool showNumber;
  final String number;

  const _RatingRow({
    required this.label,
    required this.stars,
    required this.max,
    this.showNumber = false,
    this.number = '',
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 70, child: Text(label, style: AppTextStyles.label)),
        ...List.generate(max, (i) => Icon(
          i < stars ? Icons.star : Icons.star_border,
          size: 13,
          color: i < stars ? AppColors.starColor : Colors.grey.shade300,
        )),
        if (showNumber) ...[
          const SizedBox(width: 4),
          Text(number, style: AppTextStyles.caption),
        ],
      ],
    );
  }
}












// - Active Filter Bar --------------------------------------------------------
class _ActiveFilterBar extends StatelessWidget {
  final FilterState filters;
  final VoidCallback onEdit;
  final VoidCallback onClear;
  final ValueChanged<int> onRemoveTier;

  const _ActiveFilterBar({
    required this.filters,
    required this.onEdit,
    required this.onClear,
    required this.onRemoveTier,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.dark,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (filters.category != null)
                  _chip(filters.category!, () => onRemoveTier(1)),
                if (filters.subcategory != null)
                  _chip(filters.subcategory!, () => onRemoveTier(2)),
                if (filters.illness != null)
                  _chip(filters.illness!, () => onRemoveTier(3)),
                if (filters.symptom != null)
                  _chip(filters.symptom!, () => onRemoveTier(4)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: onEdit,
            child: const Text('Back to Find',
                style: TextStyle(fontSize: 11, color: Colors.red, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: onClear,
            icon: const Icon(Icons.close, size: 14, color: AppColors.primary),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, VoidCallback onRemove) => Container(
    padding: const EdgeInsets.only(left: 8, top: 3, bottom: 3),
    decoration: BoxDecoration(
      color: AppColors.primary.withOpacity(0.15),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.primary.withOpacity(0.4)),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(fontSize: 10, color: AppColors.primary)),
      GestureDetector(
        onTap: onRemove,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Icon(Icons.close, size: 12, color: AppColors.primary),
        ),
      ),
    ]),
  );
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
