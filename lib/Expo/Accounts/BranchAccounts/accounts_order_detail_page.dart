import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../expo_service.dart';

class AccountsOrderDetailPage extends StatefulWidget {
  final ExpoOrder order;
  final ValueChanged<ExpoOrder>? onEntryDoneChanged;

  const AccountsOrderDetailPage({
    super.key,
    required this.order,
    this.onEntryDoneChanged,
  });

  @override
  State<AccountsOrderDetailPage> createState() =>
      _AccountsOrderDetailPageState();
}

class _AccountsOrderDetailPageState extends State<AccountsOrderDetailPage> {
  final ExpoService _expoService = ExpoService.instance;
  late ExpoOrder _order;
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _order = widget.order;
  }

  Future<void> _toggleEntryDone() async {
    if (_isUpdating) return;

    final targetValue = !_order.entryDone;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        const primaryBlue = Color(0xFF005BAC);
        const primaryGreen = Color(0xFF8CC63F);
        final accent = targetValue ? primaryGreen : Colors.orange;
        final shopOrCustomer =
            _order.shopName.isNotEmpty ? _order.shopName : _order.customerName;

        return Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          backgroundColor: isDark ? const Color(0xFF132238) : Colors.white,
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontFamily: 'Calibri'),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      targetValue
                          ? Icons.check_circle_outline_rounded
                          : Icons.undo_rounded,
                      color: accent,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    targetValue ? 'Confirm Entry' : 'Undo Entry Done?',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    targetValue
                        ? 'Mark "$shopOrCustomer" as Entry Done?'
                        : 'Move "$shopOrCustomer" back to pending entry?',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          style: OutlinedButton.styleFrom(
                            foregroundColor:
                                isDark ? Colors.white70 : primaryBlue,
                            side: BorderSide(
                              color: isDark
                                  ? Colors.white24
                                  : primaryBlue.withValues(alpha: 0.35),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: accent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Text(
                            targetValue ? 'Confirm' : 'Yes, Undo',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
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
    if (confirm != true) return;

    setState(() => _isUpdating = true);
    try {
      await _expoService.updateOrderEntryDone(_order.id, targetValue);
      if (!mounted) return;
      setState(() {
        _order = _order.copyWith(entryDone: targetValue);
        _isUpdating = false;
      });
      widget.onEntryDoneChanged?.call(_order);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targetValue
                ? 'Order marked as Entry Done'
                : 'Order marked as Pending Entry',
          ),
          backgroundColor: targetValue ? Colors.green : Colors.orange,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isUpdating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to update: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _openPhotoViewer(String url, String title) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) => const Center(
                    child: Text(
                      'Failed to load image',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 16,
              right: 48,
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    return DateFormat('dd MMM yyyy, hh:mm a').format(dt.toLocal());
  }

  String _formatDateOnly(DateTime? dt) {
    if (dt == null) return '-';
    return DateFormat('dd MMM yyyy').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    const primaryBlue = Color(0xFF005BAC);
    const primaryGreen = Color(0xFF8CC63F);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseTheme = Theme.of(context);
    final detailTheme = baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(fontFamily: 'Calibri'),
    );
    final billLabel = _order.billNumber != null
        ? 'Bill #${_order.billNumber}'
        : 'Order ${_order.id.substring(0, _order.id.length > 8 ? 8 : _order.id.length)}';

    return Theme(
      data: detailTheme,
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontFamily: 'Calibri'),
        child: Scaffold(
          backgroundColor:
              isDark ? const Color(0xFF0A192F) : const Color(0xFFF0F4F8),
          appBar: AppBar(
            backgroundColor: primaryBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            title: Text(
              billLabel,
              style: const TextStyle(
                fontFamily: 'Calibri',
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 100),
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
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            billLabel,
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
                            color: _order.entryDone
                                ? primaryGreen
                                : const Color(0xFFE65100),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _order.entryDone ? 'Entry Done' : 'Entry Pending',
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
                      _order.shopName.isNotEmpty
                          ? _order.shopName
                          : _order.customerName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (_order.customerName.isNotEmpty &&
                        _order.shopName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        _order.customerName,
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
                        _heroPill(Icons.event_available_rounded,
                            _order.exhibitionName),
                        _heroPill(Icons.local_offer_rounded, _order.orderType),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _buildSectionCard(
                isDark: isDark,
                title: 'Order Overview',
                children: [
                  _buildRow('Exhibition', _order.exhibitionName),
                  _buildRow('Order Type', _order.orderType),
                  _buildRow('Order Date', _formatDate(_order.orderDate)),
                  if (_order.stallPickupStatus != null &&
                      _order.stallPickupStatus!.isNotEmpty)
                    _buildRow('Stall Pickup Status', _order.stallPickupStatus!),
                  _buildRow('Branch Delivery', _order.branchDeliveryStatus),
                  if (_order.deliveryDate != null)
                    _buildRow(
                        'Delivery Date', _formatDateOnly(_order.deliveryDate)),
                  if (_order.stallPickupDate != null)
                    _buildRow('Stall Pickup Date',
                        _formatDateOnly(_order.stallPickupDate)),
                ],
              ),
              const SizedBox(height: 12),
              _buildSectionCard(
                isDark: isDark,
                title: 'Customer & Branch Details',
                children: [
                  _buildRow('Shop Name', _order.shopName),
                  _buildRow('Customer Name', _order.customerName),
                  _buildRow('Phone', _order.phone),
                  _buildRow('Place', _order.place),
                  _buildRow('District', _order.district),
                  _buildRow('State', _order.state),
                  _buildRow('Preferred Branch', _order.preferredBranch),
                  _buildRow('Preferred Salesman', _order.preferredSalesman),
                  _buildRow('Created By',
                      '${_order.createdUserName} (${_order.createdUserBranch})'),
                ],
              ),
              const SizedBox(height: 12),
              _buildSectionCard(
                isDark: isDark,
                title: 'Items (${_order.items.length})',
                children: [
                  if (_order.items.isEmpty)
                    const Text('No items listed')
                  else
                    for (int idx = 0; idx < _order.items.length; idx++)
                      Builder(builder: (_) {
                        final item = _order.items[idx];
                        return Container(
                          margin: EdgeInsets.only(
                              bottom: idx == _order.items.length - 1 ? 0 : 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.04)
                                : const Color(0xFFF6F9FC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white12
                                  : primaryBlue.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.itemName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '₹${item.total.toStringAsFixed(2)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: primaryGreen,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Qty: ${item.qty} × ₹${item.rate.toStringAsFixed(2)} (GST ${item.gst.toStringAsFixed(0)}%)',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark
                                      ? Colors.grey[400]
                                      : Colors.grey[700],
                                ),
                              ),
                              if (item.photoUrl != null &&
                                  item.photoUrl!.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  onPressed: () => _openPhotoViewer(
                                    item.photoUrl!,
                                    item.itemName,
                                  ),
                                  icon: const Icon(Icons.photo_camera_rounded,
                                      size: 15),
                                  label: const Text('View Item Photo'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: primaryBlue,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 6),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    side: BorderSide(
                                      color: primaryBlue.withValues(alpha: 0.4),
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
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
              const SizedBox(height: 12),
              _buildSectionCard(
                isDark: isDark,
                title: 'Payment Summary',
                children: [
                  _buildRow('Total Qty', '${_order.totalQty}'),
                  _buildRow(
                      'Subtotal', '₹${_order.subtotal.toStringAsFixed(2)}'),
                  _buildRow(
                      'Total GST', '₹${_order.totalGst.toStringAsFixed(2)}'),
                  if (_order.roundOff != 0)
                    _buildRow(
                        'Round Off', '₹${_order.roundOff.toStringAsFixed(2)}'),
                  _buildRow(
                    'Total Amount',
                    '₹${_order.totalAmount.toStringAsFixed(2)}',
                    isBold: true,
                  ),
                  _buildRow('Advance Paid',
                      '₹${_order.advanceAmount.toStringAsFixed(2)}'),
                  _buildRow('Balance Due',
                      '₹${_order.balanceAmount.toStringAsFixed(2)}'),
                  const Divider(height: 16),
                  _buildRow('Payment Mode', _order.paymentMode),
                  if (_order.cashAmount > 0)
                    _buildRow('Cash Amount',
                        '₹${_order.cashAmount.toStringAsFixed(2)}'),
                  if (_order.onlineAmount > 0)
                    _buildRow('Online Amount',
                        '₹${_order.onlineAmount.toStringAsFixed(2)}'),
                  if (_order.pickupAmount > 0) ...[
                    const Divider(height: 16),
                    _buildRow(
                        'Pickup Payment Mode', _order.pickupPaymentMode ?? '-'),
                    _buildRow('Pickup Amount',
                        '₹${_order.pickupAmount.toStringAsFixed(2)}'),
                    if (_order.pickupCashAmount > 0)
                      _buildRow('Pickup Cash',
                          '₹${_order.pickupCashAmount.toStringAsFixed(2)}'),
                    if (_order.pickupOnlineAmount > 0)
                      _buildRow('Pickup Online',
                          '₹${_order.pickupOnlineAmount.toStringAsFixed(2)}'),
                    if (_order.pickedUpAt != null)
                      _buildRow('Picked Up At', _formatDate(_order.pickedUpAt)),
                  ],
                ],
              ),
              if (_order.effectivePaymentProofUrls.isNotEmpty ||
                  _order.effectivePickupPaymentProofUrls.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildSectionCard(
                  isDark: isDark,
                  title: 'Receipts (Tap to View)',
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (int i = 0;
                            i < _order.effectivePaymentProofUrls.length;
                            i++)
                          OutlinedButton.icon(
                            onPressed: () => _openPhotoViewer(
                              _order.effectivePaymentProofUrls[i],
                              'Payment Receipt ${i + 1}',
                            ),
                            icon: const Icon(Icons.receipt_long_rounded,
                                size: 17),
                            label: Text(
                              _order.effectivePaymentProofUrls.length > 1
                                  ? 'Payment Receipt ${i + 1}'
                                  : 'View Payment Receipt',
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: primaryBlue,
                              side: BorderSide(
                                color: primaryBlue.withValues(alpha: 0.45),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        for (int i = 0;
                            i < _order.effectivePickupPaymentProofUrls.length;
                            i++)
                          OutlinedButton.icon(
                            onPressed: () => _openPhotoViewer(
                              _order.effectivePickupPaymentProofUrls[i],
                              'Pickup Receipt ${i + 1}',
                            ),
                            icon: const Icon(Icons.receipt_long_rounded,
                                size: 17),
                            label: Text(
                              _order.effectivePickupPaymentProofUrls.length > 1
                                  ? 'Pickup Receipt ${i + 1}'
                                  : 'View Pickup Receipt',
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: primaryGreen,
                              side: BorderSide(
                                color: primaryGreen.withValues(alpha: 0.45),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
              if (_order.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildSectionCard(
                  isDark: isDark,
                  title: 'Notes',
                  children: [
                    Text(_order.notes),
                  ],
                ),
              ],
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _order.entryDone
                  ? Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: SizedBox(
                            height: 50,
                            child: ElevatedButton.icon(
                              onPressed: null,
                              style: ElevatedButton.styleFrom(
                                disabledBackgroundColor: primaryGreen,
                                disabledForegroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: const Icon(Icons.check_circle),
                              label: const Text(
                                'Entry Done ✓',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 50,
                          child: OutlinedButton.icon(
                            onPressed: _isUpdating ? null : _toggleEntryDone,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.orange,
                              side: const BorderSide(color: Colors.orange),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: _isUpdating
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.orange,
                                    ),
                                  )
                                : const Icon(Icons.undo_rounded, size: 19),
                            label: const Text(
                              'Undo',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : SizedBox(
                      height: 50,
                      child: ElevatedButton.icon(
                        onPressed: _isUpdating ? null : _toggleEntryDone,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryBlue,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: _isUpdating
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.done_all_rounded),
                        label: const Text(
                          'Enter',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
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

  Widget _buildPhotoTile({required String title, required String url}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const SizedBox(height: 6),
        GestureDetector(
          onTap: () => _openPhotoViewer(url, title),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              alignment: Alignment.bottomRight,
              children: [
                Image.network(
                  url,
                  height: 200,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return Container(
                      height: 200,
                      color: Colors.black12,
                      child: const Center(child: CircularProgressIndicator()),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) => Container(
                    height: 120,
                    color: Colors.black12,
                    child: const Center(child: Text('Could not load image')),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.all(8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.zoom_in, color: Colors.white, size: 16),
                      SizedBox(width: 4),
                      Text(
                        'Tap to zoom',
                        style: TextStyle(color: Colors.white, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionCard({
    required bool isDark,
    required String title,
    required List<Widget> children,
  }) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildRow(String label, String value, {bool isBold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 135,
            child: Text(
              label,
              style: TextStyle(
                color: Colors.grey[600],
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '-' : value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
