import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../services/supabase_service.dart';

class AdminLoginLogScreen extends StatefulWidget {
  const AdminLoginLogScreen({super.key});
  @override
  State<AdminLoginLogScreen> createState() => _AdminLoginLogScreenState();
}

class _AdminLoginLogScreenState extends State<AdminLoginLogScreen>
    with SingleTickerProviderStateMixin {
  List<Map<String, dynamic>> _logs     = [];
  List<Map<String, dynamic>> _filtered = [];
  // per-user summary: email → {count, lastLogin}
  List<Map<String, dynamic>> _summary         = [];
  List<Map<String, dynamic>> _filteredSummary = [];

  bool _loading = true;
  String _search = '';
  final _searchController = TextEditingController();
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await SupabaseService.supabase
          .from('user_login_log')
          .select('id, user_id, email, logged_at, platform')
          .order('logged_at', ascending: false)
          .limit(1000);
      if (!mounted) return;

      final logs = List<Map<String, dynamic>>.from(data);

      // Build per-user summary
      final Map<String, Map<String, dynamic>> byEmail = {};
      for (final row in logs) {
        final email = (row['email'] ?? '').toString();
        if (email.isEmpty) continue;
        if (!byEmail.containsKey(email)) {
          byEmail[email] = {'email': email, 'count': 0, 'lastLogin': ''};
        }
        byEmail[email]!['count'] = (byEmail[email]!['count'] as int) + 1;
        final ts = (row['logged_at'] ?? '').toString();
        if (ts.isNotEmpty &&
            ts.compareTo(byEmail[email]!['lastLogin'] as String) > 0) {
          byEmail[email]!['lastLogin'] = ts;
        }
      }
      final summary = byEmail.values.toList()
        ..sort((a, b) =>
            (b['count'] as int).compareTo(a['count'] as int));

      setState(() {
        _logs    = logs;
        _summary = summary;
        _applyFilter();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _applyFilter() {
    if (_search.isEmpty) {
      _filtered        = List.from(_logs);
      _filteredSummary = List.from(_summary);
    } else {
      final q = _search.toLowerCase();
      _filtered = _logs.where((row) =>
          (row['email']    ?? '').toString().toLowerCase().contains(q) ||
          (row['platform'] ?? '').toString().toLowerCase().contains(q)).toList();
      _filteredSummary = _summary.where((row) =>
          (row['email'] ?? '').toString().toLowerCase().contains(q)).toList();
    }
  }

  String _formatDate(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    try {
      final dt = DateTime.parse(raw).toLocal();
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}'
          '  ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return raw;
    }
  }

  int get _totalLogins => _logs.length;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('User login log', style: AppTextStyles.heading3),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_outlined, size: 20),
            tooltip: 'Refresh',
            onPressed: _load,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.dark,
          unselectedLabelColor: AppColors.textSecondary,
          indicatorColor: AppColors.primary,
          labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, fontFamily: 'Lato'),
          tabs: [
            Tab(text: 'By user (${_summary.length})'),
            Tab(text: 'All logins ($_totalLogins)'),
          ],
        ),
      ),
      body: Column(
        children: [
          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search by email…',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _search.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() { _search = ''; _applyFilter(); });
                        })
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                isDense: true,
              ),
              onChanged: (v) => setState(() { _search = v; _applyFilter(); }),
            ),
          ),

          const Divider(height: 1),

          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildSummaryTab(),
                      _buildLogTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // ── Tab 1: per-user count ──────────────────────────────────────────────────
  Widget _buildSummaryTab() {
    if (_filteredSummary.isEmpty) {
      return Center(
        child: Text(
          _search.isEmpty ? 'No login records yet.' : 'No results for "$_search".',
          style: AppTextStyles.body,
        ),
      );
    }
    return ListView.separated(
      itemCount: _filteredSummary.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 16),
      itemBuilder: (_, i) {
        final row   = _filteredSummary[i];
        final email = (row['email'] ?? '—').toString();
        final count = (row['count'] as int?) ?? 0;
        final last  = _formatDate(row['lastLogin']?.toString());
        return ListTile(
          dense: true,
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.primary.withOpacity(0.15),
            child: Text(
              email.isNotEmpty ? email[0].toUpperCase() : '?',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
          ),
          title: Text(email, style: AppTextStyles.body),
          subtitle: Text('Last login: $last', style: AppTextStyles.caption),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.primary.withOpacity(0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count login${count == 1 ? '' : 's'}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.dark,
                fontFamily: 'Lato',
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Tab 2: chronological log ───────────────────────────────────────────────
  Widget _buildLogTab() {
    if (_filtered.isEmpty) {
      return Center(
        child: Text(
          _search.isEmpty ? 'No login records yet.' : 'No results for "$_search".',
          style: AppTextStyles.body,
        ),
      );
    }
    return ListView.separated(
      itemCount: _filtered.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 16),
      itemBuilder: (_, i) {
        final row      = _filtered[i];
        final email    = (row['email']    ?? '—').toString();
        final platform = (row['platform'] ?? 'app').toString();
        final date     = _formatDate(row['logged_at']?.toString());
        return ListTile(
          dense: true,
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: AppColors.primary.withOpacity(0.12),
            child: Text(
              email.isNotEmpty ? email[0].toUpperCase() : '?',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.primary,
              ),
            ),
          ),
          title: Text(email, style: AppTextStyles.body),
          subtitle: Text(date, style: AppTextStyles.caption),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.textSecondary.withOpacity(0.3)),
            ),
            child: Text(
              platform,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
                fontFamily: 'Lato',
              ),
            ),
          ),
        );
      },
    );
  }
}
