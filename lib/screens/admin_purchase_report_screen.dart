import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/shared_widgets.dart';
import '../services/supabase_service.dart';
import '../utils/csv_download.dart';

// ── Supplier collection addresses ────────────────────────────────────────────
// Default: DS International (used until per-order supplier logic is implemented)
const _defaultCollectionAddress =
    '8 Handel Road, Ormonde, Johannesburg, 2091';

class AdminPurchaseReportScreen extends StatefulWidget {
  const AdminPurchaseReportScreen({super.key});
  @override
  State<AdminPurchaseReportScreen> createState() => _AdminPurchaseReportScreenState();
}

class _AdminPurchaseReportScreenState extends State<AdminPurchaseReportScreen> {
  List<Map<String, dynamic>> _orders = [];
  bool _loading = true;
  String _statusFilter = 'All';
  String _txnSearch = '';
  final _txnController = TextEditingController();
  // Lifted supplier_paid state — persists across scroll
  final Map<String, bool> _supplierPaid = {};
  final List<String> _statuses = ['All','paid','processing','shipped','delivered','cancelled'];

  @override void initState() { super.initState(); _loadOrders(); }
  @override void dispose() { _txnController.dispose(); super.dispose(); }

  Future<void> _loadOrders() async {
    setState(() => _loading = true);
    try {
      final data = await SupabaseService.supabase
          .from('orders').select('*, order_items(*)')
          .order('transaction_number', ascending: false);
      final orders = List<Map<String,dynamic>>.from(data);
      // Seed supplier paid state from DB
      for (final o in orders) {
        final items = (o['order_items'] as List?) ?? [];
        for (final i in items) {
          final id = i['id']?.toString() ?? '';
          if (!_supplierPaid.containsKey(id)) {
            _supplierPaid[id] = i['supplier_paid'] == true;
          }
        }
      }
      setState(() { _orders = orders; _loading = false; });
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red));
    }
  }

  Future<void> _toggleSupplierPaid(String itemId, bool current) async {
    final newVal = !current;
    setState(() => _supplierPaid[itemId] = newVal);
    try {
      await SupabaseService.supabase
          .from('order_items')
          .update({'supplier_paid': newVal})
          .eq('id', itemId);
    } catch (e) {
      setState(() => _supplierPaid[itemId] = current);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Update failed: $e'), backgroundColor: Colors.red));
    }
  }

  List<Map<String,dynamic>> get _filtered {
    var list = _statusFilter == 'All' ? _orders
        : _orders.where((o) => o['status'] == _statusFilter).toList();
    if (_txnSearch.trim().isNotEmpty) {
      final q = _txnSearch.trim().toUpperCase();
      list = list.where((o) =>
          (o['txn_ref'] ?? '').toString().toUpperCase().contains(q) ||
          (o['transaction_number'] ?? '').toString().contains(q)).toList();
    }
    return list;
  }

  double get _totalCost => _filtered.fold(0, (s, o) {
    final items = (o['order_items'] as List?) ?? [];
    return s + items.fold<double>(0, (si, i) =>
        si + ((i['cost_price']??0) as num).toDouble() * ((i['quantity']??1) as num).toDouble());
  });

  Future<void> _exportCsv() async {
    final lines = ['TXN Ref,Date,Customer,Email,Phone,Delivery,Collection address,Product,Qty,Cost,Total cost,Supplier paid'];
    for (final o in _filtered) {
      final items = (o['order_items'] as List?) ?? [];
      final date = (o['created_at'] ?? '').toString().substring(0, 10);
      final delivery = _deliveryLabel(o);
      for (final i in items) {
        final qty  = (i['quantity'] ?? 1) as num;
        final cost = (i['cost_price'] ?? 0) as num;
        final itemId = i['id']?.toString() ?? '';
        final paid = _supplierPaid[itemId] ?? (i['supplier_paid'] == true);
        lines.add([
          o['txn_ref']??'', date, o['full_name']??'', o['email']??'', o['phone']??'',
          delivery, _defaultCollectionAddress,
          i['product_name']??'', qty, cost, (cost*qty),
          paid ? 'Paid' : 'Pending',
        ].map((v) { final s=v.toString(); return s.contains(',')?'"$s"':s; }).join(','));
      }
    }
    final ts = DateTime.now().toIso8601String().substring(0, 10);
    final path = await downloadCsv(lines.join('\n'), 'purchase_report_$ts.csv');
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(path != null ? 'Saved: $path' : 'Report exported'), backgroundColor: Colors.green));
  }

  static String _deliveryLabel(Map<String, dynamic> order) {
    final deliveryType = order['delivery_type']?.toString() ?? '';
    if (deliveryType == 'pudo') {
      final pointName = order['pudo_point_name']?.toString()
          ?? order['address']?.toString() ?? '';
      final city      = order['city']?.toString() ?? '';
      final service   = order['courier_service']?.toString() ?? '';
      final isKiosk   = service.toLowerCase().contains('kiosk')
          || service.toLowerCase().contains('counter');
      final typeLabel = isKiosk ? 'Kiosk' : 'Locker';
      return 'PUDO $typeLabel: $pointName${city.isNotEmpty ? ', $city' : ''}';
    }
    final parts = [
      order['address']?.toString() ?? '',
      order['city']?.toString() ?? '',
      order['postal_code']?.toString() ?? '',
      order['country']?.toString() ?? '',
    ].where((s) => s.isNotEmpty).join(', ');
    return 'To My Door: $parts';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Column(children: [
        YellowAppBar(title: 'Purchase Report', subtitle: '${_filtered.length} orders', showBack: true),
        // Summary
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            _SummaryCard('Orders', '${_filtered.length}', AppColors.dark),
            const SizedBox(width: 8),
            _SummaryCard('Items',
                '${_filtered.fold<int>(0, (s,o) => s + ((o['order_items'] as List?)?.length ?? 0))}',
                Colors.orange),
            const SizedBox(width: 8),
            _SummaryCard('Total cost', 'R${_totalCost.toStringAsFixed(2)}', Colors.red),
          ]),
        ),
        // Filters
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(children: [
            TextField(
              controller: _txnController,
              onChanged: (v) => setState(() => _txnSearch = v),
              decoration: InputDecoration(
                labelText: 'Transaction number', hintText: 'e.g. TXN-00001', isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _txnSearch.isNotEmpty ? IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => setState(() { _txnSearch=''; _txnController.clear(); })) : null,
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: DropdownButtonFormField<String>(
                value: _statusFilter,
                decoration: const InputDecoration(labelText: 'Status', isDense: true),
                items: _statuses.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                onChanged: (v) => setState(() => _statusFilter = v ?? 'All'),
              )),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _exportCsv,
                icon: const Icon(Icons.download, size: 16),
                label: const Text('Export CSV'),
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.dark,
                    foregroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _loading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
            : _filtered.isEmpty
              ? const Center(child: Text('No orders found', style: AppTextStyles.caption))
              : RefreshIndicator(
                  onRefresh: _loadOrders,
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _filtered.length,
                    itemBuilder: (_, i) => _PurchaseOrderCard(
                      order: _filtered[i],
                      supplierPaidMap: _supplierPaid,
                      onSupplierPaidToggle: _toggleSupplierPaid,
                    ),
                  ),
                ),
        ),
      ])),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String label, value; final Color color;
  const _SummaryCard(this.label, this.value, this.color);
  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)]),
      child: Column(children: [
        Text(label, style: AppTextStyles.caption),
        const SizedBox(height: 4),
        Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
      ]),
    ),
  );
}

class _PurchaseOrderCard extends StatelessWidget {
  final Map<String,dynamic> order;
  final Map<String,bool> supplierPaidMap;
  final Function(String, bool) onSupplierPaidToggle;

  const _PurchaseOrderCard({
    required this.order,
    required this.supplierPaidMap,
    required this.onSupplierPaidToggle,
  });

  static Map<String, List<Map<String,dynamic>>> _groupBySupplier(List items) {
    final Map<String, List<Map<String,dynamic>>> groups = {};
    for (final item in items) {
      final key = item['supplier_name']?.toString().isNotEmpty == true
          ? item['supplier_name'].toString()
          : 'Unknown Supplier';
      groups.putIfAbsent(key, () => []).add(item as Map<String,dynamic>);
    }
    return groups;
  }

  static String _deliveryLabel(Map<String, dynamic> order) {
    final deliveryType = order['delivery_type']?.toString() ?? '';
    if (deliveryType == 'pudo') {
      final pointName = order['pudo_point_name']?.toString()
          ?? order['address']?.toString() ?? '';
      final city      = order['city']?.toString() ?? '';
      final service   = order['courier_service']?.toString() ?? '';
      final isKiosk   = service.toLowerCase().contains('kiosk')
          || service.toLowerCase().contains('counter');
      return 'PUDO ${isKiosk ? 'Kiosk' : 'Locker'}: $pointName${city.isNotEmpty ? ', $city' : ''}';
    }
    final parts = [
      order['address']?.toString() ?? '',
      order['city']?.toString() ?? '',
      order['postal_code']?.toString() ?? '',
      order['country']?.toString() ?? '',
    ].where((s) => s.isNotEmpty).join(', ');
    return parts;
  }

  @override
  Widget build(BuildContext context) {
    final items    = (order['order_items'] as List?) ?? [];
    final date     = (order['created_at'] ?? '').toString().substring(0, 10);
    final status   = order['status'] ?? 'paid';
    final costTotal = items.fold<double>(0, (s,i) =>
        s + ((i['cost_price']??0) as num).toDouble() * ((i['quantity']??1) as num).toDouble());

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6)]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: AppColors.dark,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(12))),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(order['txn_ref'] ?? 'TXN-?',
                    style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(width: 8),
                Text(date, style: const TextStyle(color: Colors.white54, fontSize: 11)),
              ]),
              Text(order['full_name'] ?? 'Unknown',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
            ])),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(6)),
              child: Text(status,
                  style: const TextStyle(color: AppColors.primary, fontSize: 11, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
        // Body
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Delivery address (customer)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('🚚 Deliver to:  ', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
              Expanded(child: Text(_deliveryLabel(order), style: AppTextStyles.caption)),
            ]),
            const SizedBox(height: 4),
            // Collection address (supplier)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('🏭 Collect from: ', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textSecondary)),
              Expanded(child: Text(_defaultCollectionAddress, style: AppTextStyles.caption)),
            ]),
            const SizedBox(height: 4),
            Text('📧 ${order['email']??''}  📞 ${order['phone']??''}', style: AppTextStyles.caption),
            const SizedBox(height: 8),
            // Items grouped by supplier
            ..._groupBySupplier(items).entries.map((entry) {
              final supplierLabel = entry.key;
              final supplierItems = entry.value;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  margin: const EdgeInsets.only(top: 6, bottom: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.dark.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(6)),
                  child: Text('🏭 $supplierLabel',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppColors.dark)),
                ),
                Table(
                  columnWidths: const {
                    0: FlexColumnWidth(2.8), 1: FlexColumnWidth(0.7),
                    2: FlexColumnWidth(1.2), 3: FlexColumnWidth(1.4),
                    4: FlexColumnWidth(1.1),
                  },
                  children: [
                    TableRow(
                      decoration: BoxDecoration(color: AppColors.background),
                      children: ['Product','Qty','Cost','Total','Supp paid']
                          .map((h) => Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                                child: Text(h, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                              )).toList(),
                    ),
                    ...supplierItems.map((item) {
                      final qty    = (item['quantity'] ?? 1) as num;
                      final cost   = (item['cost_price'] ?? 0) as num;
                      final itemId = item['id']?.toString() ?? '';
                      final paid   = supplierPaidMap[itemId] ?? (item['supplier_paid'] == true);
                      return TableRow(children: [
                        Padding(padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                            child: Text(item['product_name']??'', style: AppTextStyles.body)),
                        Padding(padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                            child: Text('$qty', style: AppTextStyles.body)),
                        Padding(padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                            child: Text('R${cost.toStringAsFixed(0)}', style: AppTextStyles.body)),
                        Padding(padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                            child: Text('R${(cost*qty).toStringAsFixed(0)}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.red))),
                        GestureDetector(
                          onTap: () => onSupplierPaidToggle(itemId, paid),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                            child: Row(children: [
                              Container(
                                width: 20, height: 20,
                                decoration: BoxDecoration(
                                  color: paid ? Colors.green : Colors.transparent,
                                  border: Border.all(
                                      color: paid ? Colors.green : Colors.grey.shade400, width: 2),
                                  borderRadius: BorderRadius.circular(4)),
                                child: paid
                                    ? const Icon(Icons.check, size: 13, color: Colors.white)
                                    : null,
                              ),
                            ]),
                          ),
                        ),
                      ]);
                    }),
                  ],
                ),
              ]);
            }),
            const Divider(height: 12),
            // Legend
            Row(children: [
              Container(width: 7, height: 7,
                  decoration: const BoxDecoration(color: Colors.green, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              const Text('Supplier paid = we have paid our supplier',
                  style: TextStyle(fontSize: 9, color: AppColors.textSecondary)),
            ]),
            const Divider(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              const Text('Total cost to purchase: ', style: AppTextStyles.caption),
              Text('R${costTotal.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.red)),
            ]),
            const SizedBox(height: 8),
          ]),
        ),
      ]),
    );
  }
}
