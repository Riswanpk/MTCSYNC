import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../expo_service.dart';

class PostExpoPage extends StatefulWidget {
  const PostExpoPage({super.key});

  @override
  State<PostExpoPage> createState() => _PostExpoPageState();
}

class _PostExpoPageState extends State<PostExpoPage>
    with SingleTickerProviderStateMixin {
  static const Color _primaryBlue = Color(0xFF005BAC);
  static const Color _primaryGreen = Color(0xFF8CC63F);

  late final TabController _tabController;
  String? _selectedExhibitionId;
  String? _selectedPrefSalesmanBranch;
  String? _selectedDeliveryBranch;
  final TextEditingController _salesmanSearchCtrl = TextEditingController();
  final TextEditingController _deliverySearchCtrl = TextEditingController();
  final TextEditingController _itemwiseSearchCtrl = TextEditingController();
  String _salesmanQuery = '';
  String _deliveryQuery = '';
  String _itemwiseQuery = '';
  late final Stream<List<Exhibition>> _exhibitionsStream;
  String? _ordersStreamExId;
  Stream<List<ExpoOrder>>? _ordersStream;

  @override
  void initState() {
    super.initState();
    _exhibitionsStream = ExpoService.instance.streamExhibitions();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _salesmanSearchCtrl.dispose();
    _deliverySearchCtrl.dispose();
    _itemwiseSearchCtrl.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Widget _buildTabSearchBar({
    required TextEditingController controller,
    required String hint,
    required String query,
    required ValueChanged<String> onChanged,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search_rounded, color: _primaryBlue),
          suffixIcon: query.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                )
              : null,
          filled: true,
          fillColor: isDark ? const Color(0xFF0F243E) : Colors.white,
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: _primaryBlue.withValues(alpha: 0.25)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: _primaryBlue.withValues(alpha: 0.2)),
          ),
        ),
      ),
    );
  }

  String _fmtMoney(double v) =>
      '₹${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';

  bool _isTreatedAsSpotDelivery(ExpoOrder o) =>
      o.orderType == 'Spot Delivery' ||
      (o.orderType == 'Stall Delivery' && o.stallPickupStatus == 'Picked Up');

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor =
        isDark ? const Color(0xFF0A192F) : const Color(0xFFF4F7FA);

    return StreamBuilder<List<Exhibition>>(
      stream: _exhibitionsStream,
      builder: (context, exSnap) {
        final exhibitions = exSnap.data ?? [];
        if (exhibitions.isEmpty) {
          return Scaffold(
            backgroundColor: bgColor,
            appBar: AppBar(
              title: const Text('Post Expo'),
              backgroundColor: _primaryBlue,
              foregroundColor: Colors.white,
            ),
            body: const Center(child: Text('No exhibitions found.')),
          );
        }

        final selectedEx = exhibitions.firstWhere(
          (e) => e.id == _selectedExhibitionId,
          orElse: () {
            final ended = exhibitions.where((e) => e.isEnded).toList()
              ..sort((a, b) => b.endDate.compareTo(a.endDate));
            return ended.isNotEmpty ? ended.first : exhibitions.first;
          },
        );

        if (_ordersStreamExId != selectedEx.id || _ordersStream == null) {
          _ordersStreamExId = selectedEx.id;
          _ordersStream =
              ExpoService.instance.streamOrders(exhibitionId: selectedEx.id);
        }

        return Scaffold(
          backgroundColor: bgColor,
          appBar: AppBar(
            title: const Text('Post Expo',
                style: TextStyle(fontWeight: FontWeight.bold)),
            flexibleSpace: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [_primaryBlue, Color(0xFF0077CC)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
            ),
            foregroundColor: Colors.white,
            elevation: 0,
            actions: [
              if (exhibitions.length > 1)
                PopupMenuButton<String>(
                  icon: const Icon(Icons.event_rounded),
                  tooltip: 'Select Exhibition',
                  onSelected: (id) =>
                      setState(() => _selectedExhibitionId = id),
                  itemBuilder: (_) => exhibitions
                      .map((e) => PopupMenuItem(
                            value: e.id,
                            child: Text(e.name),
                          ))
                      .toList(),
                ),
            ],
            bottom: TabBar(
              controller: _tabController,
              indicatorColor: _primaryGreen,
              indicatorWeight: 3,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              tabs: const [
                Tab(text: 'Pref. Salesman'),
                Tab(text: 'Delivery Status'),
                Tab(text: 'Itemwise Sales'),
              ],
            ),
          ),
          body: StreamBuilder<List<ExpoOrder>>(
            stream: _ordersStream,
            builder: (context, orderSnap) {
              if (orderSnap.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final orders = (orderSnap.data ?? [])
                  .where((o) => o.status.toLowerCase() != 'cancelled')
                  .toList();
              final hasSpotOrders = orders.any(_isTreatedAsSpotDelivery);
              final prefBranches = orders
                  .where((o) => !_isTreatedAsSpotDelivery(o))
                  .map((o) => o.preferredBranch.trim())
                  .where((b) => b.isNotEmpty && b != 'N/A')
                  .toSet()
                  .toList()
                ..sort();
              if (hasSpotOrders) {
                prefBranches.insert(0, 'SPOT DELIVERY');
              }
              final bookingBranches = orders
                  .where((o) => o.orderType == 'Booking')
                  .map((o) => o.preferredBranch.trim())
                  .where((b) => b.isNotEmpty && b != 'N/A')
                  .toSet()
                  .toList()
                ..sort();
              return TabBarView(
                controller: _tabController,
                children: [
                  _buildPreferredSalesmanTab(orders, prefBranches, isDark),
                  _buildDeliveryByBranchTab(orders, bookingBranches, isDark),
                  _buildItemwiseSalesTab(orders, isDark),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildBranchFilterBar(
    List<String> branches,
    String? selectedBranch,
    ValueChanged<String?> onSelect,
    bool isDark,
  ) {
    if (branches.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('All Branches'),
            selected: selectedBranch == null,
            selectedColor: _primaryBlue,
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selectedBranch == null
                  ? Colors.white
                  : (isDark ? Colors.white70 : Colors.black87),
            ),
            onSelected: (_) => onSelect(null),
          ),
          const SizedBox(width: 8),
          ...branches.map((b) {
            final selected = selectedBranch == b;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(b),
                selected: selected,
                selectedColor: _primaryGreen,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected
                      ? Colors.white
                      : (isDark ? Colors.white70 : Colors.black87),
                ),
                onSelected: (_) => onSelect(b),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildPreferredSalesmanTab(
      List<ExpoOrder> orders, List<String> branches, bool isDark) {
    final filtered = _selectedPrefSalesmanBranch == null
        ? orders
        : (_selectedPrefSalesmanBranch == 'SPOT DELIVERY'
            ? orders.where(_isTreatedAsSpotDelivery).toList()
            : orders
                .where((o) =>
                    !_isTreatedAsSpotDelivery(o) &&
                    o.preferredBranch.trim() == _selectedPrefSalesmanBranch)
                .toList());
    final Map<String, ({int count, double total, double exclGst})> map = {};
    for (final o in filtered) {
      final rawSalesman = o.preferredSalesman.trim();
      final key = (rawSalesman.isEmpty || rawSalesman.toUpperCase() == 'N/A')
          ? 'N/A'
          : rawSalesman;
      final prev = map[key] ?? (count: 0, total: 0.0, exclGst: 0.0);
      map[key] = (
        count: prev.count + 1,
        total: prev.total + o.totalAmount,
        exclGst: prev.exclGst + o.totalExcludedGst,
      );
    }
    final q = _salesmanQuery.trim().toLowerCase();
    final list = map.entries
        .where((e) => q.isEmpty || e.key.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => b.value.total.compareTo(a.value.total));
    return Column(
      children: [
        _buildBranchFilterBar(
          branches,
          _selectedPrefSalesmanBranch,
          (val) => setState(() => _selectedPrefSalesmanBranch = val),
          isDark,
        ),
        _buildTabSearchBar(
          controller: _salesmanSearchCtrl,
          hint: 'Search salesman...',
          query: _salesmanQuery,
          onChanged: (v) => setState(() => _salesmanQuery = v),
          isDark: isDark,
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('No orders found.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final e = list[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      color: isDark ? const Color(0xFF0F243E) : Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              backgroundColor:
                                  _primaryBlue.withValues(alpha: 0.12),
                              child: const Icon(Icons.person_pin_rounded,
                                  color: _primaryBlue),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    e.key,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        '${e.value.count} orders',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: isDark
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                      Text(
                                        '${_fmtMoney(e.value.total - e.value.exclGst)} (${_fmtMoney(e.value.exclGst)})',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                          color: _primaryGreen,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDeliveryByBranchTab(
      List<ExpoOrder> orders, List<String> branches, bool isDark) {
    final bookingOrders = orders
        .where((o) =>
            o.orderType == 'Booking' &&
            (_selectedDeliveryBranch == null ||
                o.preferredBranch.trim() == _selectedDeliveryBranch))
        .toList();
    if (bookingOrders.isEmpty) {
      return const Center(child: Text('No booking/assigned orders.'));
    }
    final Map<String, ({int delivered, int pending, double total, double exclGst})>
        map = {};
    for (final o in bookingOrders) {
      final key = o.preferredBranch.trim().isNotEmpty
          ? o.preferredBranch.trim()
          : 'N/A';
      final prev =
          map[key] ?? (delivered: 0, pending: 0, total: 0.0, exclGst: 0.0);
      final done = o.isBranchDelivered;
      map[key] = (
        delivered: prev.delivered + (done ? 1 : 0),
        pending: prev.pending + (done ? 0 : 1),
        total: prev.total + o.totalAmount,
        exclGst: prev.exclGst + o.totalExcludedGst,
      );
    }
    final q = _deliveryQuery.trim().toLowerCase();
    final list = map.entries
        .where((e) => q.isEmpty || e.key.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => b.value.total.compareTo(a.value.total));
    return Column(
      children: [
        _buildBranchFilterBar(
          branches,
          _selectedDeliveryBranch,
          (val) => setState(() => _selectedDeliveryBranch = val),
          isDark,
        ),
        _buildTabSearchBar(
          controller: _deliverySearchCtrl,
          hint: 'Search branch...',
          query: _deliveryQuery,
          onChanged: (v) => setState(() => _deliveryQuery = v),
          isDark: isDark,
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: list.length,
            itemBuilder: (context, i) {
              final e = list[i];
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                color: isDark ? const Color(0xFF0F243E) : Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        backgroundColor: _primaryGreen.withValues(alpha: 0.15),
                        child: const Icon(Icons.local_shipping_rounded,
                            color: _primaryGreen),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.key,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13.5,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 12,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  'Delivered: ${e.value.delivered} • Pending: ${e.value.pending}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.black54,
                                  ),
                                ),
                                Text(
                                  '${_fmtMoney(e.value.total - e.value.exclGst)} (${_fmtMoney(e.value.exclGst)})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: _primaryBlue,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildItemwiseSalesTab(List<ExpoOrder> orders, bool isDark) {
    final Map<String, ({int qty, double total, double exclGst})> map = {};
    for (final o in orders) {
      for (final it in o.items) {
        final code = it.mtcCode.trim();
        final name = it.itemName.trim();
        final key = (code.isNotEmpty && name.isNotEmpty)
            ? '$code-$name'
            : (name.isNotEmpty ? name : code);
        final prev = map[key] ?? (qty: 0, total: 0.0, exclGst: 0.0);
        final itemExclGst = it.gstType == 0
            ? ExpoOrderItem.calculateGstAmount(
                it.qty,
                it.rate,
                it.gst,
                gstType: 0,
              )
            : 0.0;
        map[key] = (
          qty: prev.qty + it.qty,
          total: prev.total + it.total,
          exclGst: prev.exclGst + itemExclGst,
        );
      }
    }
    final q = _itemwiseQuery.trim().toLowerCase();
    final list = map.entries
        .where((e) => q.isEmpty || e.key.toLowerCase().contains(q))
        .toList()
      ..sort((a, b) => b.value.total.compareTo(a.value.total));
    final double filteredTotal =
        list.fold<double>(0.0, (sum, e) => sum + e.value.total);
    final double filteredExclGst =
        list.fold<double>(0.0, (sum, e) => sum + e.value.exclGst);
    final int filteredQty =
        list.fold<int>(0, (sum, e) => sum + e.value.qty);
    return Column(
      children: [
        _buildTabSearchBar(
          controller: _itemwiseSearchCtrl,
          hint: 'Search item name or MTC code...',
          query: _itemwiseQuery,
          onChanged: (v) => setState(() => _itemwiseQuery = v),
          isDark: isDark,
        ),
        if (list.isNotEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF0F243E)
                  : _primaryBlue.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _primaryBlue.withValues(alpha: isDark ? 0.35 : 0.25),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  '${list.length} ${list.length == 1 ? 'Item' : 'Items'} • Qty: $filteredQty',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
                Text(
                  '${_fmtMoney(filteredTotal - filteredExclGst)} (${_fmtMoney(filteredExclGst)})',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: _primaryGreen,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('No items sold.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final e = list[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      color: isDark ? const Color(0xFF0F243E) : Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => _ItemBranchSalesPage(
                                itemTitle: e.key,
                                orders: orders,
                              ),
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              backgroundColor:
                                  _primaryBlue.withValues(alpha: 0.12),
                              child: const Icon(Icons.inventory_2_rounded,
                                  color: _primaryBlue),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    e.key,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        'Qty Sold: ${e.value.qty}',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: isDark
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                      Text(
                                        '${_fmtMoney(e.value.total - e.value.exclGst)} (${_fmtMoney(e.value.exclGst)})',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                          color: _primaryGreen,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ItemBranchSalesPage extends StatelessWidget {
  final String itemTitle;
  final List<ExpoOrder> orders;

  const _ItemBranchSalesPage({
    required this.itemTitle,
    required this.orders,
  });

  static const Color _primaryBlue = Color(0xFF005BAC);
  static const Color _primaryGreen = Color(0xFF8CC63F);

  bool _isSpotOrStall(ExpoOrder o) =>
      o.orderType == 'Spot Delivery' || o.orderType == 'Stall Delivery';

  String _itemKey(ExpoOrderItem it) {
    final code = it.mtcCode.trim();
    final name = it.itemName.trim();
    return (code.isNotEmpty && name.isNotEmpty)
        ? '$code-$name'
        : (name.isNotEmpty ? name : code);
  }

  String _fmtMoney(double v) =>
      '₹${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Map<String, ({int qty, double total, double exclGst, int billCount})>
        branchMap = {};
    final Map<String, List<({ExpoOrder order, int qty, double total, double exclGst})>>
        branchBills = {};

    for (final o in orders) {
      int orderItemQty = 0;
      double orderItemTotal = 0.0;
      double orderItemExclGst = 0.0;

      for (final it in o.items) {
        if (_itemKey(it) != itemTitle) continue;
        orderItemQty += it.qty;
        orderItemTotal += it.total;
        if (it.gstType == 0) {
          orderItemExclGst += ExpoOrderItem.calculateGstAmount(
            it.qty,
            it.rate,
            it.gst,
            gstType: 0,
          );
        }
      }

      if (orderItemQty <= 0) continue;

      final branchKey = _isSpotOrStall(o)
          ? 'SPOT & STALL'
          : (o.preferredBranch.trim().isNotEmpty &&
                  o.preferredBranch.trim().toUpperCase() != 'N/A'
              ? o.preferredBranch.trim().toUpperCase()
              : (o.createdUserBranch.trim().isNotEmpty
                  ? o.createdUserBranch.trim().toUpperCase()
                  : 'UNASSIGNED'));

      final prev = branchMap[branchKey] ??
          (qty: 0, total: 0.0, exclGst: 0.0, billCount: 0);
      branchMap[branchKey] = (
        qty: prev.qty + orderItemQty,
        total: prev.total + orderItemTotal,
        exclGst: prev.exclGst + orderItemExclGst,
        billCount: prev.billCount + 1,
      );
      branchBills.putIfAbsent(branchKey, () => []).add((
        order: o,
        qty: orderItemQty,
        total: orderItemTotal,
        exclGst: orderItemExclGst,
      ));
    }

    final list = branchMap.entries.toList()
      ..sort((a, b) => b.value.total.compareTo(a.value.total));

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF0A192F) : const Color(0xFFF4F7FA),
      appBar: AppBar(
        backgroundColor: _primaryBlue,
        foregroundColor: Colors.white,
        title: Text(
          itemTitle,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
      ),
      body: list.isEmpty
          ? const Center(child: Text('No branch sales found for this item.'))
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: list.length,
              itemBuilder: (context, i) {
                final e = list[i];
                final bills = branchBills[e.key] ?? const [];
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  color: isDark ? const Color(0xFF0F243E) : Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => _ItemBranchBillsPage(
                            itemTitle: itemTitle,
                            branchName: e.key,
                            bills: bills,
                          ),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            backgroundColor:
                                _primaryBlue.withValues(alpha: 0.12),
                            child: Icon(
                              e.key == 'SPOT & STALL'
                                  ? Icons.storefront_rounded
                                  : Icons.account_tree_rounded,
                              color: _primaryBlue,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.key,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 12,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      'Qty: ${e.value.qty} • ${e.value.billCount} ${e.value.billCount == 1 ? 'Bill' : 'Bills'}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: isDark
                                            ? Colors.white70
                                            : Colors.black54,
                                      ),
                                    ),
                                    Text(
                                      '${_fmtMoney(e.value.total - e.value.exclGst)} (${_fmtMoney(e.value.exclGst)})',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: _primaryGreen,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: Colors.grey),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _ItemBranchBillsPage extends StatelessWidget {
  final String itemTitle;
  final String branchName;
  final List<({ExpoOrder order, int qty, double total, double exclGst})> bills;

  const _ItemBranchBillsPage({
    required this.itemTitle,
    required this.branchName,
    required this.bills,
  });

  static const Color _primaryBlue = Color(0xFF005BAC);
  static const Color _primaryGreen = Color(0xFF8CC63F);

  String _fmtMoney(double v) =>
      '₹${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sorted = List.of(bills)
      ..sort((a, b) => b.order.orderDate.compareTo(a.order.orderDate));

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF0A192F) : const Color(0xFFF4F7FA),
      appBar: AppBar(
        backgroundColor: _primaryBlue,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              branchName,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            Text(
              itemTitle,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: Colors.white70),
            ),
          ],
        ),
      ),
      body: sorted.isEmpty
          ? const Center(child: Text('No bills found.'))
          : ListView.builder(
              padding: const EdgeInsets.all(14),
              itemCount: sorted.length,
              itemBuilder: (context, i) {
                final b = sorted[i];
                final o = b.order;
                final billLabel = o.billNumber != null
                    ? 'Bill #${o.billNumber}'
                    : 'Order ${o.id.substring(0, o.id.length > 6 ? 6 : o.id.length)}';
                final dateStr =
                    DateFormat('dd MMM yyyy, hh:mm a').format(o.orderDate.toLocal());

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  color: isDark ? const Color(0xFF0F243E) : Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: _primaryBlue.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                billLabel,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: _primaryBlue,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                o.shopName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${o.customerName.isNotEmpty ? '${o.customerName} • ' : ''}${o.orderType} • $dateStr',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            Text(
                              'Item Qty: ${b.qty}',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                            Text(
                              '${_fmtMoney(b.total - b.exclGst)} (${_fmtMoney(b.exclGst)})',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: _primaryGreen,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
