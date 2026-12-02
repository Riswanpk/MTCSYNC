import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'expo_service.dart';
import 'expo_supabase_config.dart';

const Color _kPrimaryBlue = Color(0xFF005BAC);
const Color _kPrimaryGreen = Color(0xFF8CC63F);

/// Prompts for confirming a Stall Delivery pickup and collecting any remaining
/// balance using one of the 5 supported payment modes (plus split inputs and
/// receipt upload when applicable). Returns true if the pickup was saved.
Future<bool> showStallPickupPaymentDialog(
  BuildContext context, {
  required ExpoOrder order,
  required bool isAccountsUser,
}) async {
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (ctx) => _StallPickupPaymentDialog(
        order: order,
        isAccountsUser: isAccountsUser,
      ),
    ),
  );
  return result == true;
}

class _StallPickupPaymentDialog extends StatefulWidget {
  final ExpoOrder order;
  final bool isAccountsUser;

  const _StallPickupPaymentDialog({
    required this.order,
    required this.isAccountsUser,
  });

  @override
  State<_StallPickupPaymentDialog> createState() =>
      _StallPickupPaymentDialogState();
}

class _StallPickupPaymentDialogState extends State<_StallPickupPaymentDialog> {
  final ImagePicker _picker = ImagePicker();
  late final TextEditingController _totalAdvanceController;
  late final TextEditingController _cashController;
  late final TextEditingController _onlineController;
  late final TextEditingController _receivedController;

  String _selectedMode = 'Cash';
  final List<File> _receiptFiles = [];
  File? _deliveryPhotoFile;
  bool _isSaving = false;
  String? _errorText;

  double get _balanceDue => widget.order.balanceAmount > 0.01
      ? widget.order.balanceAmount
      : 0.0;

  double get _maxAllowedDiscount => _round2(
      (widget.order.totalExcludedGst - widget.order.discountAmount)
          .clamp(0.0, _balanceDue));

  @override
  void initState() {
    super.initState();
    _totalAdvanceController = TextEditingController();
    _cashController = TextEditingController();
    _onlineController = TextEditingController();
    _receivedController = TextEditingController();
  }

  @override
  void dispose() {
    _totalAdvanceController.dispose();
    _cashController.dispose();
    _onlineController.dispose();
    _receivedController.dispose();
    super.dispose();
  }

  double _round2(double v) => (v * 100).roundToDouble() / 100;

  String _fmtMoney(double v) {
    final r = _round2(v);
    if (r <= 0) return '';
    return (r - r.roundToDouble()).abs() < 0.005
        ? r.round().toString()
        : r.toStringAsFixed(2);
  }

  void _syncReadOnlySplitTotal() {
    final cash = double.tryParse(_cashController.text.trim()) ?? 0.0;
    final online = double.tryParse(_onlineController.text.trim()) ?? 0.0;
    _totalAdvanceController.text = _fmtMoney(cash + online);
  }

  void _selectMode(String mode) {
    setState(() {
      _selectedMode = mode;
      _errorText = null;
      if (!ExpoOrder.modeRequiresReceipt(mode)) {
        _receiptFiles.clear();
      }
      if (ExpoOrder.modeIsSplit(mode)) {
        _syncReadOnlySplitTotal();
      }
    });
  }

  void _onCashChanged(String raw) {
    setState(() {
      _errorText = null;
      _syncReadOnlySplitTotal();
    });
  }

  void _onOnlineChanged(String raw) {
    setState(() {
      _errorText = null;
      _syncReadOnlySplitTotal();
    });
  }

  Future<File> _compressImage(File file) async {
    try {
      final dir = await getTemporaryDirectory();
      final targetPath =
          '${dir.path}/pickup_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final compressed = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        targetPath,
        quality: 55,
        minWidth: 800,
        minHeight: 800,
        format: CompressFormat.jpeg,
      );
      if (compressed != null) {
        final f = File(compressed.path);
        if (f.existsSync()) return f;
      }
    } catch (e) {
      debugPrint('Error compressing pickup receipt: $e');
    }
    return file;
  }

  Future<void> _pickImage(
    ImageSource source, {
    required void Function(File file) onPicked,
  }) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 900,
        maxHeight: 900,
        imageQuality: 60,
      );
      if (picked != null && mounted) {
        final compressed = await _compressImage(File(picked.path));
        if (mounted) {
          setState(() => onPicked(compressed));
        }
      }
    } catch (e) {
      debugPrint('Error picking pickup image: $e');
    }
  }

  Future<void> _showImagePickerSheet({
    required String title,
    required void Function(File file) onPicked,
    bool allowMultiple = false,
  }) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      backgroundColor: isDark ? const Color(0xFF0F243E) : Colors.white,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded,
                    color: _kPrimaryBlue),
                title: const Text('Take Photo Now'),
                onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_rounded,
                    color: _kPrimaryGreen),
                title: const Text('Choose from Gallery'),
                onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
              ),
            ],
          ),
        ),
      ),
    );
    if (source != null) {
      await _handlePickedSource(source,
          onPicked: onPicked, allowMultiple: allowMultiple);
    }
  }

  Future<void> _handlePickedSource(
    ImageSource source, {
    required void Function(File file) onPicked,
    required bool allowMultiple,
  }) async {
    if (source == ImageSource.gallery && allowMultiple) {
      try {
        final pickedList = await _picker.pickMultiImage(
          maxWidth: 900,
          maxHeight: 900,
          imageQuality: 60,
        );
        if (pickedList.isNotEmpty && mounted) {
          final compressed = await Future.wait(
            pickedList.map((xf) => _compressImage(File(xf.path))),
          );
          if (mounted) {
            setState(() {
              for (final f in compressed) {
                onPicked(f);
              }
            });
          }
        }
      } catch (e) {
        debugPrint('Error picking pickup images: $e');
      }
      return;
    }
    await _pickImage(source, onPicked: onPicked);
  }

  Future<void> _showReceiptPickerSheet() => _showImagePickerSheet(
        title: 'Pickup Payment Receipt',
        allowMultiple: true,
        onPicked: (file) => _receiptFiles.add(file),
      );

  Future<void> _showDeliveryPhotoPickerSheet() => _showImagePickerSheet(
        title: 'Stall Delivery Photo',
        onPicked: (file) => _deliveryPhotoFile = file,
      );

  double get _pickupDiscount {
    final bal = _balanceDue;
    if (bal <= 0) return 0.0;
    if (ExpoOrder.modeIsSplit(_selectedMode)) {
      final splitText = _totalAdvanceController.text.trim();
      if (splitText.isEmpty) return 0.0;
      final splitVal = double.tryParse(splitText) ?? bal;
      return (bal - splitVal).clamp(0.0, bal);
    }
    final recText = _receivedController.text.trim();
    if (recText.isEmpty) return 0.0;
    final recVal = double.tryParse(recText) ?? bal;
    return (bal - recVal).clamp(0.0, bal);
  }

  Future<void> _submit() async {
    final double balance = _balanceDue;
    double pickupCash = 0.0;
    double pickupOnline = 0.0;
    double payable = balance;

    if (balance > 0) {
      if (ExpoOrder.modeIsSplit(_selectedMode)) {
        final cashText = _cashController.text.trim();
        final onlineText = _onlineController.text.trim();
        pickupCash = _round2(double.tryParse(cashText) ?? 0.0);
        pickupOnline = _round2(double.tryParse(onlineText) ?? 0.0);
        final label = ExpoOrder.onlineLabelForMode(_selectedMode);
        if (cashText.isEmpty ||
            onlineText.isEmpty ||
            pickupCash <= 0 ||
            pickupOnline <= 0) {
          setState(() {
            _errorText =
                'Please enter both Cash and $label amounts (greater than ₹0)';
          });
          return;
        }
        payable = _round2(pickupCash + pickupOnline);
        if (payable <= 0 || payable > balance + 0.05) {
          setState(() {
            _errorText =
                'Cash + $label must be between ₹0.01 and ₹${balance.toStringAsFixed(2)}';
          });
          return;
        }
      } else {
        final recText = _receivedController.text.trim();
        if (_selectedMode != 'Cash' && recText.isEmpty) {
          setState(() {
            _errorText = 'Please enter the $_selectedMode received amount';
          });
          return;
        }
        final recVal = recText.isEmpty
            ? balance
            : _round2(double.tryParse(recText) ?? 0.0);
        if (recVal <= 0 || recVal > balance + 0.01) {
          setState(() {
            _errorText =
                'Received amount must be between ₹0.01 and ₹${balance.toStringAsFixed(2)}';
          });
          return;
        }
        payable = recVal;
        if (_selectedMode == 'Cash') {
          pickupCash = payable;
        } else {
          pickupOnline = payable;
        }
      }

      if (_pickupDiscount > 0.01) {
        if (_maxAllowedDiscount <= 0) {
          setState(() {
            _errorText =
                'Discount is not allowed when bill has only GST Included items.';
          });
          return;
        }
        if (_pickupDiscount > _maxAllowedDiscount + 0.01) {
          setState(() {
            _errorText =
                'Discount cannot exceed total Excluded GST (₹${_maxAllowedDiscount.toStringAsFixed(2)}).';
          });
          return;
        }
      }
    }

    if (_deliveryPhotoFile == null) {
      setState(() {
        _errorText = 'Delivery photo is mandatory for stall pickup.';
      });
      return;
    }

    if (balance > 0 &&
        ExpoOrder.modeRequiresReceipt(_selectedMode) &&
        _receiptFiles.isEmpty) {
      setState(() {
        _errorText = 'Payment receipt is mandatory for $_selectedMode.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorText = null;
    });

    try {
      List<String> proofUrls = [];
      if (_receiptFiles.isNotEmpty &&
          ExpoOrder.modeRequiresReceipt(_selectedMode)) {
        final bucket = ExpoOrder.modeUsesUpiBucket(_selectedMode)
            ? ExpoSupabaseConfig.bucketUpiProofs
            : ExpoSupabaseConfig.bucketBankProofs;
        proofUrls = await Future.wait(
          _receiptFiles.map(
            (f) => ExpoService.instance.uploadFile(f, bucketName: bucket),
          ),
        );
      }
      final String? proofUrl = proofUrls.isNotEmpty ? proofUrls.first : null;

      String? deliveryPhotoUrl;
      if (_deliveryPhotoFile != null) {
        deliveryPhotoUrl = await ExpoService.instance.uploadFile(
          _deliveryPhotoFile!,
          bucketName: ExpoSupabaseConfig.bucketItemPhotos,
        );
      }

      final bool completeImmediately = balance <= 0
          ? (widget.isAccountsUser || widget.order.status == 'Completed')
          : widget.isAccountsUser;

      await ExpoService.instance.markStallDeliveryPickedUp(
        widget.order.id,
        currentBalance: widget.order.balanceAmount,
        pickupPaymentMode: balance > 0 ? _selectedMode : null,
        pickupAmount: payable,
        pickupDiscount: _pickupDiscount,
        pickupCashAmount: pickupCash,
        pickupOnlineAmount: pickupOnline,
        pickupPaymentProofUrl: proofUrl,
        pickupPaymentProofUrls: proofUrls,
        deliveryPhotoUrl: deliveryPhotoUrl,
        completeImmediately: completeImmediately,
      );

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorText = 'Failed to save pickup: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool hasBalance = _balanceDue > 0;
    final bool isSplit = ExpoOrder.modeIsSplit(_selectedMode);
    final bool requiresReceipt = ExpoOrder.modeRequiresReceipt(_selectedMode);
    final String onlineLabel = ExpoOrder.onlineLabelForMode(_selectedMode);
    final numFormatters = [
      FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
      _MaxAmountFormatter(_balanceDue),
    ];

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF0A192F) : const Color(0xFFF4F7FA),
      appBar: AppBar(
        title: const Text(
          'Stall Delivery Pickup',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [_kPrimaryBlue, Color(0xFF0077CC)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.order.shopName.isNotEmpty
                    ? widget.order.shopName
                    : widget.order.customerName,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  children: [
                    _infoLine(
                      'Net Total',
                      '₹${widget.order.totalAmount.toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: 4),
                    _infoLine(
                      'Total Excluded GST',
                      '₹${widget.order.totalExcludedGst.toStringAsFixed(2)}',
                    ),
                    const SizedBox(height: 4),
                    _infoLine(
                      'Advance Paid (${widget.order.paymentMode})',
                      '₹${widget.order.advanceAmount.toStringAsFixed(2)}',
                    ),
                    const Divider(height: 14),
                    _infoLine(
                      'Balance Due at Pickup',
                      '₹${_balanceDue.toStringAsFixed(2)}',
                      valueColor:
                          hasBalance ? const Color(0xFFE65100) : _kPrimaryGreen,
                      bold: true,
                    ),
                  ],
                ),
              ),
              if (!hasBalance) ...[
                const SizedBox(height: 12),
                Text(
                  'No balance remaining. Confirm that the customer has picked up the items at the stall.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
              ] else ...[
                const SizedBox(height: 14),
                const Text(
                  'Balance Payment Mode',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _modeChip('Cash', '1. Cash', Icons.money_rounded, isDark),
                    _modeChip('UPI', '2. UPI', Icons.qr_code_2_rounded, isDark),
                    _modeChip('UPI + Cash', '3. UPI + Cash',
                        Icons.qr_code_scanner_rounded, isDark),
                    _modeChip('Bank', '4. Bank', Icons.account_balance_rounded,
                        isDark),
                    _modeChip('Bank + Cash', '5. Bank + Cash',
                        Icons.account_balance_wallet_rounded, isDark),
                  ],
                ),
                if (isSplit) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _totalAdvanceController,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'Total Advance (₹)',
                      isDense: true,
                      filled: true,
                      fillColor: isDark
                          ? Colors.white.withValues(alpha: 0.05)
                          : const Color(0xFFF1F5F9),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _cashController,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          inputFormatters: numFormatters,
                          onChanged: _onCashChanged,
                          decoration: const InputDecoration(
                            labelText: 'Cash (₹)',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _onlineController,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          inputFormatters: numFormatters,
                          onChanged: _onOnlineChanged,
                          decoration: InputDecoration(
                            labelText: '$onlineLabel (₹)',
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (!isSplit) ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _receivedController,
                    readOnly: _maxAllowedDiscount <= 0,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: numFormatters,
                    onChanged: (_) => setState(() => _errorText = null),
                    decoration: InputDecoration(
                      labelText: 'Received Amount (₹)',
                      hintText: _balanceDue.toStringAsFixed(2),
                      helperText: _maxAllowedDiscount <= 0
                          ? 'Fixed to Balance Due (no discount for GST Included items)'
                          : 'Min payable: ₹${(_balanceDue - _maxAllowedDiscount).clamp(0.0, _balanceDue).toStringAsFixed(2)}',
                      prefixIcon: const Icon(Icons.payments_rounded,
                          color: _kPrimaryGreen),
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF0F243E)
                          : Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  _maxAllowedDiscount <= 0
                      ? 'Discount (₹) — Not allowed (GST Included)'
                      : 'Discount (₹) — Max: ₹${_maxAllowedDiscount.toStringAsFixed(2)}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0F243E) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.discount_rounded,
                        color: _kPrimaryBlue,
                        size: 20,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        _pickupDiscount.toStringAsFixed(2),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                if (requiresReceipt) ...[
                  const SizedBox(height: 12),
                  if (_receiptFiles.isNotEmpty) ...[
                    SizedBox(
                      height: 105,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: _receiptFiles.length,
                        itemBuilder: (_, idx) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  _receiptFiles[idx],
                                  width: 96,
                                  height: 105,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                top: 4,
                                right: 4,
                                child: InkWell(
                                  onTap: _isSaving
                                      ? null
                                      : () => setState(
                                          () => _receiptFiles.removeAt(idx)),
                                  child: Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: const BoxDecoration(
                                      color: Colors.black54,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.close_rounded,
                                        color: Colors.white, size: 14),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton.icon(
                          onPressed: _isSaving ? null : _showReceiptPickerSheet,
                          icon: const Icon(Icons.add_a_photo_rounded, size: 16),
                          label: const Text('Add More'),
                        ),
                        TextButton.icon(
                          onPressed: _isSaving
                              ? null
                              : () => setState(() => _receiptFiles.clear()),
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: Colors.redAccent, size: 16),
                          label: const Text('Clear All',
                              style: TextStyle(color: Colors.redAccent)),
                        ),
                      ],
                    ),
                  ] else
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _isSaving ? null : _showReceiptPickerSheet,
                        icon: const Icon(Icons.add_a_photo_rounded,
                            color: _kPrimaryBlue),
                        label: Text(
                          'Upload $_selectedMode Receipt',
                          style: const TextStyle(color: _kPrimaryBlue),
                        ),
                      ),
                    ),
                ],
              ],
              const SizedBox(height: 14),
              const Text(
                'Delivery Photo',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 8),
              if (_deliveryPhotoFile != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    _deliveryPhotoFile!,
                    height: 110,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed:
                          _isSaving ? null : _showDeliveryPhotoPickerSheet,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Change'),
                    ),
                    TextButton.icon(
                      onPressed: _isSaving
                          ? null
                          : () => setState(() => _deliveryPhotoFile = null),
                      icon: const Icon(Icons.delete_outline_rounded,
                          color: Colors.redAccent, size: 16),
                      label: const Text('Remove',
                          style: TextStyle(color: Colors.redAccent)),
                    ),
                  ],
                ),
              ] else
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _isSaving ? null : _showDeliveryPhotoPickerSheet,
                    icon: const Icon(Icons.add_a_photo_rounded,
                        color: _kPrimaryBlue),
                    label: const Text(
                      'Add Delivery Photo',
                      style: TextStyle(color: _kPrimaryBlue),
                    ),
                  ),
                ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _isSaving ? null : _submit,
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.check_circle_rounded, size: 18),
                  label: Text(_isSaving
                      ? 'Saving...'
                      : (hasBalance
                          ? 'Confirm Pickup & Payment'
                          : 'Confirm Pickup')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kPrimaryGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
      ),
    );
  }

  Widget _modeChip(String mode, String label, IconData icon, bool isDark) {
    final selected = _selectedMode == mode;
    return ChoiceChip(
      selected: selected,
      onSelected: _isSaving ? null : (_) => _selectMode(mode),
      avatar: Icon(
        icon,
        size: 16,
        color: selected ? Colors.white : _kPrimaryBlue,
      ),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
          color: selected
              ? Colors.white
              : (isDark ? Colors.white70 : Colors.black87),
        ),
      ),
      selectedColor: _kPrimaryBlue,
      backgroundColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : const Color(0xFFF1F5F9),
    );
  }

  Widget _infoLine(
    String label,
    String value, {
    Color? valueColor,
    bool bold = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.bold : FontWeight.w500,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 14 : 12.5,
            fontWeight: FontWeight.bold,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _MaxAmountFormatter extends TextInputFormatter {
  final double maxAmount;
  const _MaxAmountFormatter(this.maxAmount);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text.trim();
    if (text.isEmpty || text == '.') return newValue;
    final val = double.tryParse(text);
    if (val == null || val > maxAmount + 0.001) {
      return oldValue;
    }
    return newValue;
  }
}
