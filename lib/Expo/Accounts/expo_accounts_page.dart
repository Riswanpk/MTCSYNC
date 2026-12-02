import 'package:firebase_auth/firebase_auth.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../Navigation/user_cache_service.dart';
import '../expo_service.dart';
import 'expo_order_detail_page.dart';

const Color primaryBlue = Color(0xFF005BAC);
const Color primaryGreen = Color(0xFF8CC63F);

/// Verification & Accounts Management page for the `expo_acc` user role.
/// Displays orders created by users categorized into:
/// - 'Spot Delivery' (pending verification)
/// - 'Stall Delivery' (pending verification)
/// - 'Booking' (pending verification)
/// - 'Completed' (all completed orders)
///
/// Features:
/// 1. Filter orders by creator / sales user.
/// 2. Multi-selection of cash-only orders of the same sales user to calculate
///    the total cash/advance amount to collect and verify them together.
class ExpoAccountsPage extends StatefulWidget {
  const ExpoAccountsPage({super.key});

  @override
  State<ExpoAccountsPage> createState() => _ExpoAccountsPageState();
}

class _ExpoAccountsPageState extends State<ExpoAccountsPage>
    with SingleTickerProviderStateMixin {
  Exhibition? _selectedExhibition;
  late TabController _tabController;

  // Filter by sales user (createdUserId). null means 'All Users'.
  String? _selectedFilterUserId;

  // Multi-selection of Cash orders for batch cash collection & verification
  final Set<String> _selectedCashOrderIds = <String>{};
  final ValueNotifier<int> _selectionNotifier = ValueNotifier<int>(0);
  String? _batchClaimedUserId; // UID of user whose cash orders are currently selected
  String? _batchClaimedUserName;
  bool _isBatchVerifying = false;

  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');
  Timer? _searchDebounce;

  void _onSearchChanged(String v) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      _searchQueryNotifier.value = v;
    });
  }

  void _resetSearch() {
    _searchDebounce?.cancel();
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    }
    if (_searchQueryNotifier.value.isNotEmpty) {
      _searchQueryNotifier.value = '';
    }
  }

  bool _matchesOrderSearch(ExpoOrder order, String query) {
    final hasTrailingSpace = query.endsWith(' ');
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    final qBill = q.startsWith('#') ? q.substring(1).trim() : q;
    if (hasTrailingSpace) {
      return qBill.isNotEmpty &&
          order.billNumber != null &&
          order.billNumber.toString() == qBill;
    }
    if (order.phone.toLowerCase().contains(q)) return true;
    if (qBill.isNotEmpty &&
        order.billNumber != null &&
        order.billNumber.toString().contains(qBill)) {
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this, initialIndex: 2);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        _resetSearch();
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _searchQueryNotifier.dispose();
    _selectionNotifier.dispose();
    _tabController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime dt) {
    return DateFormat('dd MMM yyyy, hh:mm a').format(dt);
  }

  void _clearBatchSelection() {
    _selectedCashOrderIds.clear();
    _batchClaimedUserId = null;
    _batchClaimedUserName = null;
    _selectionNotifier.value++;
  }

  void _toggleCashOrderSelection(ExpoOrder order) {
    if (!order.hasUnverifiedCash) return;

    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    if (order.isClaimedByOtherUser(currentUserId)) {
      if (_selectedCashOrderIds.remove(order.id)) {
        if (_selectedCashOrderIds.isEmpty) {
          _batchClaimedUserId = null;
          _batchClaimedUserName = null;
        }
        _selectionNotifier.value++;
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Order is currently in review by ${order.claimedByName ?? "another user"} and cannot be selected.',
          ),
          backgroundColor: Colors.orange.shade800,
        ),
      );
      return;
    }

    if (_selectedCashOrderIds.contains(order.id)) {
      _selectedCashOrderIds.remove(order.id);
      if (_selectedCashOrderIds.isEmpty) {
        _batchClaimedUserId = null;
        _batchClaimedUserName = null;
      }
    } else {
      // Enforce: only orders of the SAME sales user can be batch collected together
      if (_selectedCashOrderIds.isNotEmpty &&
          _batchClaimedUserId != null &&
          _batchClaimedUserId != order.createdUserId) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Only Cash orders of the same sales user ($_batchClaimedUserName) can be selected together.',
            ),
            backgroundColor: Colors.orange.shade800,
          ),
        );
        return;
      }
      _batchClaimedUserId = order.createdUserId;
      _batchClaimedUserName = order.createdUserName.isNotEmpty
          ? order.createdUserName
          : 'Sales User';
      _selectedCashOrderIds.add(order.id);
    }
    _selectionNotifier.value++;
  }

  Future<void> _verifyBatchCashOrders(List<ExpoOrder> allOrders) async {
    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    final now = DateTime.now();
    final blockedOrders = allOrders
        .where((o) =>
            _selectedCashOrderIds.contains(o.id) &&
            (o.isClaimedByOtherUser(currentUserId, now) || !o.hasUnverifiedCash))
        .toList();

    if (blockedOrders.isNotEmpty) {
      for (final b in blockedOrders) {
        _selectedCashOrderIds.remove(b.id);
      }
      if (_selectedCashOrderIds.isEmpty) {
        _batchClaimedUserId = null;
        _batchClaimedUserName = null;
      }
      _selectionNotifier.value++;
      if (mounted) {
        final claimed = blockedOrders
            .where((o) => o.isClaimedByOtherUser(currentUserId, now))
            .toList();
        final msg = claimed.isNotEmpty
            ? 'Cannot collect cash: order #${claimed.first.billNumber ?? ''} is currently in review by ${claimed.first.claimedByName ?? "another user"}.'
            : 'Some selected orders no longer have unverified cash and were deselected.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: Colors.orange.shade800),
        );
      }
      return;
    }

    final selectedList = allOrders
        .where((o) => _selectedCashOrderIds.contains(o.id))
        .toList();

    if (selectedList.isEmpty) return;

    final int splitCount =
        selectedList.where((o) => o.hasUnverifiedOnline).length;
    final double totalCashToCollect = selectedList.fold(
      0.0,
      (sum, o) => sum + o.pendingCashToCollect,
    );

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Verify Batch Cash Orders?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sales User: $_batchClaimedUserName',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text('Selected Orders: ${selectedList.length}'),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: primaryGreen.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: primaryGreen.withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total Cash to Collect:',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                  Text(
                    '₹${totalCashToCollect.toStringAsFixed(2)}',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: primaryGreen,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              splitCount > 0
                  ? 'Confirm that you have received this total cash amount from the sales user. Cash-only orders will be marked Completed; combined orders ($splitCount) will verify Cash only and stay pending for UPI/Bank verification in detail view.'
                  : 'Confirm that you have received this total cash amount from the sales user. All selected orders will be marked as Completed.',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: primaryGreen,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Collect Cash & Verify All'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isBatchVerifying = true);
    try {
      final result =
          await ExpoService.instance.verifyBatchCashOrders(selectedList);
      final completedCount = result['completed'] ?? 0;
      final partialCount = result['partial'] ?? 0;
      if (mounted) {
        final msg = partialCount > 0
            ? 'Verified Cash for ${selectedList.length} orders ($completedCount completed, $partialCount awaiting UPI/Bank verification).'
            : 'Successfully verified $completedCount orders for $_batchClaimedUserName!';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: primaryGreen,
          ),
        );
      }
      _clearBatchSelection();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to verify batch orders: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isBatchVerifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return StreamBuilder<List<Exhibition>>(
      stream: ExpoService.instance.streamExhibitions(),
      builder: (context, exSnapshot) {
        if (exSnapshot.connectionState == ConnectionState.waiting &&
            _selectedExhibition == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        final exhibitions = exSnapshot.data ?? [];

        if (exhibitions.isEmpty && _selectedExhibition == null) {
          return Scaffold(
            backgroundColor:
                isDark ? const Color(0xFF0A1628) : const Color(0xFFF7F9FC),
            appBar: AppBar(
              title: const Text(
                'Expo Verification',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              backgroundColor: primaryBlue,
              elevation: 0,
            ),
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.event_busy_rounded,
                    size: 64,
                    color: primaryBlue.withValues(alpha: 0.4),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'No Active Exhibitions',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Exhibitions created by admin will appear here.',
                    style: TextStyle(color: Colors.grey, fontSize: 13),
                  ),
                ],
              ),
            ),
          );
        }

        if (_selectedExhibition == null && exhibitions.isNotEmpty) {
          _selectedExhibition = exhibitions.first;
        } else if (_selectedExhibition != null &&
            exhibitions.any((e) => e.id == _selectedExhibition!.id)) {
          _selectedExhibition =
              exhibitions.firstWhere((e) => e.id == _selectedExhibition!.id);
        }

        final currentEx = _selectedExhibition!;

        return Scaffold(
          backgroundColor:
              isDark ? const Color(0xFF0A1628) : const Color(0xFFF7F9FC),
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Expo Verification',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
                Text(
                  currentEx.name,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
              ],
            ),
            backgroundColor: primaryBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            actions: [
              if (exhibitions.length > 1)
                PopupMenuButton<Exhibition>(
                  tooltip: 'Switch Exhibition',
                  icon: const Icon(Icons.swap_horiz_rounded),
                  onSelected: (ex) {
                    setState(() {
                      _selectedExhibition = ex;
                      _clearBatchSelection();
                    });
                  },
                  itemBuilder: (ctx) => exhibitions.map((e) {
                    return PopupMenuItem<Exhibition>(
                      value: e,
                      child: Text(
                        e.name,
                        style: TextStyle(
                          fontWeight: e.id == currentEx.id
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Refresh',
                onPressed: () => setState(() {}),
              ),
            ],
          ),
          body: StreamBuilder<List<ExpoOrder>>(
            stream: ExpoService.instance
                .streamOrders(exhibitionId: currentEx.id),
            builder: (context, ordersSnapshot) {
              if (ordersSnapshot.connectionState ==
                  ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              final allOrders = ordersSnapshot.data ?? [];

              // Automatically deselect any orders that are now claimed by another user
              // or no longer have unverified cash.
              if (_selectedCashOrderIds.isNotEmpty) {
                final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
                final now = DateTime.now();
                final orderMap = {for (final o in allOrders) o.id: o};
                final toRemove = _selectedCashOrderIds.where((id) {
                  final o = orderMap[id];
                  return o == null ||
                      !o.hasUnverifiedCash ||
                      o.isClaimedByOtherUser(uid, now);
                }).toList();
                if (toRemove.isNotEmpty) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    _selectedCashOrderIds.removeAll(toRemove);
                    if (_selectedCashOrderIds.isEmpty) {
                      _batchClaimedUserId = null;
                      _batchClaimedUserName = null;
                    }
                    _selectionNotifier.value++;
                  });
                }
              }

              // Extract distinct users who handled orders
              final Map<String, String> distinctUsers = {};
              for (final o in allOrders) {
                if (o.createdUserId.isNotEmpty) {
                  final name = o.createdUserName.isNotEmpty
                      ? o.createdUserName
                      : 'User';
                  distinctUsers[o.createdUserId] = name;
                }
              }

              // Apply user filter if active
              final filteredOrders = _selectedFilterUserId == null
                  ? allOrders
                  : allOrders
                      .where((o) => o.wasHandledByUser(_selectedFilterUserId!))
                      .toList();

              // Categorize into tabs
              final spotOrders = filteredOrders
                  .where((o) =>
                      o.orderType == 'Spot Delivery' &&
                      o.status != 'Completed')
                  .toList();
              final stallOrders = filteredOrders
                  .where((o) => o.orderType == 'Stall Delivery')
                  .toList()
                ..sort((a, b) {
                  final aPending = a.stallPickupStatus != 'Picked Up' ? 0 : 1;
                  final bPending = b.stallPickupStatus != 'Picked Up' ? 0 : 1;
                  return aPending.compareTo(bPending);
                });
              final bookingOrders = filteredOrders
                  .where((o) =>
                      o.orderType == 'Booking' &&
                      o.status != 'Completed')
                  .toList();
              final completedOrders = filteredOrders
                  .where((o) =>
                      o.status == 'Completed' &&
                      o.orderType != 'Stall Delivery')
                  .toList();

              return Column(
                children: [
                  Container(
                    color: isDark ? const Color(0xFF0A192F) : primaryBlue,
                    child: TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      indicatorColor: primaryGreen,
                      indicatorWeight: 3,
                      labelColor: Colors.white,
                      unselectedLabelColor: Colors.white70,
                      tabs: [
                        Tab(
                          icon: const Icon(Icons.flash_on_rounded, size: 18),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Spot'),
                              if (spotOrders.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    '${spotOrders.length}',
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Tab(
                          icon:
                              const Icon(Icons.storefront_rounded, size: 18),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Stall'),
                              if (stallOrders.any((o) => o.status != 'Completed')) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    '${stallOrders.where((o) => o.status != 'Completed').length}',
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Tab(
                          icon: const Icon(Icons.local_shipping_rounded,
                              size: 18),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('Booking'),
                              if (bookingOrders.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Text(
                                    '${bookingOrders.length}',
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Tab(
                          icon: Icon(Icons.check_circle_rounded, size: 18),
                          text: 'Completed',
                        ),
                      ],
                    ),
                  ),
                  // Exhibition Info & User Filter Bar
                  _buildHeaderAndFilterBar(
                    currentEx: currentEx,
                    distinctUsers: distinctUsers,
                    isDark: isDark,
                  ),

                  // Search bar (resets on tab switch, debounced)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _searchController,
                      builder: (context, value, _) {
                        return TextField(
                          controller: _searchController,
                          onChanged: _onSearchChanged,
                          decoration: InputDecoration(
                            hintText: 'Search by phone or bill no...',
                            prefixIcon: const Icon(Icons.search_rounded,
                                color: primaryBlue, size: 20),
                            suffixIcon: value.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded,
                                        size: 18),
                                    onPressed: _resetSearch,
                                  )
                                : null,
                        filled: true,
                        fillColor:
                            isDark ? const Color(0xFF0F243E) : Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: isDark
                                ? Colors.white12
                                : primaryBlue.withValues(alpha: 0.2),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: isDark
                                ? Colors.white12
                                : primaryBlue.withValues(alpha: 0.2),
                          ),
                        ),
                      ),
                        );
                      },
                    ),
                  ),

                  // TabBarView for the 4 tabs
                  Expanded(
                    child: ValueListenableBuilder<String>(
                      valueListenable: _searchQueryNotifier,
                      builder: (context, query, _) {
                        return TabBarView(
                          controller: _tabController,
                          physics: const ClampingScrollPhysics(),
                          children: [
                            _ExpoOrdersTabKeepAlive(
                              orders: spotOrders
                                  .where((o) => _matchesOrderSearch(o, query))
                                  .toList(),
                          isDark: isDark,
                          tabTitle: 'Spot Delivery',
                          isPendingTab: true,
                          selectedCashOrderIds: _selectedCashOrderIds,
                          selectionNotifier: _selectionNotifier,
                          onToggleSelect: _toggleCashOrderSelection,
                        ),
                        _ExpoOrdersTabKeepAlive(
                          orders: stallOrders
                              .where((o) => _matchesOrderSearch(o, query))
                              .toList(),
                          isDark: isDark,
                          tabTitle: 'Stall Delivery',
                          isPendingTab: true,
                          selectedCashOrderIds: _selectedCashOrderIds,
                          selectionNotifier: _selectionNotifier,
                          onToggleSelect: _toggleCashOrderSelection,
                        ),
                        _ExpoOrdersTabKeepAlive(
                          orders: bookingOrders
                              .where((o) => _matchesOrderSearch(o, query))
                              .toList(),
                          isDark: isDark,
                          tabTitle: 'Booking',
                          isPendingTab: true,
                          selectedCashOrderIds: _selectedCashOrderIds,
                          selectionNotifier: _selectionNotifier,
                          onToggleSelect: _toggleCashOrderSelection,
                        ),
                        _ExpoOrdersTabKeepAlive(
                          orders: completedOrders
                              .where((o) => _matchesOrderSearch(o, query))
                              .toList(),
                          isDark: isDark,
                          tabTitle: 'Completed',
                          isPendingTab: false,
                          selectedCashOrderIds: _selectedCashOrderIds,
                          selectionNotifier: _selectionNotifier,
                          onToggleSelect: _toggleCashOrderSelection,
                        ),
                      ],
                    );
                      },
                    ),
                  ),

                  // Bottom Cash Batch Collection & Verification Bar
                  ValueListenableBuilder<int>(
                    valueListenable: _selectionNotifier,
                    builder: (context, _, __) {
                      if (_selectedCashOrderIds.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      final double batchTotalCash = allOrders
                          .where((o) => _selectedCashOrderIds.contains(o.id))
                          .fold(0.0, (sum, o) => sum + o.pendingCashToCollect);
                      return _buildBatchVerificationBottomBar(
                        selectedCount: _selectedCashOrderIds.length,
                        totalCash: batchTotalCash,
                        allOrders: allOrders,
                        isDark: isDark,
                      );
                    },
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  /// Banner with exhibition location, dates, and sales user filter dropdown
  Widget _buildHeaderAndFilterBar({
    required Exhibition currentEx,
    required Map<String, String> distinctUsers,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF0D2137)
            : primaryBlue.withValues(alpha: 0.06),
        border: Border(
          bottom: BorderSide(
            color: isDark
                ? Colors.white10
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.location_on_rounded, size: 15, color: primaryBlue),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  currentEx.location,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_formatDate(currentEx.startDate).split(',').first} - ${_formatDate(currentEx.endDate).split(',').first}',
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // User Filter Row
          Row(
            children: [
              const Icon(Icons.filter_alt_rounded, size: 16, color: primaryBlue),
              const SizedBox(width: 6),
              const Text(
                'Filter by User:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Autocomplete<MapEntry<String, String>>(
                  displayStringForOption: (option) => option.value,
                  optionsBuilder: (TextEditingValue textEditingValue) {
                    final query = textEditingValue.text.trim().toLowerCase();
                    final entries = distinctUsers.entries.toList()
                      ..sort((a, b) => a.value
                          .toLowerCase()
                          .compareTo(b.value.toLowerCase()));
                    if (query.isEmpty) return entries;
                    return entries.where(
                        (e) => e.value.toLowerCase().contains(query));
                  },
                  onSelected: (MapEntry<String, String> selection) {
                    setState(() {
                      _selectedFilterUserId = selection.key;
                      _clearBatchSelection();
                    });
                  },
                  fieldViewBuilder: (
                    context,
                    textController,
                    focusNode,
                    onFieldSubmitted,
                  ) {
                    if (_selectedFilterUserId == null &&
                        textController.text.isNotEmpty &&
                        !focusNode.hasFocus) {
                      textController.clear();
                    }
                    return SizedBox(
                      height: 36,
                      child: TextField(
                        controller: textController,
                        focusNode: focusNode,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                        decoration: InputDecoration(
                          hintText: _selectedFilterUserId != null
                              ? (distinctUsers[_selectedFilterUserId] ??
                                  'Search user...')
                              : 'Search user (All Users)...',
                          hintStyle: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                          prefixIcon: const Icon(Icons.search_rounded,
                              size: 16, color: primaryBlue),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 0),
                          filled: true,
                          fillColor: isDark
                              ? const Color(0xFF132847)
                              : Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                              color: isDark ? Colors.white24 : Colors.black12,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                              color: _selectedFilterUserId != null
                                  ? primaryBlue
                                  : (isDark ? Colors.white24 : Colors.black12),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: const BorderSide(
                                color: primaryBlue, width: 1.5),
                          ),
                        ),
                      ),
                    );
                  },
                  optionsViewBuilder: (context, onSelected, options) {
                    return Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(8),
                        color: isDark ? const Color(0xFF132847) : Colors.white,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                              maxHeight: 220, maxWidth: 280),
                          child: ListView.builder(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            itemCount: options.length,
                            itemBuilder: (context, index) {
                              final opt = options.elementAt(index);
                              final isSelected =
                                  opt.key == _selectedFilterUserId;
                              return ListTile(
                                dense: true,
                                title: Text(
                                  opt.value,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: isSelected
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: isSelected
                                        ? primaryBlue
                                        : (isDark
                                            ? Colors.white
                                            : Colors.black87),
                                  ),
                                ),
                                onTap: () => onSelected(opt),
                              );
                            },
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (_selectedFilterUserId != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  tooltip: 'Clear Filter',
                  onPressed: () {
                    setState(() {
                      _selectedFilterUserId = null;
                      _clearBatchSelection();
                    });
                  },
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Sticky bottom card showing total cash to collect and bulk verify button
  Widget _buildBatchVerificationBottomBar({
    required int selectedCount,
    required double totalCash,
    required List<ExpoOrder> allOrders,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F243E) : Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: primaryBlue.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '$selectedCount selected',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: primaryBlue,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'User: $_batchClaimedUserName',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Text(
                            'Collect Cash: ',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '₹${totalCash.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: primaryGreen,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _clearBatchSelection,
                  child: const Text('Clear', style: TextStyle(color: Colors.grey)),
                ),
                const SizedBox(width: 4),
                ElevatedButton.icon(
                  onPressed: _isBatchVerifying
                      ? null
                      : () => _verifyBatchCashOrders(allOrders),
                  icon: _isBatchVerifying
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_circle_outline_rounded, size: 18),
                  label: Text(
                    _isBatchVerifying ? 'Verifying...' : 'Verify All',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryGreen,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Lightweight stateful wrapper using AutomaticKeepAliveClientMixin.
/// Keeps list state in memory when switching tabs so low-end budget devices
/// don't stutter, lag, or reconstruct widgets during tab transitions.
class _ExpoOrdersTabKeepAlive extends StatefulWidget {
  final List<ExpoOrder> orders;
  final bool isDark;
  final String tabTitle;
  final bool isPendingTab;
  final Set<String> selectedCashOrderIds;
  final ValueNotifier<int> selectionNotifier;
  final ValueChanged<ExpoOrder> onToggleSelect;

  const _ExpoOrdersTabKeepAlive({
    required this.orders,
    required this.isDark,
    required this.tabTitle,
    required this.isPendingTab,
    required this.selectedCashOrderIds,
    required this.selectionNotifier,
    required this.onToggleSelect,
  });

  @override
  State<_ExpoOrdersTabKeepAlive> createState() =>
      _ExpoOrdersTabKeepAliveState();
}

class _ExpoOrdersTabKeepAliveState extends State<_ExpoOrdersTabKeepAlive>
    with AutomaticKeepAliveClientMixin {
  final Set<String> _expandedOrderIds = {};

  @override
  bool get wantKeepAlive => true;

  Color _getOrderTypeColor(String type) {
    switch (type) {
      case 'Spot Delivery':
        return const Color(0xFF10B981);
      case 'Booking':
        return primaryBlue;
      case 'Stall Delivery':
        return const Color(0xFFFF6F00);
      default:
        return primaryBlue;
    }
  }

  Widget _buildPartStatusBadge({
    required String label,
    required bool verified,
  }) {
    final color = verified ? primaryGreen : Colors.orange.shade800;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            verified ? Icons.check_circle_rounded : Icons.hourglass_top_rounded,
            size: 11,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (widget.orders.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              widget.isPendingTab
                  ? Icons.verified_user_outlined
                  : Icons.task_alt_rounded,
              size: 56,
              color: primaryBlue.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 12),
            Text(
              'No ${widget.tabTitle} Orders',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: widget.isDark ? Colors.white70 : Colors.black87,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.isPendingTab
                  ? 'Orders waiting for accounts verification will appear here.'
                  : 'Completed and delivered orders will appear here.',
              style: TextStyle(
                fontSize: 12,
                color: widget.isDark ? Colors.white38 : Colors.black45,
              ),
            ),
          ],
        ),
      );
    }

    final currentUserId = FirebaseAuth.instance.currentUser?.uid ?? '';
    final now = DateTime.now();

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        16,
        14,
        16,
        widget.selectedCashOrderIds.isNotEmpty ? 100 : 24,
      ),
      itemCount: widget.orders.length,
      itemBuilder: (context, index) {
        final order = widget.orders[index];
        final typeColor = _getOrderTypeColor(order.orderType);
        final bool isCash = order.hasCashComponent;
        final bool canSelectCash = widget.isPendingTab && order.hasUnverifiedCash;
        final bool isClaimedByOther =
            order.isClaimedByOtherUser(currentUserId, now);
        final double cashAmount = order.pendingCashToCollect;

        return ValueListenableBuilder<int>(
          valueListenable: widget.selectionNotifier,
          builder: (context, _, __) {
            final bool isSelected = widget.selectedCashOrderIds.contains(order.id);
            final bool isPickedUpAndVerified =
                order.orderType == 'Stall Delivery' &&
                order.stallPickupStatus == 'Picked Up' &&
                order.status == 'Completed';
            return Card(
          key: ValueKey(order.id),
          margin: const EdgeInsets.only(bottom: 12),
          elevation: isSelected ? 3 : 1.5,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: isSelected
                  ? primaryGreen
                  : (isClaimedByOther
                      ? Colors.amber.shade700
                      : (isPickedUpAndVerified
                          ? primaryGreen.withValues(alpha: 0.45)
                          : (widget.isDark
                              ? Colors.white12
                              : Colors.black.withValues(alpha: 0.08)))),
              width: isSelected ? 2 : (isClaimedByOther ? 1.5 : 1),
            ),
          ),
          surfaceTintColor: Colors.transparent,
          color: isSelected
              ? (widget.isDark
                  ? const Color(0xFF132D4A)
                  : const Color(0xFFEBF5FF))
              : (isPickedUpAndVerified
                  ? (widget.isDark
                      ? const Color(0xFF0E2C24)
                      : const Color(0xFFF0FDF4))
                  : (widget.isDark ? const Color(0xFF0F243E) : Colors.white)),
          child: InkWell(
            onTap: canSelectCash
                ? () => widget.onToggleSelect(order)
                : () async {
                    final currentUserName =
                        UserCacheService.instance.username ?? 'Accounts User';
                    final uid = FirebaseAuth.instance.currentUser?.uid;
                    if (widget.isPendingTab &&
                        order.status != 'Completed' &&
                        uid != null &&
                        uid.isNotEmpty) {
                      final claimRes = await ExpoService.instance
                          .claimOrderForVerification(
                        orderId: order.id,
                        userId: uid,
                        userName: currentUserName,
                      );
                      if (!context.mounted) return;
                      if (claimRes['success'] != true) {
                        final claimedBy = claimRes['claimed_by_name'] ??
                            claimRes['message'] ??
                            'Another user';
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                                'Order is currently being reviewed by $claimedBy.'),
                            backgroundColor: Colors.orange.shade800,
                          ),
                        );
                        return;
                      }
                    }
                    if (!context.mounted) return;
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ExpoOrderDetailPage(
                          order: order,
                          currentUserId: uid,
                        ),
                      ),
                    );
                  },
            onLongPress: () async {
              final currentUserName =
                  UserCacheService.instance.username ?? 'Accounts User';

              // Only perform queue claim lock on pending verification orders
              if (order.status != 'Completed') {
                final claimResult = await ExpoService.instance
                    .claimOrderForVerification(
                  orderId: order.id,
                  userId: currentUserId,
                  userName: currentUserName,
                );

                if (claimResult['success'] != true) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          claimResult['message'] ??
                              'Order is currently being verified by another accounts user.',
                        ),
                        backgroundColor: Colors.amber.shade800,
                      ),
                    );
                  }
                  return;
                }
              }

              if (!context.mounted) return;
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ExpoOrderDetailPage(
                    order: order,
                    currentUserId: currentUserId,
                  ),
                ),
              );
            },
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isClaimedByOther) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock_clock_rounded,
                              size: 14, color: Colors.amber.shade900),
                          const SizedBox(width: 4),
                          Text(
                            'In review by ${order.claimedByName ?? "another user"}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber.shade900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Top row: Checkbox (for Cash orders), Shop name & Order type badge
                  Row(
                    children: [
                      if (canSelectCash) ...[
                        InkWell(
                          onTap: () => widget.onToggleSelect(order),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(2, 6, 10, 6),
                            child: isClaimedByOther
                                ? Icon(
                                    Icons.lock_clock_rounded,
                                    color: Colors.amber.shade700,
                                    size: 28,
                                  )
                                : Icon(
                                    isSelected
                                        ? Icons.check_box_rounded
                                        : Icons.check_box_outline_blank_rounded,
                                    color: isSelected ? primaryGreen : Colors.grey,
                                    size: 32,
                                  ),
                          ),
                        ),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (order.billNumber != null) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    margin: const EdgeInsets.only(right: 6),
                                    decoration: BoxDecoration(
                                      color: primaryBlue.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      '#${order.billNumber}',
                                      style: const TextStyle(
                                        color: primaryBlue,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                                Expanded(
                                  child: Text(
                                    order.shopName,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: widget.isDark ? Colors.white : Colors.black87,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (order.customerName.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                order.customerName,
                                style: TextStyle(
                                  fontSize: 13,
                                  color:
                                      widget.isDark ? Colors.white70 : Colors.black54,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: typeColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: typeColor),
                            ),
                            child: Text(
                              order.orderType == 'Stall Delivery' &&
                                      order.stallPickupStatus == 'Picked Up'
                                  ? 'Stall Delivery → Picked Up'
                                  : order.orderType,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: typeColor,
                              ),
                            ),
                          ),
                          if (order.orderType == 'Stall Delivery' &&
                              order.stallPickupStatus != 'Picked Up' &&
                              order.status == 'Completed') ...[
                            const SizedBox(height: 4),
                            Text(
                              'Initial Verification Done',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: widget.isDark
                                    ? const Color(0xFFFFD54F)
                                    : const Color(0xFFB78103),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Location & Phone
                  Row(
                    children: [
                      if (order.place.isNotEmpty) ...[
                        Icon(Icons.place_rounded,
                            size: 14,
                            color: widget.isDark ? Colors.white54 : Colors.black45),
                        const SizedBox(width: 4),
                        Text(
                          order.place,
                          style: TextStyle(
                            fontSize: 12,
                            color: widget.isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      if (order.phone.isNotEmpty) ...[
                        Icon(Icons.phone_rounded,
                            size: 14,
                            color: widget.isDark ? Colors.white54 : Colors.black45),
                        const SizedBox(width: 4),
                        Text(
                          order.phone,
                          style: TextStyle(
                            fontSize: 12,
                            color: widget.isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),

                  // User(s) who handled the order & Branch
                  Row(
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: widget.isDark ? Colors.white54 : Colors.black45,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'By: ${order.createdUserName} (${order.preferredBranch})',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.normal,
                            color: widget.isDark
                                ? Colors.white54
                                : Colors.black54,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            DateFormat('hh:mm a')
                                .format(order.orderDate.toLocal()),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: widget.isDark
                                  ? Colors.white60
                                  : Colors.black54,
                            ),
                          ),
                          Text(
                            DateFormat('dd MMM yyyy').format(order.orderDate),
                            style: TextStyle(
                              fontSize: 11,
                              color: widget.isDark
                                  ? Colors.white38
                                  : Colors.black45,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),
                  const Divider(height: 1),
                  const SizedBox(height: 10),

                  // Payment mode & Cash amount to collect tag
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isCash
                                ? Icons.payments_rounded
                                : Icons.account_balance_rounded,
                            size: 16,
                            color: isCash ? primaryGreen : primaryBlue,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Payment: ${ExpoOrder.normalizePaymentMode(order.paymentMode)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: widget.isDark
                                  ? Colors.white70
                                  : Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      if (isCash && cashAmount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: primaryGreen.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'Cash: ₹${cashAmount.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: primaryGreen,
                            ),
                          ),
                        ),
                      if (order.effectivePaymentProofUrls.isNotEmpty ||
                          order.effectivePickupPaymentProofUrls.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: primaryBlue.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.receipt_rounded,
                                  size: 12, color: primaryBlue),
                              const SizedBox(width: 3),
                              Text(
                                () {
                                  final total =
                                      order.effectivePaymentProofUrls.length +
                                          order
                                              .effectivePickupPaymentProofUrls
                                              .length;
                                  return total > 1
                                      ? '$total Receipts attached'
                                      : 'Receipt attached';
                                }(),
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: primaryBlue,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  if (widget.isPendingTab &&
                      order.isSplitPayment &&
                      order.cashVerified != order.onlineVerified) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (order.cashVerified) ...[
                          _buildPartStatusBadge(
                            label:
                                'Cash Verified${(order.cashVerifiedByName ?? '').isNotEmpty ? ' by ${order.cashVerifiedByName}' : ''}',
                            verified: true,
                          ),
                          _buildPartStatusBadge(
                            label: '${order.onlineMethodLabel} Pending Verification',
                            verified: false,
                          ),
                        ] else if (order.onlineVerified) ...[
                          _buildPartStatusBadge(
                            label:
                                '${order.onlineMethodLabel} Verified${(order.onlineVerifiedByName ?? '').isNotEmpty ? ' by ${order.onlineVerifiedByName}' : ''}',
                            verified: true,
                          ),
                          _buildPartStatusBadge(
                            label: 'Cash Pending Verification',
                            verified: false,
                          ),
                        ],
                      ],
                    ),
                  ],

                  // Expandable Item Breakdown
                  if (order.items.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Divider(height: 1),
                    InkWell(
                      onTap: () {
                        setState(() {
                          if (_expandedOrderIds.contains(order.id)) {
                            _expandedOrderIds.remove(order.id);
                          } else {
                            _expandedOrderIds.add(order.id);
                          }
                        });
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Items (${order.items.length})',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: widget.isDark
                                    ? Colors.white70
                                    : Colors.black87,
                              ),
                            ),
                            AnimatedRotation(
                              turns: _expandedOrderIds.contains(order.id)
                                  ? 0.5
                                  : 0.0,
                              duration: const Duration(milliseconds: 200),
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 20,
                                color: widget.isDark
                                    ? Colors.white70
                                    : Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeInOut,
                      child: _expandedOrderIds.contains(order.id)
                          ? Container(
                              width: double.infinity,
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: widget.isDark
                                    ? Colors.white.withValues(alpha: 0.04)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                children: order.items.map((item) {
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 2),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${item.itemName} x${item.qty}',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: widget.isDark
                                                  ? Colors.white70
                                                  : Colors.black87,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '₹${item.total.toStringAsFixed(2)}',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: widget.isDark
                                                ? Colors.white
                                                : Colors.black87,
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }).toList(),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ] else ...[
                    const SizedBox(height: 10),
                  ],

                  const Divider(height: 1),
                  const SizedBox(height: 10),

                  // Bottom info: Advance total, Payment split & Tap indicator
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Advance: ₹${order.advanceAmount.toStringAsFixed(2)}',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: (order.orderType == 'Stall Delivery' &&
                                        order.stallPickupStatus == 'Picked Up')
                                    ? (widget.isDark
                                        ? Colors.white
                                        : Colors.black87)
                                    : primaryGreen,
                              ),
                            ),
                            if (order.cashAmount > 0 || order.onlineAmount > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 2,
                                  children: [
                                    if (order.cashAmount > 0)
                                      Text(
                                        'Cash: ₹${order.cashAmount.toStringAsFixed(2)}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: widget.isDark
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                    if (order.onlineAmount > 0)
                                      Text(
                                        '${ExpoOrder.onlineLabelForMode(order.paymentMode)}: ₹${order.onlineAmount.toStringAsFixed(2)}',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: widget.isDark
                                              ? Colors.white70
                                              : Colors.black54,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            (!widget.isPendingTab ||
                                    order.status == 'Completed')
                                ? 'Tap to view'
                                : (order.isSplitPayment &&
                                        order.cashVerified &&
                                        !order.onlineVerified)
                                    ? 'Tap to verify ${order.onlineMethodLabel}'
                                    : (order.isSplitPayment &&
                                            order.onlineVerified &&
                                            !order.cashVerified)
                                        ? 'Tap to verify Cash'
                                        : 'Tap to verify',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: primaryBlue.withValues(alpha: 0.8),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.arrow_forward_ios_rounded,
                            size: 13,
                            color: primaryBlue,
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
          },
        );
      },
    );
  }
}
