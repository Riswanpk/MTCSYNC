import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../expo_service.dart';

const Color primaryBlue = Color(0xFF005BAC);
const Color primaryGreen = Color(0xFF8CC63F);

///Report view modes for the bottom report selector
enum ExpoReportType {
  branchwise('Branchwise Amounts', Icons.account_tree_rounded),
  advanceBranchwise('Advance Branchwise', Icons.savings_rounded),
  paymentMode('Payment Mode Breakdown', Icons.account_balance_wallet_rounded),
  salesRep('Sales Rep Performance', Icons.badge_rounded),
  orderType('Order Type Summary', Icons.category_rounded),
  dailyTrend('Daily Trend', Icons.calendar_today_rounded),
  districtState('District & State Reach', Icons.location_on_rounded);

  final String title;
  final IconData icon;
  const ExpoReportType(this.title, this.icon);
}

/// Modern, sleek, and high-performance Dashboard for Expo Accounts (`expo_acc`).
/// Displays data only after the user explicitly selects an exhibition at the top.
class ExpoAccountsDashboardPage extends StatefulWidget {
  final bool isAdmin;
  const ExpoAccountsDashboardPage({super.key, this.isAdmin = false});

  @override
  State<ExpoAccountsDashboardPage> createState() =>
      _ExpoAccountsDashboardPageState();
}

class _ExpoAccountsDashboardPageState extends State<ExpoAccountsDashboardPage> {
  Exhibition? _selectedExhibition;
  late ExpoReportType _selectedReportType;
  int? _selectedDayIndex;
  final Set<String> _expandedPaymentModes = {};
  String? _ordersStreamExId;
  Stream<List<ExpoOrder>>? _ordersStream;

  @override
  void initState() {
    super.initState();
    _selectedReportType = widget.isAdmin
        ? ExpoReportType.branchwise
        : ExpoReportType.advanceBranchwise;
    _verifiedOnly = !widget.isAdmin;
  }

  List<ExpoReportType> get _availableReports => widget.isAdmin
      ? ExpoReportType.values
      : const [
          ExpoReportType.advanceBranchwise,
          ExpoReportType.paymentMode,
          ExpoReportType.dailyTrend,
        ];

  // Filter toggle: whether to show All Orders or Verified/Completed Only
  bool _verifiedOnly = false;

  final NumberFormat _currencyFmt = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );

  final NumberFormat _compactFmt = NumberFormat.compactCurrency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 1,
  );

  String _formatMoney(double amount, {bool compact = false}) {
    if (compact && amount >= 100000) {
      return _compactFmt.format(amount);
    }
    return _currencyFmt.format(amount.round());
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final localA = a.toLocal();
    final localB = b.toLocal();
    return localA.year == localB.year &&
        localA.month == localB.month &&
        localA.day == localB.day;
  }

  /// Grand total of the bill.
  double _effectiveOrderValue(ExpoOrder o) => o.totalAmount;

  bool _isTreatedAsSpotDelivery(ExpoOrder o) =>
      o.orderType == 'Spot Delivery' ||
      (o.orderType == 'Stall Delivery' && o.stallPickupStatus == 'Picked Up');

  /// Effective collected total for an order:
  /// Spot Delivery = full totalAmount, Stall = advanceAmount + pickupAmount, Booking = advanceAmount.
  double _effectiveAdvance(ExpoOrder o, {DateTime? day}) {
    if (day == null) return o.totalPaidAmount;
    double sum = 0.0;
    if (_isSameDay(o.orderDate, day)) sum += o.initialPaidAmount;
    if (o.pickupAmount > 0 &&
        o.pickedUpAt != null &&
        _isSameDay(o.pickedUpAt!, day)) {
      sum += o.pickupAmount;
    }
    return sum;
  }

  void _showReportTypeSelector(BuildContext context, bool isDark) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF132238) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 20,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: primaryBlue.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.analytics_rounded,
                        color: primaryBlue,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Select Report Type',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0A1628),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: _availableReports.map((type) {
                        final isSelected = _selectedReportType == type;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: isSelected
                                ? primaryBlue.withValues(
                                    alpha: isDark ? 0.25 : 0.08,
                                  )
                                : (isDark
                                      ? Colors.white.withValues(alpha: 0.03)
                                      : const Color(0xFFF7F9FC)),
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () {
                                setState(() => _selectedReportType = type);
                                Navigator.pop(ctx);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: isSelected
                                        ? primaryGreen
                                        : Colors.transparent,
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? primaryGreen
                                            : primaryBlue.withValues(
                                                alpha: 0.1,
                                              ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        type.icon,
                                        size: 18,
                                        color: isSelected
                                            ? Colors.white
                                            : primaryBlue,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        type.title,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: isSelected
                                              ? FontWeight.bold
                                              : FontWeight.w600,
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF1A2536),
                                        ),
                                      ),
                                    ),
                                    if (isSelected)
                                      const Icon(
                                        Icons.check_circle_rounded,
                                        color: primaryGreen,
                                        size: 20,
                                      )
                                    else
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: isDark
                                            ? Colors.white38
                                            : Colors.grey.shade400,
                                        size: 20,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0A1628) : const Color(0xFFF4F7FB);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        title: const Text(
          'Expo Accounts Dashboard',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
        backgroundColor: primaryBlue,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (_selectedExhibition != null && widget.isAdmin)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () {
                    setState(() => _verifiedOnly = !_verifiedOnly);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: _verifiedOnly
                          ? primaryGreen
                          : Colors.white.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _verifiedOnly
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _verifiedOnly
                              ? Icons.verified_rounded
                              : Icons.all_inclusive_rounded,
                          size: 14,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _verifiedOnly ? 'Verified Only' : 'All Orders',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: StreamBuilder<List<Exhibition>>(
        stream: ExpoService.instance.streamExhibitions(),
        builder: (context, exSnapshot) {
          if (exSnapshot.connectionState == ConnectionState.waiting &&
              !exSnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final exhibitions = exSnapshot.data ?? [];

          // Keep _selectedExhibition synced if updated in stream
          if (_selectedExhibition != null) {
            final match = exhibitions.where(
              (e) => e.id == _selectedExhibition!.id,
            );
            if (match.isNotEmpty) {
              _selectedExhibition = match.first;
            } else {
              _selectedExhibition = null;
            }
          } else if (exhibitions.isNotEmpty) {
            final active = exhibitions.where((e) => e.isActive).toList();
            if (active.isNotEmpty) {
              _selectedExhibition = active.first;
            } else {
              final sorted = List<Exhibition>.from(exhibitions)
                ..sort((a, b) => b.endDate.compareTo(a.endDate));
              _selectedExhibition = sorted.first;
            }
          }

          return Column(
            children: [
              // Top Exhibition Selector Bar
              _buildExhibitionSelectorHeader(exhibitions, isDark),

              // Main Content Area
              Expanded(
                child: _selectedExhibition == null
                    ? _buildSelectExpoPrompt(exhibitions, isDark)
                    : _buildDashboardBody(_selectedExhibition!, isDark),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: _selectedExhibition == null
          ? null
          : _buildBottomReportSelectorBar(context, isDark),
    );
  }

  /// Header bar allowing the user to select an exhibition from a sleek dropdown
  Widget _buildExhibitionSelectorHeader(
    List<Exhibition> exhibitions,
    bool isDark,
  ) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [primaryBlue, Color(0xFF004482)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        boxShadow: [
          BoxShadow(
            color: primaryBlue.withValues(alpha: 0.25),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF132238) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _selectedExhibition != null
                ? primaryGreen
                : Colors.white.withValues(alpha: 0.3),
            width: 1.5,
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _selectedExhibition?.id,
            isExpanded: true,
            hint: Row(
              children: [
                const Icon(
                  Icons.festival_rounded,
                  color: primaryBlue,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Text(
                  exhibitions.isEmpty
                      ? 'No Exhibitions Found'
                      : 'Select an Exhibition to view Dashboard...',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.blueGrey.shade700,
                  ),
                ),
              ],
            ),
            icon: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: primaryGreen.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.keyboard_arrow_down_rounded,
                color: primaryGreen,
                size: 20,
              ),
            ),
            dropdownColor: isDark ? const Color(0xFF132238) : Colors.white,
            items: exhibitions.map((ex) {
              final dateRange =
                  '${DateFormat('dd MMM').format(ex.startDate)} - ${DateFormat('dd MMM yyyy').format(ex.endDate)}';
              return DropdownMenuItem<String>(
                value: ex.id,
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ex.isActive
                            ? primaryGreen
                            : (ex.isUpcoming ? Colors.amber : Colors.grey),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${ex.name} (${ex.location})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0A1628),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      dateRange,
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white54 : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val == null) return;
              final chosen = exhibitions.firstWhere((e) => e.id == val);
              setState(() {
                _selectedExhibition = chosen;
              });
            },
          ),
        ),
      ),
    );
  }

  /// Displayed before an exhibition is selected
  Widget _buildSelectExpoPrompt(List<Exhibition> exhibitions, bool isDark) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    primaryBlue.withValues(alpha: 0.15),
                    primaryGreen.withValues(alpha: 0.15),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
                border: Border.all(
                  color: primaryGreen.withValues(alpha: 0.4),
                  width: 1.5,
                ),
              ),
              child: const Icon(
                Icons.insert_chart_outlined_rounded,
                size: 44,
                color: primaryBlue,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Select an Exhibition',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF0A1628),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Choose an exhibition from the top dropdown or tap one below to view live financial metrics, advance collections, and detailed reports.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: isDark ? Colors.white60 : Colors.blueGrey.shade600,
              ),
            ),
            if (exhibitions.isNotEmpty) ...[
              const SizedBox(height: 24),
               Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'AVAILABLE EXHIBITIONS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: isDark ? Colors.white54 : Colors.blueGrey,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              ...exhibitions.take(5).map((ex) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: isDark ? const Color(0xFF132238) : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    elevation: 1,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        setState(() {
                          _selectedExhibition = ex;
                          _selectedDayIndex = null;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: primaryBlue.withValues(alpha: 0.15),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: primaryBlue.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.storefront_rounded,
                                color: primaryBlue,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ex.name,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0A1628),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${ex.location} • ${DateFormat('dd MMM yyyy').format(ex.startDate)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white60
                                          : Colors.grey.shade600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 16,
                              color: primaryGreen,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  /// Main dashboard body once an exhibition is selected
  Widget _buildDashboardBody(Exhibition exhibition, bool isDark) {
    if (_ordersStreamExId != exhibition.id || _ordersStream == null) {
      _ordersStreamExId = exhibition.id;
      _ordersStream =
          ExpoService.instance.streamOrders(exhibitionId: exhibition.id);
    }

    return StreamBuilder<List<ExpoOrder>>(
      stream: _ordersStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final rawOrders = (snapshot.data ?? [])
            .where((o) => o.status.toLowerCase() != 'cancelled')
            .toList();
        final orders = _verifiedOnly
            ? rawOrders.where((o) => o.status == 'Completed').toList()
            : rawOrders;

        final now = DateTime.now();

        // Single-pass O(N) calculation of the 6 primary KPIs + supplementary counts
        // Build exhibition days list (Day 1, Day 2, ...)
        final startDay = DateTime(
          exhibition.startDate.year,
          exhibition.startDate.month,
          exhibition.startDate.day,
        );
        final endDay = DateTime(
          exhibition.endDate.year,
          exhibition.endDate.month,
          exhibition.endDate.day,
        );
        final List<DateTime> exhibitionDays = [];
        for (var d = startDay;
            !d.isAfter(endDay) && exhibitionDays.length < 30;
            d = d.add(const Duration(days: 1))) {
          exhibitionDays.add(d);
        }

        final DateTime? selectedDay = (_selectedDayIndex != null &&
                _selectedDayIndex! >= 0 &&
                _selectedDayIndex! < exhibitionDays.length)
            ? exhibitionDays[_selectedDayIndex!]
            : null;

        final filteredOrders = selectedDay != null
            ? orders
                .where((o) =>
                    _isSameDay(o.orderDate, selectedDay) ||
                    (o.pickupAmount > 0 &&
                        o.pickedUpAt != null &&
                        _isSameDay(o.pickedUpAt!, selectedDay)))
                .toList()
            : orders;

        double totalAmount = 0.0;
        double totalExcludedGst = 0.0;
        double totalToday = 0.0;
        double totalExcludedGstToday = 0.0;
        double totalAdvance = 0.0;
        double totalAdvanceToday = 0.0;
        int ordersTotal = 0;
        int ordersToday = 0;

        int verifiedCount = 0;
        int pendingCount = 0;
        double totalBalance = 0.0;

        for (final o in filteredOrders) {
          final isOrderOnSelectedDay =
              selectedDay == null || _isSameDay(o.orderDate, selectedDay);
          final isOrderToday = _isSameDay(o.orderDate, now);
          final isPickupToday = o.pickupAmount > 0 &&
              o.pickedUpAt != null &&
              _isSameDay(o.pickedUpAt!, now);
          final orderVal = _effectiveOrderValue(o);
          final exclGstVal = o.totalExcludedGst;
          final adv = _effectiveAdvance(o, day: selectedDay);

          if (isOrderOnSelectedDay) {
            ordersTotal++;
            totalAmount += orderVal;
            totalExcludedGst += exclGstVal;
            totalBalance += o.balanceAmount;
            if (o.status == 'Completed') {
              verifiedCount++;
            } else {
              pendingCount++;
            }
          }
          totalAdvance += adv;

          if (isOrderToday) {
            ordersToday++;
            totalToday += orderVal;
            totalExcludedGstToday += exclGstVal;
            totalAdvanceToday += o.initialPaidAmount;
          }
          if (isPickupToday) {
            totalAdvanceToday += o.pickupAmount;
          }
        }

        return CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (exhibitionDays.length > 1) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: const Text('All Days'),
                              selected: _selectedDayIndex == null,
                              selectedColor: primaryBlue,
                              labelStyle: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _selectedDayIndex == null
                                    ? Colors.white
                                    : (isDark ? Colors.white70 : Colors.black87),
                              ),
                              onSelected: (_) =>
                                  setState(() => _selectedDayIndex = null),
                            ),
                            const SizedBox(width: 8),
                            ...List.generate(exhibitionDays.length, (idx) {
                              final d = exhibitionDays[idx];
                              final selected = _selectedDayIndex == idx;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(
                                      'Day ${idx + 1} (${DateFormat('dd MMM').format(d)})'),
                                  selected: selected,
                                  selectedColor: primaryGreen,
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: selected
                                        ? Colors.white
                                        : (isDark
                                            ? Colors.white70
                                            : Colors.black87),
                                  ),
                                  onSelected: (_) =>
                                      setState(() => _selectedDayIndex = idx),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    // 6 Core KPI Cards in a sleek 2x3 Grid
                    _buildKpiGrid(
                      totalAmount: totalAmount,
                      totalExcludedGst: totalExcludedGst,
                      totalToday: totalToday,
                      totalExcludedGstToday: totalExcludedGstToday,
                      totalAdvance: totalAdvance,
                      totalAdvanceToday: totalAdvanceToday,
                      ordersToday: ordersToday,
                      ordersTotal: ordersTotal,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 12),

                    // Quick Verification Status & Balance Strip
                    _buildVerificationStatusBanner(
                      verifiedCount: verifiedCount,
                      pendingCount: pendingCount,
                      totalBalance: totalBalance,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 18),

                    // Quick Horizontal Report Type Switcher Chips
                    _buildReportChipStrip(isDark),
                    const SizedBox(height: 12),

                    // Section Title for Active Report
                    Row(
                      children: [
                        Container(
                          width: 4,
                          height: 18,
                          decoration: BoxDecoration(
                            color: primaryGreen,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          _selectedReportType.icon,
                          size: 18,
                          color: isDark ? primaryGreen : primaryBlue,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _selectedReportType.title,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0A1628),
                            ),
                          ),
                        ),
                        Text(
                          '$ordersTotal bills',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white54
                                : Colors.blueGrey.shade600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
            ),

            // Active Report Content
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              sliver: _buildSelectedReportSliver(
                filteredOrders,
                isDark,
                selectedDay: selectedDay,
              ),
            ),
          ],
        );
      },
    );
  }

  /// Builds the 6 required KPI cards:
  /// 1. Total Amount | 2. Total Today
  /// 3. Total Advance | 4. Total Advance Today
  /// 5. No. of Orders Today | 6. No. of Orders Total
  Widget _buildKpiGrid({
    required double totalAmount,
    required double totalExcludedGst,
    required double totalToday,
    required double totalExcludedGstToday,
    required double totalAdvance,
    required double totalAdvanceToday,
    required int ordersToday,
    required int ordersTotal,
    required bool isDark,
  }) {
    return Column(
      children: [
        if (widget.isAdmin) ...[
          Row(
            children: [
              Expanded(
                child: _KpiMetricCard(
                  title: 'Total Amount',
                  value:
                      '${_formatMoney(totalAmount)} (${_formatMoney(totalExcludedGst)})',
                  subtitle: 'Overall Value (Excl. GST)',
                  icon: Icons.currency_rupee_rounded,
                  accentColor: primaryBlue,
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _KpiMetricCard(
                  title: 'Total Today',
                  value:
                      '${_formatMoney(totalToday)} (${_formatMoney(totalExcludedGstToday)})',
                  subtitle: "Today's Value (Excl. GST)",
                  icon: Icons.today_rounded,
                  accentColor: primaryGreen,
                  isDark: isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        // Row 1: Total Advance (Blue) & Total Advance Today (Green)
        Row(
          children: [
            Expanded(
              child: _KpiMetricCard(
                title: 'Total Advance',
                value: _formatMoney(totalAdvance),
                subtitle: 'Spot + Advance Collected',
                icon: Icons.savings_rounded,
                accentColor: primaryBlue,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _KpiMetricCard(
                title: 'Total Advance Today',
                value: _formatMoney(totalAdvanceToday),
                subtitle: 'Collected Today',
                icon: Icons.payments_rounded,
                accentColor: primaryGreen,
                isDark: isDark,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Row 3: No of Orders Today (Blue) & No of Orders Total (Green)
        Row(
          children: [
            Expanded(
              child: _KpiMetricCard(
                title: 'No. of Orders Today',
                value: '$ordersToday',
                subtitle: "Today's Bill Count",
                icon: Icons.receipt_rounded,
                accentColor: primaryBlue,
                isDark: isDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _KpiMetricCard(
                title: 'No. of Orders Total',
                value: '$ordersTotal',
                subtitle: 'Cumulative Bills',
                icon: Icons.receipt_long_rounded,
                accentColor: primaryGreen,
                isDark: isDark,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Compact summary bar showing Verified vs Pending count and Balance Due
  Widget _buildVerificationStatusBanner({
    required int verifiedCount,
    required int pendingCount,
    required double totalBalance,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132238) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: primaryBlue.withValues(alpha: isDark ? 0.3 : 0.12),
        ),
      ),
      child: Row(
        children: [
          _buildMiniStatPill(
            icon: Icons.verified_rounded,
            color: primaryGreen,
            label: 'Verified',
            value: '$verifiedCount',
            isDark: isDark,
          ),
          Container(
            height: 22,
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            color: isDark ? Colors.white12 : Colors.grey.shade200,
          ),
          _buildMiniStatPill(
            icon: Icons.pending_actions_rounded,
            color: Colors.orange.shade700,
            label: 'Pending',
            value: '$pendingCount',
            isDark: isDark,
          ),
          Container(
            height: 22,
            width: 1,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            color: isDark ? Colors.white12 : Colors.grey.shade200,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'Balance Due',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white54 : Colors.grey.shade600,
                  ),
                ),
                Text(
                  _formatMoney(totalBalance, compact: true),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : primaryBlue,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniStatPill({
    required IconData icon,
    required Color color,
    required String label,
    required String value,
    required bool isDark,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: isDark ? Colors.white54 : Colors.grey.shade600,
              ),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF0A1628),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Horizontal quick-scroll chips for switching report types without opening the bottom sheet
  Widget _buildReportChipStrip(bool isDark) {
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: _availableReports.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final type = _availableReports[index];
          final selected = _selectedReportType == type;
          return Material(
            color: selected
                ? primaryBlue
                : (isDark ? const Color(0xFF132238) : Colors.white),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => setState(() => _selectedReportType = type),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: selected
                        ? primaryGreen
                        : (isDark ? Colors.white12 : Colors.grey.shade300),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      type.icon,
                      size: 14,
                      color: selected
                          ? primaryGreen
                          : (isDark ? Colors.white70 : primaryBlue),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      type.title,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.bold
                            : FontWeight.w600,
                        color: selected
                            ? Colors.white
                            : (isDark
                                  ? Colors.white70
                                  : const Color(0xFF1A2536)),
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

  /// Dispatches to the selected report builder
  Widget _buildSelectedReportSliver(
    List<ExpoOrder> orders,
    bool isDark, {
    DateTime? selectedDay,
  }) {
    if (orders.isEmpty) {
      return SliverToBoxAdapter(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF132238) : Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Icon(
                Icons.inbox_rounded,
                size: 48,
                color: primaryBlue.withValues(alpha: 0.35),
              ),
              const SizedBox(height: 10),
              Text(
                'No Orders Yet',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white70 : Colors.blueGrey.shade700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Orders placed under this exhibition will populate this report automatically.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white38 : Colors.grey.shade500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    switch (_selectedReportType) {
      case ExpoReportType.branchwise:
        return _buildBranchwiseReport(orders, isDark, selectedDay: selectedDay);
      case ExpoReportType.advanceBranchwise:
        return _buildBranchwiseReport(orders, isDark,
            selectedDay: selectedDay, advanceOnly: true);
      case ExpoReportType.paymentMode:
        return _buildPaymentModeReport(orders, isDark, selectedDay: selectedDay);
      case ExpoReportType.salesRep:
        return _buildSalesRepReport(orders, isDark, selectedDay: selectedDay);
      case ExpoReportType.orderType:
        return _buildOrderTypeReport(orders, isDark, selectedDay: selectedDay);
      case ExpoReportType.dailyTrend:
        return _buildDailyTrendReport(orders, isDark);
      case ExpoReportType.districtState:
        return _buildDistrictStateReport(orders, isDark,
            selectedDay: selectedDay);
    }
  }


  // ---------------------------------------------------------------------------
  // 1. BRANCHWISE AMOUNTS REPORT
  // ---------------------------------------------------------------------------
  Widget _buildBranchwiseReport(
    List<ExpoOrder> orders,
    bool isDark, {
    DateTime? selectedDay,
    bool advanceOnly = false,
  }) {
    final Map<String, _AggRow> map = {};
    double grandTotal = 0.0;
    double grandAdvance = 0.0;

    for (final o in orders) {
      final rawPref = o.preferredBranch.trim();
      final branch = _isTreatedAsSpotDelivery(o)
          ? 'SPOT DELIVERY'
          : ((rawPref.isNotEmpty && rawPref.toUpperCase() != 'N/A')
                ? rawPref.toUpperCase()
                : (o.createdUserBranch.trim().isNotEmpty
                      ? o.createdUserBranch.trim().toUpperCase()
                      : 'UNASSIGNED'));
      final row = map.putIfAbsent(branch, () => _AggRow(title: branch));
      final isOrderOnDay =
          selectedDay == null || _isSameDay(o.orderDate, selectedDay);
      if (isOrderOnDay) {
        final val = _effectiveOrderValue(o);
        row.bills++;
        row.totalAmount += val;
        row.balanceAmount += o.balanceAmount;
        grandTotal += val;

        double verInit = 0.0;
        if (o.status == 'Completed') {
          verInit = o.initialPaidAmount;
        } else {
          verInit =
              (o.isCashPartVerified ? o.effectiveCashAmount : 0.0) +
              (o.isOnlinePartVerified ? o.effectiveOnlineAmount : 0.0);
        }
        verInit = verInit.clamp(0.0, o.initialPaidAmount);
        row.verifiedAdvance += verInit;
        row.pendingAdvance += (o.initialPaidAmount - verInit);
      }
      final isPickupOnDay = selectedDay == null ||
          (o.pickedUpAt != null && _isSameDay(o.pickedUpAt!, selectedDay));
      if (o.pickupAmount > 0 && isPickupOnDay) {
        double verPick = 0.0;
        if (o.status == 'Completed') {
          verPick = o.pickupAmount;
        } else {
          verPick =
              (o.isCashPartVerified ? o.effectivePickupCashAmount : 0.0) +
              (o.isOnlinePartVerified ? o.effectivePickupOnlineAmount : 0.0);
        }
        verPick = verPick.clamp(0.0, o.pickupAmount);
        row.verifiedAdvance += verPick;
        row.pendingAdvance += (o.pickupAmount - verPick);
      }
      final adv = _effectiveAdvance(o, day: selectedDay);
      row.advanceCollected += adv;
      grandAdvance += adv;
    }

    final list = map.values.toList()
      ..sort((a, b) => advanceOnly
          ? b.advanceCollected.compareTo(a.advanceCollected)
          : b.totalAmount.compareTo(a.totalAmount));

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final item = list[idx];
        final share = advanceOnly
            ? (grandAdvance > 0 ? (item.advanceCollected / grandAdvance) : 0.0)
            : (grandTotal > 0 ? (item.totalAmount / grandTotal) : 0.0);
        final isEven = idx % 2 == 0;
        final unverifiedText = item.pendingAdvance > 0
            ? ' • Unverified: ${_formatMoney(item.pendingAdvance)}'
            : '';
        return _buildReportRowCard(
          rank: idx + 1,
          title: item.title,
          subtitle: advanceOnly
              ? '${item.bills} ${item.bills == 1 ? 'Bill' : 'Bills'} • Bal: ${_formatMoney(item.balanceAmount)}$unverifiedText'
              : '${item.bills} ${item.bills == 1 ? 'Bill' : 'Bills'} • Advance: ${_formatMoney(item.advanceCollected)}$unverifiedText',
          trailingTop: _formatMoney(
            advanceOnly ? item.advanceCollected : item.totalAmount,
          ),
          trailingBottom:
              '${(share * 100).toStringAsFixed(1)}% of ${advanceOnly ? 'advance' : 'total'}',
          progress: share,
          barColor: isEven ? primaryBlue : primaryGreen,
          isDark: isDark,
          onTap: advanceOnly
              ? () => _showBranchAdvancePaymentBreakdown(
                    context,
                    branchName: item.title,
                    orders: orders,
                    selectedDay: selectedDay,
                    isDark: isDark,
                  )
              : null,
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 2. PAYMENT MODE AMOUNTS REPORT (Cash vs Bank / UPI)
  // ---------------------------------------------------------------------------
  ({
    List<_AggRow> list,
    List<({int? billNumber, String shopName, double amount, bool verified})>
        cashBills,
    List<({int? billNumber, String shopName, double amount, bool verified})>
        onlineBills,
    double grandAdvance,
    double grandTotal,
  }) _computePaymentModeBreakdown(
    List<ExpoOrder> orders, {
    DateTime? selectedDay,
  }) {
    final cashRow = _AggRow(title: 'Cash');
    final onlineRow = _AggRow(title: 'Bank / UPI');
    final List<({int? billNumber, String shopName, double amount, bool verified})>
        cashBills = [];
    final List<({int? billNumber, String shopName, double amount, bool verified})>
        onlineBills = [];
    double grandAdvance = 0.0;
    double grandTotal = 0.0;

    for (final o in orders) {
      final isOrderOnDay =
          selectedDay == null || _isSameDay(o.orderDate, selectedDay);
      final isPickupOnDay = selectedDay == null ||
          (o.pickedUpAt != null && _isSameDay(o.pickedUpAt!, selectedDay));

      double orderCashAdded = 0.0;
      double orderOnlineAdded = 0.0;

      if (isOrderOnDay) {
        final val = _effectiveOrderValue(o);
        grandTotal += val;

        final double initCash = o.effectiveCashAmount;
        final double initOnline = o.effectiveOnlineAmount;

        if (initCash > 0) {
          orderCashAdded += initCash;
          cashRow.totalAmount += val;
          cashRow.advanceCollected += initCash;
          if (o.isCashPartVerified) {
            cashRow.verifiedAdvance += initCash;
          } else {
            cashRow.pendingAdvance += initCash;
          }
          grandAdvance += initCash;
        }

        if (initOnline > 0) {
          orderOnlineAdded += initOnline;
          onlineRow.totalAmount += val;
          onlineRow.advanceCollected += initOnline;
          if (o.isOnlinePartVerified) {
            onlineRow.verifiedAdvance += initOnline;
          } else {
            onlineRow.pendingAdvance += initOnline;
          }
          grandAdvance += initOnline;
        }
      }

      if (o.pickupAmount > 0 && isPickupOnDay) {
        final double pickCash = o.effectivePickupCashAmount;
        final double pickOnline = o.effectivePickupOnlineAmount;

        if (pickCash > 0) {
          orderCashAdded += pickCash;
          cashRow.advanceCollected += pickCash;
          if (o.isCashPartVerified) {
            cashRow.verifiedAdvance += pickCash;
          } else {
            cashRow.pendingAdvance += pickCash;
          }
          grandAdvance += pickCash;
        }

        if (pickOnline > 0) {
          orderOnlineAdded += pickOnline;
          onlineRow.advanceCollected += pickOnline;
          if (o.isOnlinePartVerified) {
            onlineRow.verifiedAdvance += pickOnline;
          } else {
            onlineRow.pendingAdvance += pickOnline;
          }
          grandAdvance += pickOnline;
        }
      }

      if (orderCashAdded > 0) {
        cashRow.bills++;
        cashBills.add((
          billNumber: o.billNumber,
          shopName: o.shopName,
          amount: orderCashAdded,
          verified: o.isCashPartVerified,
        ));
      }
      if (orderOnlineAdded > 0) {
        onlineRow.bills++;
        onlineBills.add((
          billNumber: o.billNumber,
          shopName: o.shopName,
          amount: orderOnlineAdded,
          verified: o.isOnlinePartVerified,
        ));
      }
    }

    cashBills.sort((a, b) => (b.billNumber ?? 0).compareTo(a.billNumber ?? 0));
    onlineBills
        .sort((a, b) => (b.billNumber ?? 0).compareTo(a.billNumber ?? 0));

    final list = [cashRow, onlineRow]
        .where((r) => r.bills > 0 || r.advanceCollected > 0)
        .toList()
      ..sort((a, b) => b.advanceCollected.compareTo(a.advanceCollected));

    return (
      list: list,
      cashBills: cashBills,
      onlineBills: onlineBills,
      grandAdvance: grandAdvance,
      grandTotal: grandTotal,
    );
  }

  void _showBranchAdvancePaymentBreakdown(
    BuildContext context, {
    required String branchName,
    required List<ExpoOrder> orders,
    required DateTime? selectedDay,
    required bool isDark,
  }) {
    final bool isSpotDeliveryRow = branchName == 'SPOT DELIVERY';
    final branchOrders = orders.where((o) {
      if (isSpotDeliveryRow) {
        return _isTreatedAsSpotDelivery(o);
      }
      if (_isTreatedAsSpotDelivery(o)) return false;
      final rawPref = o.preferredBranch.trim();
      final branch = (rawPref.isNotEmpty && rawPref.toUpperCase() != 'N/A')
          ? rawPref.toUpperCase()
          : (o.createdUserBranch.trim().isNotEmpty
              ? o.createdUserBranch.trim().toUpperCase()
              : 'UNASSIGNED');
      return branch == branchName;
    }).toList();

    final breakdown =
        _computePaymentModeBreakdown(branchOrders, selectedDay: selectedDay);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.78,
          ),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF132238) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              branchName,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0A1628),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isSpotDeliveryRow
                                  ? 'Spot & Picked-up Stall Payment Breakdown'
                                  : 'Advance Breakdown (Excl. Spot & Picked-up Stall)',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark
                                    ? Colors.white60
                                    : Colors.blueGrey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        _formatMoney(breakdown.grandAdvance),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: primaryGreen,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: breakdown.list.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(28),
                          child: Text(
                            'No advance payments for $branchName (excluding Spot Delivery and Picked-up Stall Delivery).',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.all(16),
                          itemCount: breakdown.list.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (_, idx) {
                            final item = breakdown.list[idx];
                            final share = breakdown.grandAdvance > 0
                                ? (item.advanceCollected /
                                    breakdown.grandAdvance)
                                : 0.0;
                            final isCash = item.title == 'Cash';
                            final modeColor =
                                isCash ? primaryGreen : primaryBlue;
                            final modeIcon = isCash
                                ? Icons.payments_rounded
                                : Icons.account_balance_rounded;
                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF0F243E)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: modeColor.withValues(alpha: 0.28),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: modeColor.withValues(
                                              alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Icon(modeIcon,
                                            color: modeColor, size: 18),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.title,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14,
                                                color: isDark
                                                    ? Colors.white
                                                    : const Color(0xFF0A1628),
                                              ),
                                            ),
                                            Text(
                                              '${item.bills} ${item.bills == 1 ? 'Bill' : 'Bills'} • ${(share * 100).toStringAsFixed(1)}% of branch advance',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: isDark
                                                    ? Colors.white60
                                                    : Colors.blueGrey.shade600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        _formatMoney(item.advanceCollected),
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                          color: modeColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: share.clamp(0.0, 1.0),
                                      minHeight: 6,
                                      backgroundColor:
                                          modeColor.withValues(alpha: 0.12),
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                          modeColor),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    children: [
                                      Text(
                                        'Verified: ${_formatMoney(item.verifiedAdvance)}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: primaryGreen,
                                        ),
                                      ),
                                      Text(
                                        'Pending: ${_formatMoney(item.pendingAdvance)}',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFFE65100),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPaymentModeReport(
    List<ExpoOrder> orders,
    bool isDark, {
    DateTime? selectedDay,
  }) {
    final breakdown =
        _computePaymentModeBreakdown(orders, selectedDay: selectedDay);
    final list = breakdown.list;
    final cashBills = breakdown.cashBills;
    final onlineBills = breakdown.onlineBills;
    final grandAdvance = breakdown.grandAdvance;
    final grandTotal = breakdown.grandTotal;

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final item = list[idx];
        final share = grandAdvance > 0
            ? (item.advanceCollected / grandAdvance)
            : (grandTotal > 0 ? item.totalAmount / grandTotal : 0.0);
        final bool isCash = item.title == 'Cash';
        final IconData modeIcon =
            isCash ? Icons.payments_rounded : Icons.account_balance_rounded;
        final Color modeColor = isCash ? primaryGreen : primaryBlue;
        final bool isExpanded = _expandedPaymentModes.contains(item.title);
        final billsForMode = isCash ? cashBills : onlineBills;

        return Material(
          color: isDark ? const Color(0xFF132238) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              setState(() {
                if (isExpanded) {
                  _expandedPaymentModes.remove(item.title);
                } else {
                  _expandedPaymentModes.add(item.title);
                }
              });
            },
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: modeColor.withValues(alpha: isDark ? 0.35 : 0.2),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: modeColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(modeIcon, color: modeColor, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0A1628),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${item.bills} ${item.bills == 1 ? 'Bill' : 'Bills'} • Order Value: ${_formatMoney(item.totalAmount)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark
                                    ? Colors.white60
                                    : Colors.blueGrey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            _formatMoney(item.advanceCollected),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: modeColor,
                            ),
                          ),
                          Text(
                            'Collected (${(share * 100).toStringAsFixed(1)}%)',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark
                                  ? Colors.white54
                                  : Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: isDark ? Colors.white60 : Colors.blueGrey,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: share.clamp(0.0, 1.0),
                      minHeight: 6,
                      backgroundColor: isDark
                          ? Colors.white10
                          : Colors.grey.shade200,
                      valueColor: AlwaysStoppedAnimation<Color>(modeColor),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Verified: ${_formatMoney(item.verifiedAdvance)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: primaryGreen,
                        ),
                      ),
                      Text(
                        'Pending Verification: ${_formatMoney(item.pendingAdvance)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.orange.shade700,
                        ),
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeInOut,
                    child: isExpanded && billsForMode.isNotEmpty
                        ? Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 10),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white10
                                    : Colors.black.withValues(alpha: 0.05),
                              ),
                            ),
                            child: Column(
                              children: billsForMode.map((b) {
                                final billLabel = b.billNumber != null
                                    ? '#${b.billNumber}'
                                    : '-';
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color:
                                              modeColor.withValues(alpha: 0.12),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          billLabel,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.bold,
                                            color: modeColor,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          b.shopName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: isDark
                                                ? Colors.white70
                                                : Colors.black87,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Icon(
                                        b.verified
                                            ? Icons.check_circle_rounded
                                            : Icons.hourglass_top_rounded,
                                        size: 13,
                                        color: b.verified
                                            ? primaryGreen
                                            : Colors.orange.shade700,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        '₹${b.amount.toStringAsFixed(2)}',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.bold,
                                          color: isDark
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
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 3. SALES REP PERFORMANCE (ORDER AMOUNT, BILLS, ADVANCE COLLECTED)
  // ---------------------------------------------------------------------------
  Widget _buildSalesRepReport(
    List<ExpoOrder> orders,
    bool isDark, {
    DateTime? selectedDay,
  }) {
    final Map<String, _AggRow> map = {};
    double grandTotal = 0.0;

    for (final o in orders) {
      final key = o.createdUserId.isNotEmpty
          ? o.createdUserId
          : o.createdUserName;
      final name = o.createdUserName.trim().isNotEmpty
          ? o.createdUserName.trim()
          : 'Sales Rep';
      final branch = o.createdUserBranch.trim().isNotEmpty
          ? o.createdUserBranch.trim().toUpperCase()
          : '';

      final row = map.putIfAbsent(
        key,
        () => _AggRow(title: name, tag: branch),
      );
      final isOrderOnDay =
          selectedDay == null || _isSameDay(o.orderDate, selectedDay);
      final adv = _effectiveAdvance(o, day: selectedDay);
      if (isOrderOnDay) {
        final val = _effectiveOrderValue(o);
        row.bills++;
        row.totalAmount += val;
        grandTotal += val;
      }
      row.advanceCollected += adv;
      if (o.hasUnverifiedCash) {
        row.pendingAdvance += o.pendingCashToCollect; // Unverified cash in hand with rep
      }
    }

    final list = map.values.toList()
      ..sort((a, b) => b.totalAmount.compareTo(a.totalAmount));

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final item = list[idx];
        final share = grandTotal > 0 ? (item.totalAmount / grandTotal) : 0.0;
        final isEven = idx % 2 == 0;
        final accent = isEven ? primaryBlue : primaryGreen;

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF132238) : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: accent.withValues(alpha: isDark ? 0.3 : 0.15),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '#${idx + 1}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14.5,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0A1628),
                                ),
                              ),
                            ),
                            if (item.tag.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: primaryBlue.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  item.tag,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: primaryBlue,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${item.bills} ${item.bills == 1 ? 'Bill' : 'Bills'} • Advance Collected: ${_formatMoney(item.advanceCollected)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? Colors.white60
                                : Colors.blueGrey.shade600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _formatMoney(item.totalAmount),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15.5,
                          color: isDark ? Colors.white : primaryBlue,
                        ),
                      ),
                      Text(
                        '${(share * 100).toStringAsFixed(1)}%',
                        style: TextStyle(
                          fontSize: 11,
                          color: isDark ? Colors.white54 : Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (item.pendingAdvance > 0) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.payments_outlined,
                        size: 14,
                        color: Colors.orange.shade800,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Unverified Cash to Collect: ${_formatMoney(item.pendingAdvance)}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange.shade800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 4. ORDER TYPE SUMMARY (SPOT vs STALL vs BOOKING)
  // ---------------------------------------------------------------------------
  Widget _buildOrderTypeReport(
    List<ExpoOrder> orders,
    bool isDark, {
    DateTime? selectedDay,
  }) {
    final Map<String, _AggRow> map = {
      'Spot Delivery': _AggRow(title: 'Spot Delivery'),
      'Stall Delivery': _AggRow(title: 'Stall Delivery'),
      'Booking': _AggRow(title: 'Booking'),
    };
    double grandTotal = 0.0;

    for (final o in orders) {
      final type = _isTreatedAsSpotDelivery(o)
          ? 'Spot Delivery'
          : (o.orderType.isNotEmpty ? o.orderType : 'Booking');
      final row = map.putIfAbsent(type, () => _AggRow(title: type));
      final isOrderOnDay =
          selectedDay == null || _isSameDay(o.orderDate, selectedDay);
      if (isOrderOnDay) {
        final val = _effectiveOrderValue(o);
        row.bills++;
        row.totalAmount += val;
        row.balanceAmount += o.balanceAmount;
        grandTotal += val;
      }
      row.advanceCollected += _effectiveAdvance(o, day: selectedDay);
    }

    final list = map.values.toList()
      ..sort((a, b) => b.totalAmount.compareTo(a.totalAmount));

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final item = list[idx];
        final share = grandTotal > 0 ? (item.totalAmount / grandTotal) : 0.0;
        final isEven = idx % 2 == 0;
        return _buildReportRowCard(
          rank: idx + 1,
          title: item.title,
          subtitle:
              '${item.bills} Bills • Collected: ${_formatMoney(item.advanceCollected)} • Bal: ${_formatMoney(item.balanceAmount)}',
          trailingTop: _formatMoney(item.totalAmount),
          trailingBottom: '${(share * 100).toStringAsFixed(1)}% of total',
          progress: share,
          barColor: isEven ? primaryBlue : primaryGreen,
          isDark: isDark,
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 6. DAILY TREND REPORT (DAY-BY-DAY EXPO BREAKDOWN)
  // ---------------------------------------------------------------------------
  Widget _buildDailyTrendReport(List<ExpoOrder> orders, bool isDark) {
    final Map<String, _AggRow> map = {};
    double grandTotal = 0.0;

    for (final o in orders) {
      final localDate = o.orderDate.toLocal();
      final dayKey = DateFormat('yyyy-MM-dd').format(localDate);
      final prettyDay = DateFormat('EEE, dd MMM yyyy').format(localDate);
      final row = map.putIfAbsent(
        dayKey,
        () => _AggRow(title: prettyDay, tag: dayKey),
      );
      final val = _effectiveOrderValue(o);
      row.bills++;
      row.totalAmount += val;
      row.advanceCollected += o.advanceAmount;
      grandTotal += val;

      if (o.pickupAmount > 0 && o.pickedUpAt != null) {
        final pDate = o.pickedUpAt!.toLocal();
        final pKey = DateFormat('yyyy-MM-dd').format(pDate);
        final pPretty = DateFormat('EEE, dd MMM yyyy').format(pDate);
        final pRow = map.putIfAbsent(
          pKey,
          () => _AggRow(title: pPretty, tag: pKey),
        );
        pRow.advanceCollected += o.pickupAmount;
      }
    }

    final list = map.values.toList()
      ..sort((a, b) => b.tag.compareTo(a.tag)); // newest date first

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final item = list[idx];
        final share = grandTotal > 0 ? (item.totalAmount / grandTotal) : 0.0;
        final isEven = idx % 2 == 0;
        return _buildReportRowCard(
          rank: idx + 1,
          title: item.title,
          subtitle:
              '${item.bills} ${item.bills == 1 ? 'Order' : 'Orders'} • Advance: ${_formatMoney(item.advanceCollected)}',
          trailingTop: _formatMoney(item.totalAmount),
          trailingBottom: '${(share * 100).toStringAsFixed(1)}% of expo',
          progress: share,
          barColor: isEven ? primaryBlue : primaryGreen,
          isDark: isDark,
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 7. DISTRICT & STATE REACH REPORT
  // ---------------------------------------------------------------------------
  Widget _buildDistrictStateReport(
    List<ExpoOrder> orders,
    bool isDark, {
    DateTime? selectedDay,
  }) {
    final Map<String, _AggRow> map = {};
    double grandTotal = 0.0;

    for (final o in orders) {
      final String label;
      if (_isTreatedAsSpotDelivery(o)) {
        label = 'SPOT DELIVERY';
      } else {
        final dist = o.district.trim().isNotEmpty
            ? o.district.trim().toUpperCase()
            : 'UNSPECIFIED';
        final st = o.state.trim().isNotEmpty ? o.state.trim().toUpperCase() : '';
        label = st.isNotEmpty ? '$dist, $st' : dist;
      }

      final row = map.putIfAbsent(label, () => _AggRow(title: label));
      final isOrderOnDay =
          selectedDay == null || _isSameDay(o.orderDate, selectedDay);
      if (isOrderOnDay) {
        final val = _effectiveOrderValue(o);
        row.bills++;
        row.totalAmount += val;
        grandTotal += val;
      }
      row.advanceCollected += _effectiveAdvance(o, day: selectedDay);
    }

    final list = map.values.toList()
      ..sort((a, b) => b.totalAmount.compareTo(a.totalAmount));

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        final item = list[idx];
        final share = grandTotal > 0 ? (item.totalAmount / grandTotal) : 0.0;
        final isEven = idx % 2 == 0;
        return _buildReportRowCard(
          rank: idx + 1,
          title: item.title,
          subtitle:
              '${item.bills} ${item.bills == 1 ? 'Order' : 'Orders'} • Advance: ${_formatMoney(item.advanceCollected)}',
          trailingTop: _formatMoney(item.totalAmount),
          trailingBottom: '${(share * 100).toStringAsFixed(1)}% share',
          progress: share,
          barColor: isEven ? primaryBlue : primaryGreen,
          isDark: isDark,
        );
      },
    );
  }

  /// Reusable sleek row card with rank badge, progress bar, and values
  Widget _buildReportRowCard({
    required int rank,
    required String title,
    required String subtitle,
    required String trailingTop,
    required String trailingBottom,
    required double progress,
    required Color barColor,
    required bool isDark,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132238) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: barColor.withValues(alpha: isDark ? 0.3 : 0.14),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: barColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  '$rank',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12.5,
                    color: barColor,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: isDark ? Colors.white : const Color(0xFF0A1628),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark
                            ? Colors.white60
                            : Colors.blueGrey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    trailingTop,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: isDark ? Colors.white : primaryBlue,
                    ),
                  ),
                  Text(
                    trailingBottom,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isDark ? Colors.white54 : Colors.grey.shade600,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress.clamp(0.0, 1.0),
              minHeight: 5,
              backgroundColor: isDark ? Colors.white10 : Colors.grey.shade200,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
        ],
      ),
      ),
    );
  }

  /// Sticky bottom bar with prominent button to select Report Types
  Widget _buildBottomReportSelectorBar(BuildContext context, bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF101E33) : Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 12,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ACTIVE REPORT VIEW',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: isDark ? Colors.white54 : Colors.blueGrey,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Icon(
                        _selectedReportType.icon,
                        size: 16,
                        color: primaryGreen,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          _selectedReportType.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0A1628),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryBlue,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () => _showReportTypeSelector(context, isDark),
              icon: const Icon(
                Icons.analytics_rounded,
                size: 18,
                color: primaryGreen,
              ),
              label: const Text(
                'Select Report',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lightweight KPI Metric Card widget (no BackdropFilter for smooth 60fps on budget phones)
class _KpiMetricCard extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final bool isDark;

  const _KpiMetricCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132238) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accentColor.withValues(alpha: isDark ? 0.35 : 0.2),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.blueGrey.shade700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 15, color: accentColor),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : const Color(0xFF0A1628),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: isDark ? Colors.white54 : Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Internal accumulator model for fast O(N) grouping
class _AggRow {
  final String title;
  final String tag;
  int bills = 0;
  double totalAmount = 0.0;
  double advanceCollected = 0.0;
  double balanceAmount = 0.0;
  double verifiedAdvance = 0.0;
  double pendingAdvance = 0.0;

  _AggRow({required this.title, this.tag = ''});
}
