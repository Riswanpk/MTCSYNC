import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../Navigation/user_cache_service.dart';
import '../Accounts/expo_pdf_service.dart';
import '../Manager/expo_manager_assign_page.dart';
import '../expo_service.dart';

const Color primaryBlue = Color(0xFF005BAC);
const Color primaryGreen = Color(0xFF8CC63F);

/// Displays branch-assigned exhibition orders after Admin has clicked "End Exhibition".
/// Supports Sales, Asst Manager, Manager, and Admin roles with Pending/Delivered tracking.
class ExpoAssignedOrdersPage extends StatefulWidget {
  const ExpoAssignedOrdersPage({super.key});

  @override
  State<ExpoAssignedOrdersPage> createState() => _ExpoAssignedOrdersPageState();
}

class _ExpoAssignedOrdersPageState extends State<ExpoAssignedOrdersPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  String _role = 'sales';
  String _userBranch = '';
  String _username = '';
  bool _isLoadingUser = true;

  String? _selectedExhibitionId; // null = All Ended Expos
  String _selectedSalesmanFilter = 'Me'; // Manager: 'All' | 'Me' | salesman name
  String? _selectedBranchFilter; // Admin: null = All Branches
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _updatingOrderIds = <String>{};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _initUser();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initUser() async {
    try {
      final cache = UserCacheService.instance;
      await cache.ensureLoaded();
      if (mounted) {
        setState(() {
          _role = (cache.role ?? 'sales').trim().toLowerCase();
          _userBranch = (cache.branch ?? '').trim();
          _username = (cache.username ?? '').trim();
          _isLoadingUser = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingUser = false);
    }
  }

  bool get _isAdmin => _role == 'admin';
  bool get _isManager => _role == 'manager';

  bool _hasAssignedSalesman(ExpoOrder o) {
    final s = o.preferredSalesman.trim();
    return s.isNotEmpty && s.toUpperCase() != 'N/A';
  }

  bool _matchesSearch(ExpoOrder o) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    final billStr = o.billNumber != null ? '#${o.billNumber}' : '';
    return o.shopName.toLowerCase().contains(q) ||
        o.customerName.toLowerCase().contains(q) ||
        o.phone.toLowerCase().contains(q) ||
        o.place.toLowerCase().contains(q) ||
        o.district.toLowerCase().contains(q) ||
        o.preferredSalesman.toLowerCase().contains(q) ||
        o.preferredBranch.toLowerCase().contains(q) ||
        billStr.toLowerCase().contains(q);
  }

  Future<void> _callCustomer(String phone) async {
    final cleaned = phone.replaceAll(RegExp(r'[^\d+]'), '');
    if (cleaned.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No valid phone number available.')),
        );
      }
      return;
    }
    final uri = Uri(scheme: 'tel', path: cleaned);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        await launchUrl(uri);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to launch dialer: $e')),
        );
      }
    }
  }

  Future<void> _confirmAndToggleDelivery(
    ExpoOrder order, {
    required bool markDelivered,
  }) async {
    if (markDelivered) {
      await _showMarkDeliveredItemsDialog(order);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Move Back to Pending?'),
        content: Text(
          'Move order for "${order.shopName.isNotEmpty ? order.shopName : order.customerName}" back to Pending?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
              foregroundColor: Colors.white,
            ),
            child: const Text('Mark Pending'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _updatingOrderIds.add(order.id));
    try {
      await ExpoService.instance.updateBranchDeliveryStatus(
        order: order,
        delivered: false,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Order moved back to Pending'),
              backgroundColor: Colors.orange,
            ),
          );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update status: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updatingOrderIds.remove(order.id));
      }
    }
  }

  Future<void> _showMarkDeliveredItemsDialog(ExpoOrder order) async {
    if (order.items.isEmpty) {
      setState(() => _updatingOrderIds.add(order.id));
      try {
        await ExpoService.instance.updateBranchDeliveryStatus(
          order: order,
          delivered: true,
        );
      } finally {
        if (mounted) setState(() => _updatingOrderIds.remove(order.id));
      }
      return;
    }

    final selected = order.items.map((it) => it.isDelivered).toList();
    final originallyDelivered = order.items.map((it) => it.isDelivered).toList();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final allSelected = selected.every((s) => s);
            final hasNewSelection = List.generate(
              order.items.length,
              (i) => selected[i] && !originallyDelivered[i],
            ).any((x) => x);
            final selectedCount = selected.where((s) => s).length;

            return AlertDialog(
              title: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Select Delivered Items',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton(
                    onPressed: allSelected
                        ? null
                        : () {
                            setDialogState(() {
                              for (int i = 0; i < selected.length; i++) {
                                selected[i] = true;
                              }
                            });
                          },
                    child: const Text('Select All'),
                  ),
                ],
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: order.items.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final it = order.items[idx];
                      final locked = originallyDelivered[idx];
                      return CheckboxListTile(
                        value: selected[idx],
                        onChanged: locked
                            ? null
                            : (val) {
                                setDialogState(() {
                                  selected[idx] = val ?? false;
                                });
                              },
                        activeColor: primaryGreen,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                it.itemName,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: locked
                                      ? (isDark
                                          ? Colors.white54
                                          : Colors.black54)
                                      : null,
                                ),
                              ),
                            ),
                            if (locked)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: primaryGreen.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text(
                                  'Delivered',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: primaryGreen,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        subtitle: Text(
                          'Qty: ${it.qty} • ₹${it.total.toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      );
                    },
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: hasNewSelection
                      ? () => Navigator.of(ctx).pop(true)
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: allSelected
                        ? primaryGreen
                        : const Color(0xFFE65100),
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    allSelected
                        ? 'Mark All Delivered'
                        : 'Save Partial ($selectedCount/${order.items.length})',
                  ),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true || !mounted) return;

    final updatedItems = List.generate(
      order.items.length,
      (i) => order.items[i].copyWith(isDelivered: selected[i]),
    );
    final allDelivered = updatedItems.every((it) => it.isDelivered);
    final deliveredCount = updatedItems.where((it) => it.isDelivered).length;

    setState(() => _updatingOrderIds.add(order.id));
    try {
      await ExpoService.instance.updateBranchItemDelivery(
        order: order,
        updatedItems: updatedItems,
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                allDelivered
                    ? 'Order marked as Delivered'
                    : 'Partial delivery saved ($deliveredCount/${order.items.length} items)',
              ),
              backgroundColor:
                  allDelivered ? primaryGreen : const Color(0xFFE65100),
            ),
          );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update delivery: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updatingOrderIds.remove(order.id));
      }
    }
  }

  void _openOrderDetailPage(ExpoOrder order) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (pageCtx) {
          final isDark = Theme.of(pageCtx).brightness == Brightness.dark;
          final baseTheme = Theme.of(pageCtx);
          final detailTheme = baseTheme.copyWith(
            textTheme: baseTheme.textTheme.apply(fontFamily: 'Candara'),
          );
          final addressStr = [order.place, order.district, order.state]
              .where((s) => s.trim().isNotEmpty)
              .join(', ');
          final bookedByStr = order.createdUserBranch.trim().isNotEmpty
              ? '${order.createdUserName} (${order.createdUserBranch.trim()})'
              : order.createdUserName;

          return Theme(
            data: detailTheme,
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontFamily: 'Candara'),
              child: Scaffold(
                backgroundColor:
                    isDark ? const Color(0xFF0A192F) : const Color(0xFFF0F4F8),
                appBar: AppBar(
                  backgroundColor: primaryBlue,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.shopName.isNotEmpty
                            ? order.shopName
                            : order.customerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Candara',
                          fontWeight: FontWeight.bold,
                          fontSize: 17,
                        ),
                      ),
                      if (order.billNumber != null)
                        Text(
                          'Bill #${order.billNumber}',
                          style: const TextStyle(
                            fontFamily: 'Candara',
                            fontSize: 12.5,
                            color: Colors.white70,
                          ),
                        ),
                    ],
                  ),
                ),
                body: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Hero Header Card
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [primaryBlue, Color(0xFF0077CC)],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: [
                                  BoxShadow(
                                    color: primaryBlue.withValues(alpha: 0.22),
                                    blurRadius: 10,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (order.billNumber != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 9, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: Colors.white
                                                .withValues(alpha: 0.18),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            'Bill #${order.billNumber}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      const Spacer(),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 9, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: order.isBranchDelivered
                                              ? primaryGreen
                                              : (order
                                                      .isBranchPartiallyDelivered
                                                  ? const Color(0xFFEF6C00)
                                                  : const Color(0xFFE65100)),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          order.isBranchDelivered
                                              ? 'Delivered'
                                              : (order
                                                      .isBranchPartiallyDelivered
                                                  ? 'Partial (${order.items.where((it) => it.isDelivered).length}/${order.items.length})'
                                                  : 'Pending Delivery'),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11.5,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    order.shopName.isNotEmpty
                                        ? order.shopName
                                        : order.customerName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (order.customerName.isNotEmpty &&
                                      order.shopName.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      order.customerName,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      _heroPill(
                                        Icons.event_available_rounded,
                                        order.exhibitionName,
                                      ),
                                      _heroPill(
                                        Icons.local_offer_rounded,
                                        order.isConvertedToBooking
                                            ? 'Converted from Stall'
                                            : order.orderType,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Order & Customer Details Card
                            _detailSectionCard(
                              isDark: isDark,
                              icon: Icons.assignment_rounded,
                              iconColor: primaryBlue,
                              title: 'Order & Customer Info',
                              child: Column(
                                children: [
                                  _detailRow(
                                    'Order Date',
                                    DateFormat('dd MMM yyyy, hh:mm a')
                                        .format(order.orderDate.toLocal()),
                                    isDark,
                                  ),
                                  if (order.deliveryDate != null)
                                    _detailRow(
                                      'Delivery Date',
                                      DateFormat('dd MMM yyyy')
                                          .format(order.deliveryDate!.toLocal()),
                                      isDark,
                                    ),
                                  _detailRow(
                                      'Branch', order.preferredBranch, isDark),
                                  _detailRow('Salesman',
                                      order.preferredSalesman, isDark),
                                  if (order.phone.isNotEmpty)
                                    _detailRow('Phone', order.phone, isDark),
                                  if (addressStr.isNotEmpty)
                                    _detailRow('Address', addressStr, isDark),
                                  _detailRow('Booked By', bookedByStr, isDark),
                                  _detailRow(
                                    'Payment Mode',
                                    ExpoOrder.normalizePaymentMode(
                                        order.paymentMode),
                                    isDark,
                                  ),
                                  if (order.notes.isNotEmpty)
                                    _detailRow('Notes', order.notes, isDark),
                                ],
                              ),
                            ),

                            if (order.effectivePaymentProofUrls.isNotEmpty ||
                                order.effectivePickupPaymentProofUrls
                                    .isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _detailSectionCard(
                                isDark: isDark,
                                icon: Icons.receipt_long_rounded,
                                iconColor: primaryGreen,
                                title: 'Receipts (Tap to View)',
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (int i = 0;
                                        i <
                                            order.effectivePaymentProofUrls
                                                .length;
                                        i++)
                                      OutlinedButton.icon(
                                        onPressed: () => _showImagePreview(
                                          order.effectivePaymentProofUrls[i],
                                          'Payment Receipt ${i + 1}',
                                        ),
                                        icon: const Icon(
                                          Icons.receipt_long_rounded,
                                          size: 17,
                                        ),
                                        label: Text(
                                          order.effectivePaymentProofUrls
                                                      .length >
                                                  1
                                              ? 'Payment Receipt ${i + 1}'
                                              : 'View Payment Receipt',
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: primaryBlue,
                                          side: BorderSide(
                                            color: primaryBlue.withValues(
                                                alpha: 0.45),
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                    for (int i = 0;
                                        i <
                                            order
                                                .effectivePickupPaymentProofUrls
                                                .length;
                                        i++)
                                      OutlinedButton.icon(
                                        onPressed: () => _showImagePreview(
                                          order
                                              .effectivePickupPaymentProofUrls[i],
                                          'Pickup Receipt ${i + 1}',
                                        ),
                                        icon: const Icon(
                                          Icons.receipt_long_rounded,
                                          size: 17,
                                        ),
                                        label: Text(
                                          order.effectivePickupPaymentProofUrls
                                                      .length >
                                                  1
                                              ? 'Pickup Receipt ${i + 1}'
                                              : 'View Pickup Receipt',
                                        ),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: primaryGreen,
                                          side: BorderSide(
                                            color: primaryGreen.withValues(
                                                alpha: 0.45),
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],

                            const SizedBox(height: 12),
                            // Items Breakdown Card
                            _detailSectionCard(
                              isDark: isDark,
                              icon: Icons.inventory_2_rounded,
                              iconColor: primaryBlue,
                              title: 'Items Breakdown (${order.items.length})',
                              child: Column(
                                children: [
                                  for (int idx = 0;
                                      idx < order.items.length;
                                      idx++)
                                    Builder(builder: (_) {
                                      final it = order.items[idx];
                                      return Container(
                                        margin: EdgeInsets.only(
                                          bottom: idx == order.items.length - 1
                                              ? 0
                                              : 8,
                                        ),
                                        padding: const EdgeInsets.all(11),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? Colors.white
                                                  .withValues(alpha: 0.04)
                                              : const Color(0xFFF6F9FC),
                                          borderRadius:
                                              BorderRadius.circular(11),
                                          border: Border.all(
                                            color: isDark
                                                ? Colors.white12
                                                : primaryBlue.withValues(
                                                    alpha: 0.12),
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Container(
                                                  width: 22,
                                                  height: 22,
                                                  alignment: Alignment.center,
                                                  margin: const EdgeInsets.only(
                                                      right: 8),
                                                  decoration: BoxDecoration(
                                                    color: primaryBlue
                                                        .withValues(alpha: 0.12),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            6),
                                                  ),
                                                  child: Text(
                                                    '${idx + 1}',
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: primaryBlue,
                                                    ),
                                                  ),
                                                ),
                                                Expanded(
                                                  child: Text(
                                                    it.itemName,
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 14,
                                                      color: isDark
                                                          ? Colors.white
                                                          : Colors.black87,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                if (order.isBranchDelivered ||
                                                    it.isDelivered) ...[
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 6,
                                                        vertical: 2),
                                                    margin:
                                                        const EdgeInsets.only(
                                                            right: 6),
                                                    decoration: BoxDecoration(
                                                      color: primaryGreen
                                                          .withValues(
                                                              alpha: 0.14),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              6),
                                                    ),
                                                    child: const Text(
                                                      'Delivered',
                                                      style: TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: primaryGreen,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                Text(
                                                  '₹${it.total.toStringAsFixed(2)}',
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14,
                                                    color: primaryGreen,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (it.mtcCode.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                'MTC: ${it.mtcCode}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: isDark
                                                      ? Colors.white60
                                                      : Colors.black54,
                                                ),
                                              ),
                                            ],
                                            if (it.description.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                it.description,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: isDark
                                                      ? Colors.white60
                                                      : Colors.black54,
                                                ),
                                              ),
                                            ],
                                            const SizedBox(height: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                color: isDark
                                                    ? Colors.white.withValues(
                                                        alpha: 0.05)
                                                    : Colors.white,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                'Qty: ${it.qty} × ₹${it.rate.toStringAsFixed(2)} (${it.gst.toStringAsFixed(0)}% GST ${it.gstType == 1 ? 'Incl.' : 'Excl.'})',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: isDark
                                                      ? Colors.white70
                                                      : Colors.black87,
                                                ),
                                              ),
                                            ),
                                            if (it.photoUrl != null &&
                                                it.photoUrl!.isNotEmpty) ...[
                                              const SizedBox(height: 8),
                                              OutlinedButton.icon(
                                                onPressed: () =>
                                                    _showImagePreview(
                                                        it.photoUrl!,
                                                        it.itemName),
                                                icon: const Icon(
                                                    Icons.photo_camera_rounded,
                                                    size: 15),
                                                label: const Text(
                                                    'View Item Photo'),
                                                style: OutlinedButton.styleFrom(
                                                  foregroundColor: primaryBlue,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 10,
                                                      vertical: 6),
                                                  minimumSize: Size.zero,
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                  side: BorderSide(
                                                    color: primaryBlue
                                                        .withValues(alpha: 0.4),
                                                  ),
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      );
                                    }),
                                ],
                              ),
                            ),

                            const SizedBox(height: 12),
                            // Payment Summary Card
                            _detailSectionCard(
                              isDark: isDark,
                              icon: Icons.account_balance_wallet_rounded,
                              iconColor: primaryGreen,
                              title: 'Payment Summary',
                              child: Column(
                                children: [
                                  _amountRow(
                                      'Grand Total', order.totalAmount, isDark),
                                  _amountRow(
                                    'Advance Paid',
                                    order.advanceAmount,
                                    isDark,
                                    valueColor: primaryGreen,
                                  ),
                                  const Divider(height: 16),
                                  _amountRow(
                                    'Balance Due',
                                    order.balanceAmount,
                                    isDark,
                                    valueColor: order.balanceAmount > 0
                                        ? const Color(0xFFE65100)
                                        : primaryGreen,
                                    bold: true,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F243E) : Colors.white,
                        border: Border(
                          top: BorderSide(
                            color: isDark
                                ? Colors.white12
                                : Colors.black.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (order.phone.isNotEmpty) ...[
                            Expanded(
                              flex: 3,
                              child: OutlinedButton.icon(
                                onPressed: () => _callCustomer(order.phone),
                                icon: const Icon(Icons.call_rounded, size: 17),
                                label: const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Call',
                                    maxLines: 1,
                                    softWrap: false,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: primaryBlue,
                                  side: const BorderSide(color: primaryBlue),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 12),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            flex: 3,
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  ExpoPdfService.instance.exportOrderPdf(order),
                              icon: const Icon(Icons.picture_as_pdf_rounded,
                                  size: 17),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'PDF',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.deepPurple,
                                side:
                                    const BorderSide(color: Colors.deepPurple),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 5,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                Navigator.of(pageCtx).pop();
                                _confirmAndToggleDelivery(
                                  order,
                                  markDelivered: !order.isBranchDelivered,
                                );
                              },
                              icon: Icon(
                                order.isBranchDelivered
                                    ? Icons.undo_rounded
                                    : Icons.check_circle_rounded,
                                size: 17,
                              ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  order.isBranchDelivered
                                      ? 'Mark Pending'
                                      : 'Mark Delivered',
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: order.isBranchDelivered
                                    ? Colors.orange
                                    : primaryGreen,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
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
    );
  }

  Widget _heroPill(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailSectionCard({
    required bool isDark,
    required IconData icon,
    required Color iconColor,
    required String title,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132238) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 17, color: iconColor),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  void _showImagePreview(String url, String title) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppBar(
              title: Text(title, style: const TextStyle(fontSize: 16)),
              backgroundColor: primaryBlue,
              foregroundColor: Colors.white,
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 420),
              child: InteractiveViewer(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox(
                    height: 180,
                    child: Center(child: Text('Failed to load image')),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              '$label:',
              style: TextStyle(
                fontSize: 12.5,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _amountRow(
    String label,
    double amount,
    bool isDark, {
    Color? valueColor,
    bool bold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w500,
              fontSize: bold ? 14 : 13,
            ),
          ),
          Text(
            '₹${amount.toStringAsFixed(2)}',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: bold ? 15 : 13.5,
              color: valueColor ?? (isDark ? Colors.white : Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_isLoadingUser) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return StreamBuilder<List<Exhibition>>(
      stream: ExpoService.instance.streamExhibitions(),
      builder: (context, exSnapshot) {
        if (exSnapshot.connectionState == ConnectionState.waiting &&
            !exSnapshot.hasData) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Post-EXPO Orders'),
              backgroundColor: primaryBlue,
              foregroundColor: Colors.white,
            ),
            body: const Center(child: CircularProgressIndicator()),
          );
        }

        final endedExhibitions =
            (exSnapshot.data ?? []).where((e) => e.isEnded).toList();
        final endedIds = endedExhibitions.map((e) => e.id).toSet();

        if (_selectedExhibitionId != null &&
            !endedIds.contains(_selectedExhibitionId)) {
          _selectedExhibitionId = null;
        }

        return StreamBuilder<List<ExpoOrder>>(
          stream: ExpoService.instance.streamAllOrders(),
          builder: (context, orderSnap) {
            final allOrders = orderSnap.data ?? [];

            final normalizedUserBranch = _userBranch.trim().toUpperCase();
            final normalizedUsername = _username.trim().toLowerCase();

            // Unassigned count for manager's quick action badge
            final int unassignedBranchCount = _isManager
                ? allOrders.where((o) {
                    if (!endedIds.contains(o.exhibitionId)) return false;
                    if (o.orderType == 'Spot Delivery') return false;
                    if (o.preferredBranch.trim().toUpperCase() !=
                        normalizedUserBranch) {
                      return false;
                    }
                    return !_hasAssignedSalesman(o);
                  }).length
                : 0;

            // Role-scoped assigned orders from ended exhibitions
            final roleOrders = allOrders.where((o) {
              if (!endedIds.contains(o.exhibitionId)) return false;
              if (o.orderType == 'Spot Delivery') return false;
              if (!_hasAssignedSalesman(o)) return false;

              if (_isAdmin) {
                return true;
              }
              if (o.preferredBranch.trim().toUpperCase() !=
                  normalizedUserBranch) {
                return false;
              }
              if (_isManager) {
                return true;
              }
              // Sales / Asst Manager: orders assigned to current user
              return o.preferredSalesman.trim().toLowerCase() ==
                  normalizedUsername;
            }).toList();

            // Collect branch options for Admin & salesmen options for Manager
            final distinctBranches = roleOrders
                .map((o) => o.preferredBranch.trim())
                .where((b) => b.isNotEmpty && b != 'N/A')
                .toSet()
                .toList()
              ..sort();

            if (_selectedBranchFilter != null &&
                !distinctBranches.contains(_selectedBranchFilter)) {
              _selectedBranchFilter = null;
            }

            final distinctBranchSalesmen = _isManager
                ? (roleOrders
                    .map((o) => o.preferredSalesman.trim())
                    .where((s) =>
                        s.isNotEmpty &&
                        s.toLowerCase() != normalizedUsername)
                    .toSet()
                    .toList()
                  ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())))
                : <String>[];

            if (_isManager &&
                _selectedSalesmanFilter != 'All' &&
                _selectedSalesmanFilter != 'Me' &&
                !distinctBranchSalesmen.contains(_selectedSalesmanFilter)) {
              _selectedSalesmanFilter = 'All';
            }

            // Apply UI filters
            final filtered = roleOrders.where((o) {
              if (_selectedExhibitionId != null &&
                  o.exhibitionId != _selectedExhibitionId) {
                return false;
              }
              if (_isAdmin &&
                  _selectedBranchFilter != null &&
                  o.preferredBranch.trim() != _selectedBranchFilter) {
                return false;
              }
              if (_isManager) {
                if (_selectedSalesmanFilter == 'Me' &&
                    o.preferredSalesman.trim().toLowerCase() !=
                        normalizedUsername) {
                  return false;
                } else if (_selectedSalesmanFilter != 'All' &&
                    _selectedSalesmanFilter != 'Me' &&
                    o.preferredSalesman.trim() != _selectedSalesmanFilter) {
                  return false;
                }
              }
              return _matchesSearch(o);
            }).toList();

            final pendingOrders = filtered
                .where((o) =>
                    !o.isBranchDelivered && !o.isBranchPartiallyDelivered)
                .toList();
            final partialOrders = filtered
                .where((o) => o.isBranchPartiallyDelivered)
                .toList();
            final deliveredOrders =
                filtered.where((o) => o.isBranchDelivered).toList();

            return Scaffold(
              backgroundColor:
                  isDark ? const Color(0xFF0A1628) : const Color(0xFFF4F7FB),
              appBar: AppBar(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Post-EXPO Orders',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                    ),
                    Text(
                      _isAdmin
                          ? 'All Branches'
                          : (_isManager
                              ? 'Branch: $_userBranch'
                              : '$_username • $_userBranch'),
                      style:
                          const TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                  ],
                ),
                backgroundColor: primaryBlue,
                foregroundColor: Colors.white,
                elevation: 0,
                actions: [
                  if (_isManager)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          IconButton(
                            tooltip: 'Assign Unassigned Orders',
                            icon: const Icon(Icons.person_add_alt_1_rounded),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const ExpoManagerAssignPage(),
                                ),
                              );
                            },
                          ),
                          if (unassignedBranchCount > 0)
                            Positioned(
                              right: 6,
                              top: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE65100),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  unassignedBranchCount > 99
                                      ? '99+'
                                      : '$unassignedBranchCount',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
                bottom: TabBar(
                  controller: _tabController,
                  indicatorColor: primaryGreen,
                  indicatorWeight: 3,
                  labelColor: Colors.white,
                  unselectedLabelColor: Colors.white70,
                  tabs: [
                    Tab(text: 'Pending (${pendingOrders.length})'),
                    Tab(text: 'Partial (${partialOrders.length})'),
                    Tab(text: 'Delivered (${deliveredOrders.length})'),
                  ],
                ),
              ),
              body: endedExhibitions.isEmpty
                  ? _buildNoEndedExposState(isDark)
                  : (orderSnap.connectionState == ConnectionState.waiting &&
                          !orderSnap.hasData)
                      ? const Center(child: CircularProgressIndicator())
                      : Column(
                          children: [
                            _buildFiltersAndSummary(
                              endedExhibitions: endedExhibitions,
                              distinctBranches: distinctBranches,
                              distinctBranchSalesmen: distinctBranchSalesmen,
                              isDark: isDark,
                            ),
                            Expanded(
                              child: TabBarView(
                                controller: _tabController,
                                children: [
                                  _buildOrdersList(
                                    orders: pendingOrders,
                                    isDark: isDark,
                                    tabKey: 'pending',
                                  ),
                                  _buildOrdersList(
                                    orders: partialOrders,
                                    isDark: isDark,
                                    tabKey: 'partial',
                                  ),
                                  _buildOrdersList(
                                    orders: deliveredOrders,
                                    isDark: isDark,
                                    tabKey: 'delivered',
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
            );
          },
        );
      },
    );
  }

  Widget _buildNoEndedExposState(bool isDark) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.local_shipping_outlined,
              size: 64,
              color: primaryBlue.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 16),
            Text(
              'No Exhibition Orders Available Yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Assigned EXPO orders will appear here after Admin clicks "End Exhibition".',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFiltersAndSummary({
    required List<Exhibition> endedExhibitions,
    required List<String> distinctBranches,
    required List<String> distinctBranchSalesmen,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F243E) : Colors.white,
        border: Border(
          bottom: BorderSide(
            color:
                isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.06),
          ),
        ),
      ),
      child: Column(
        children: [
          // Exhibition filter + Admin branch dropdown
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.05)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String?>(
                      value: _selectedExhibitionId,
                      isExpanded: true,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                      dropdownColor:
                          isDark ? const Color(0xFF132238) : Colors.white,
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('All Ended Exhibitions'),
                        ),
                        ...endedExhibitions.map((ex) {
                          return DropdownMenuItem<String?>(
                            value: ex.id,
                            child: Text(
                              ex.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }),
                      ],
                      onChanged: (v) =>
                          setState(() => _selectedExhibitionId = v),
                    ),
                  ),
                ),
              ),
              if (_isAdmin && distinctBranches.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String?>(
                        value: _selectedBranchFilter,
                        isExpanded: true,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                        dropdownColor:
                            isDark ? const Color(0xFF132238) : Colors.white,
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('All Branches'),
                          ),
                          ...distinctBranches.map((b) {
                            return DropdownMenuItem<String?>(
                              value: b,
                              child: Text(b),
                            );
                          }),
                        ],
                        onChanged: (v) =>
                            setState(() => _selectedBranchFilter = v),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),

          // Manager salesman filter chips
          if (_isManager) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 32,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _managerFilterChip('All Branch', 'All', isDark),
                  _managerFilterChip('Assigned to Me', 'Me', isDark),
                  ...distinctBranchSalesmen.map(
                    (s) => _managerFilterChip(s, s, isDark),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 8),
          // Search Bar
          TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              hintText: 'Search shop, customer, phone, place or bill...',
              hintStyle: const TextStyle(fontSize: 13),
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              filled: true,
              fillColor: isDark
                  ? Colors.white.withValues(alpha: 0.05)
                  : const Color(0xFFF1F5F9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _managerFilterChip(String label, String value, bool isDark) {
    final selected = _selectedSalesmanFilter == value;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: selected
                ? Colors.white
                : (isDark ? Colors.white70 : Colors.black87),
          ),
        ),
        selected: selected,
        selectedColor: primaryBlue,
        backgroundColor: isDark
            ? Colors.white.withValues(alpha: 0.06)
            : const Color(0xFFF1F5F9),
        onSelected: (_) => setState(() => _selectedSalesmanFilter = value),
      ),
    );
  }

  Widget _buildOrdersList({
    required List<ExpoOrder> orders,
    required bool isDark,
    required String tabKey,
  }) {
    if (orders.isEmpty) {
      final IconData emptyIcon;
      final String emptyTitle;
      final String emptySubtitle;
      if (tabKey == 'delivered') {
        emptyIcon = Icons.task_alt_rounded;
        emptyTitle = 'No Delivered Orders';
        emptySubtitle = 'Orders marked as delivered will appear here.';
      } else if (tabKey == 'partial') {
        emptyIcon = Icons.hourglass_bottom_rounded;
        emptyTitle = 'No Partial Orders';
        emptySubtitle =
            'Orders with partially delivered items will appear here.';
      } else {
        emptyIcon = Icons.inventory_2_outlined;
        emptyTitle = 'No Pending Orders';
        emptySubtitle =
            'Assigned exhibition orders awaiting delivery will appear here.';
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                emptyIcon,
                size: 58,
                color: primaryBlue.withValues(alpha: 0.35),
              ),
              const SizedBox(height: 12),
              Text(
                emptyTitle,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                emptySubtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 30),
      itemCount: orders.length,
      itemBuilder: (context, index) {
        final order = orders[index];
        return _buildOrderCard(order, isDark);
      },
    );
  }

  Widget _buildOrderCard(
    ExpoOrder order,
    bool isDark,
  ) {
    final locationStr = [order.place, order.district, order.state]
        .where((s) => s.trim().isNotEmpty)
        .join(', ');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 1.5,
      color: isDark ? const Color(0xFF0F243E) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.06),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openOrderDetailPage(order),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: Bill #, Order Type / Converted badge
              Row(
                children: [
                  if (order.billNumber != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: primaryBlue.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '#${order.billNumber}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: primaryBlue,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (order.isBranchPartiallyDelivered) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE65100).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: const Color(0xFFE65100).withValues(alpha: 0.4),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        '${order.items.where((it) => it.isDelivered).length}/${order.items.length} Delivered',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFE65100),
                        ),
                      ),
                    ),
                  ],
                  if (order.isConvertedToBooking)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: Colors.amber.shade700, width: 0.8),
                      ),
                      child: Text(
                        'Converted from Stall',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.amber.shade800,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: primaryBlue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        order.orderType,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: primaryBlue,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Shop - Customer Name
              Builder(
                builder: (context) {
                  final shop = order.shopName.trim();
                  final customer = order.customerName.trim();
                  final displayTitle = shop.isNotEmpty && customer.isNotEmpty
                      ? '$shop - $customer'
                      : (shop.isNotEmpty ? shop : customer);
                  final isSmallPhone = MediaQuery.sizeOf(context).width < 380;
                  return Text(
                    displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isSmallPhone ? 13.5 : 15,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),

              // Phone, Location, Delivery Date
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (order.phone.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.phone_rounded,
                            size: 13,
                            color: isDark ? Colors.white54 : Colors.black45),
                        const SizedBox(width: 4),
                        Text(
                          order.phone,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                        ),
                      ],
                    ),
                  if (locationStr.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.place_rounded,
                            size: 13,
                            color: isDark ? Colors.white54 : Colors.black45),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            locationStr,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white70 : Colors.black87,
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (order.deliveryDate != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.event_rounded,
                            size: 13, color: primaryBlue),
                        const SizedBox(width: 4),
                        Text(
                          'Del: ${DateFormat('dd MMM yyyy').format(order.deliveryDate!.toLocal())}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: primaryBlue,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Booked by user & branch
              Row(
                children: [
                  Icon(Icons.person_outline_rounded,
                      size: 14,
                      color: isDark ? primaryGreen : Colors.green.shade700),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      order.createdUserBranch.trim().isNotEmpty
                          ? '${order.createdUserName} (${order.createdUserBranch.trim()})'
                          : order.createdUserName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark ? primaryGreen : Colors.green.shade800,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 10),

              // Financial summary
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Total: ₹${order.totalAmount.toStringAsFixed(0)}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      Text(
                        'Advance Paid: ₹${order.advanceAmount.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: primaryGreen,
                        ),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Balance Due',
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                      Text(
                        '₹${order.balanceAmount.toStringAsFixed(0)}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: order.balanceAmount > 0
                              ? const Color(0xFFE65100)
                              : primaryGreen,
                        ),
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
  }
}
