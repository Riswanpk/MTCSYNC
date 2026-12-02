import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../Navigation/user_cache_service.dart';
import '../expo_service.dart';

enum CouponManageMode { issue, remove, edit }

class ExpoCouponManagePage extends StatefulWidget {
  final String exhibitionId;
  final String customerKey;
  final String customerName;
  final String shopName;
  final int couponsTaken;
  final int totalEligibleCoupons;
  final int remainingCoupons;
  final List<Map<String, dynamic>> existingSerials;
  final Map<String, List<Map<String, dynamic>>> allExhibitionSerials;
  final CouponManageMode mode;
  final int serialMin;
  final int serialMax;
  final int serialDigits;

  const ExpoCouponManagePage({
    super.key,
    required this.exhibitionId,
    required this.customerKey,
    required this.customerName,
    required this.shopName,
    required this.couponsTaken,
    required this.totalEligibleCoupons,
    required this.remainingCoupons,
    required this.existingSerials,
    required this.allExhibitionSerials,
    required this.mode,
    this.serialMin = 1,
    this.serialMax = 4000,
    this.serialDigits = 4,
  });

  @override
  State<ExpoCouponManagePage> createState() => _ExpoCouponManagePageState();
}

class _ExpoCouponManagePageState extends State<ExpoCouponManagePage> {
  static const Color _primaryBlue = Color(0xFF005BAC);
  static const Color _primaryGreen = Color(0xFF00897B);

  final _formKey = GlobalKey<FormState>();
  final List<TextEditingController> _controllers = [];
  final List<FocusNode> _focusNodes = [];
  final List<int> _editIndices = [];
  final Set<int> _selectedRemoveIndices = {};
  bool _isSaving = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    if (widget.mode == CouponManageMode.issue) {
      for (int i = 0; i < widget.remainingCoupons; i++) {
        _controllers.add(TextEditingController());
        _focusNodes.add(FocusNode());
      }
    } else if (widget.mode == CouponManageMode.edit) {
      for (int i = 0; i < widget.existingSerials.length; i++) {
        if (_isIssuedToday(widget.existingSerials[i])) {
          _editIndices.add(i);
          _controllers.add(TextEditingController(
              text: (widget.existingSerials[i]['serial'] ?? '').toString()));
          _focusNodes.add(FocusNode());
        }
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  bool _isIssuedToday(Map<String, dynamic> entry) {
    final raw = (entry['issued_at'] ?? '').toString();
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return false;
    final now = DateTime.now();
    return dt.year == now.year && dt.month == now.month && dt.day == now.day;
  }

  String? _validateSerial(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Required';
    final numVal = int.tryParse(trimmed);
    if (numVal == null || numVal < widget.serialMin || numVal > widget.serialMax) {
      final minStr = widget.serialMin.toString().padLeft(widget.serialDigits, '0');
      final maxStr = widget.serialMax.toString().padLeft(widget.serialDigits, '0');
      return 'Enter $minStr - $maxStr';
    }
    return null;
  }

  bool _isSerialUsedElsewhere(
    String paddedSerial, {
    Set<int>? excludeOwnIndices,
  }) {
    final targetNum = int.tryParse(paddedSerial);
    for (final entry in widget.allExhibitionSerials.entries) {
      for (int i = 0; i < entry.value.length; i++) {
        if (entry.key == widget.customerKey &&
            excludeOwnIndices != null &&
            excludeOwnIndices.contains(i)) {
          continue;
        }
        final s = (entry.value[i]['serial'] ?? '').toString().trim();
        final sNum = int.tryParse(s);
        if (targetNum != null && sNum != null) {
          if (sNum == targetNum) return true;
        } else if (s == paddedSerial) {
          return true;
        }
      }
    }
    return false;
  }

  Future<void> _submit() async {
    setState(() => _errorMsg = null);

    if (widget.mode == CouponManageMode.remove) {
      if (_selectedRemoveIndices.isEmpty) {
        setState(() => _errorMsg = 'Select at least one coupon to remove.');
        return;
      }
      setState(() => _isSaving = true);
      try {
        final updated = <Map<String, dynamic>>[];
        final removedSerials = <String>{};
        for (int i = 0; i < widget.existingSerials.length; i++) {
          if (!_selectedRemoveIndices.contains(i)) {
            updated.add(widget.existingSerials[i]);
          } else {
            final s = (widget.existingSerials[i]['serial'] ?? '')
                .toString()
                .trim();
            if (s.isNotEmpty) removedSerials.add(s);
          }
        }
        final newTaken =
            (widget.couponsTaken - _selectedRemoveIndices.length)
                .clamp(0, widget.totalEligibleCoupons);
        final reconciled = await ExpoService.instance
            .reconcileExhibitionCoupons(widget.exhibitionId);
        final existingAddedBy = reconciled.addedBy[widget.customerKey] ?? [];
        List<Map<String, dynamic>>? updatedAddedBy;
        if (existingAddedBy.isNotEmpty) {
          updatedAddedBy = newTaken == 0
              ? <Map<String, dynamic>>[]
              : existingAddedBy
                  .where((e) => !removedSerials
                      .contains((e['serial'] ?? '').toString().trim()))
                  .toList();
        }
        await ExpoService.instance.upsertCustomerCouponsTaken(
          exhibitionId: widget.exhibitionId,
          customerPhone: widget.customerKey,
          couponsTaken: newTaken,
          couponSerials: updated,
          addedBy: updatedAddedBy,
        );
        if (!mounted) return;
        Navigator.of(context).pop({
          'couponsTaken': newTaken,
          'couponSerials': updated,
          if (updatedAddedBy != null) 'addedBy': updatedAddedBy,
        });
      } catch (e) {
        if (mounted) {
          setState(() {
            _isSaving = false;
            _errorMsg = 'Failed to remove coupons: $e';
          });
        }
      }
      return;
    }

    if (!_formKey.currentState!.validate()) return;
    final normalized = _controllers
        .map((c) => int.parse(c.text.trim())
            .toString()
            .padLeft(widget.serialDigits, '0'))
        .toList();
    if (normalized.toSet().length != normalized.length) {
      setState(() => _errorMsg = 'Duplicate serial numbers are not allowed.');
      return;
    }

    final excludeSet =
        widget.mode == CouponManageMode.edit ? _editIndices.toSet() : null;
    for (final s in normalized) {
      if (_isSerialUsedElsewhere(s, excludeOwnIndices: excludeSet)) {
        setState(() =>
            _errorMsg = 'Serial $s is already assigned to another coupon.');
        return;
      }
    }

    setState(() => _isSaving = true);
    try {
      // Re-fetch & reconcile latest from Supabase to release deleted-order serials
      // and prevent concurrent issue/duplicate race conditions
      final reconciled = await ExpoService.instance
          .reconcileExhibitionCoupons(widget.exhibitionId);
      final latestSerialsMap = reconciled.couponSerials;
      final latestTakenMap = reconciled.couponsTaken;
      final latestAddedBy = List<Map<String, dynamic>>.from(
          reconciled.addedBy[widget.customerKey] ?? []);
      final latestTaken = latestTakenMap[widget.customerKey] ?? 0;
      final latestCustomerSerials =
          List<Map<String, dynamic>>.from(latestSerialsMap[widget.customerKey] ?? []);

      if (widget.mode == CouponManageMode.issue) {
        if (latestTaken != widget.couponsTaken) {
          if (mounted) {
            setState(() {
              _isSaving = false;
              _errorMsg =
                  'Coupons for this customer were just updated by another user. Please go back and refresh.';
            });
          }
          return;
        }
        for (final s in normalized) {
          final targetNum = int.tryParse(s);
          for (final entry in latestSerialsMap.entries) {
            if (entry.value.any((e) {
              final existingStr = (e['serial'] ?? '').toString().trim();
              final existingNum = int.tryParse(existingStr);
              if (targetNum != null && existingNum != null) {
                return existingNum == targetNum;
              }
              return existingStr == s;
            })) {
              if (mounted) {
                setState(() {
                  _isSaving = false;
                  _errorMsg = 'Serial $s was just assigned by another user.';
                });
              }
              return;
            }
          }
        }
      }

      final updated = latestCustomerSerials.isNotEmpty
          ? latestCustomerSerials
          : List<Map<String, dynamic>>.from(widget.existingSerials);
      int newTaken = latestTaken;
      List<Map<String, dynamic>>? updatedAddedBy;

      if (widget.mode == CouponManageMode.issue) {
        final nowIso = DateTime.now().toIso8601String();
        final cache = UserCacheService.instance;
        try {
          await cache.ensureLoaded();
        } catch (_) {}
        final username = (cache.username ?? '').trim().isNotEmpty
            ? cache.username!.trim()
            : (FirebaseAuth.instance.currentUser?.email ?? 'Unknown');
        updatedAddedBy = List<Map<String, dynamic>>.from(latestAddedBy);
        for (final s in normalized) {
          updated.add({'serial': s, 'issued_at': nowIso});
          updatedAddedBy.add({
            'username': username,
            'serial': s,
            'issued_at': nowIso,
          });
        }
        newTaken = latestTaken + normalized.length;
      } else {
        for (int i = 0; i < _editIndices.length; i++) {
          final idx = _editIndices[i];
          if (idx < updated.length) {
            final oldSerial = (updated[idx]['serial'] ?? '').toString().trim();
            final newSerial = normalized[i];
            updated[idx] = {
              ...updated[idx],
              'serial': newSerial,
            };
            if (latestAddedBy.isNotEmpty) {
              updatedAddedBy ??=
                  List<Map<String, dynamic>>.from(latestAddedBy);
              for (int j = 0; j < updatedAddedBy.length; j++) {
                if ((updatedAddedBy[j]['serial'] ?? '').toString().trim() ==
                    oldSerial) {
                  updatedAddedBy[j] = {
                    ...updatedAddedBy[j],
                    'serial': newSerial,
                  };
                }
              }
            }
          }
        }
      }

      await ExpoService.instance.upsertCustomerCouponsTaken(
        exhibitionId: widget.exhibitionId,
        customerPhone: widget.customerKey,
        couponsTaken: newTaken,
        couponSerials: updated,
        addedBy: updatedAddedBy,
      );
      if (!mounted) return;
      Navigator.of(context).pop({
        'couponsTaken': newTaken,
        'couponSerials': updated,
        if (updatedAddedBy != null) 'addedBy': updatedAddedBy,
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMsg = 'Failed to save: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor =
        isDark ? const Color(0xFF0A192F) : const Color(0xFFF4F7FA);
    final cardColor = isDark ? const Color(0xFF0F243E) : Colors.white;

    final String title;
    final String actionLabel;
    final Color accentColor;
    switch (widget.mode) {
      case CouponManageMode.issue:
        title = 'Issue ${widget.remainingCoupons} Coupon${widget.remainingCoupons > 1 ? 's' : ''}';
        actionLabel = 'Confirm & Issue';
        accentColor = _primaryBlue;
        break;
      case CouponManageMode.remove:
        title = 'Remove Coupons';
        actionLabel = 'Remove Selected (${_selectedRemoveIndices.length})';
        accentColor = Colors.redAccent;
        break;
      case CouponManageMode.edit:
        title = "Edit Today's Serials";
        actionLabel = 'Save Changes';
        accentColor = _primaryGreen;
        break;
    }

    final displayName = widget.customerName.isNotEmpty
        ? widget.customerName
        : widget.shopName;

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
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
      ),
      body: Column(
        children: [
          // Customer Header Card
          Container(
            width: double.infinity,
            margin: const EdgeInsets.all(14),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _primaryBlue.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: _primaryBlue.withValues(alpha: 0.12),
                  child: const Icon(Icons.confirmation_number_rounded,
                      color: _primaryBlue),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Taken: ${widget.couponsTaken} / ${widget.totalEligibleCoupons}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: isDark ? Colors.white70 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Expanded(
            child: widget.mode == CouponManageMode.remove
                ? ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    itemCount: widget.existingSerials.length,
                    itemBuilder: (context, index) {
                      final entry = widget.existingSerials[index];
                      final serial = (entry['serial'] ?? '').toString();
                      final dt = DateTime.tryParse(
                              (entry['issued_at'] ?? '').toString())
                          ?.toLocal();
                      final dateLabel = dt != null
                          ? DateFormat('dd MMM yyyy, hh:mm a').format(dt)
                          : '';
                      final selected = _selectedRemoveIndices.contains(index);

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: _isSaving
                              ? null
                              : () {
                                  setState(() {
                                    _errorMsg = null;
                                    if (selected) {
                                      _selectedRemoveIndices.remove(index);
                                    } else {
                                      _selectedRemoveIndices.add(index);
                                    }
                                  });
                                },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: selected
                                  ? Colors.redAccent.withValues(alpha: 0.08)
                                  : cardColor,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: selected
                                    ? Colors.redAccent
                                    : _primaryBlue.withValues(alpha: 0.2),
                                width: selected ? 1.6 : 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: selected
                                        ? Colors.redAccent
                                        : Colors.transparent,
                                    border: Border.all(
                                      color: selected
                                          ? Colors.redAccent
                                          : _primaryBlue.withValues(alpha: 0.5),
                                      width: 1.6,
                                    ),
                                  ),
                                  child: selected
                                      ? const Icon(Icons.check_rounded,
                                          size: 16, color: Colors.white)
                                      : null,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Serial #$serial',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14.5,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87,
                                        ),
                                      ),
                                      if (dateLabel.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          'Issued: $dateLabel',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: isDark
                                                ? Colors.white60
                                                : Colors.black54,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  )
                : Form(
                    key: _formKey,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: _controllers.length,
                      itemBuilder: (context, i) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: TextFormField(
                            controller: _controllers[i],
                            focusNode: _focusNodes[i],
                            autofocus: i == 0,
                            keyboardType: TextInputType.number,
                            maxLength: widget.serialDigits,
                            textInputAction: i < _controllers.length - 1
                                ? TextInputAction.next
                                : TextInputAction.done,
                            onFieldSubmitted: (_) {
                              if (i < _focusNodes.length - 1) {
                                FocusScope.of(context)
                                    .requestFocus(_focusNodes[i + 1]);
                              }
                            },
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                            decoration: InputDecoration(
                              labelText:
                                  'Coupon ${i + 1} Serial (${widget.serialMin.toString().padLeft(widget.serialDigits, '0')} - ${widget.serialMax.toString().padLeft(widget.serialDigits, '0')})',
                              counterText: '',
                              filled: true,
                              fillColor: cardColor,
                              prefixIcon: const Icon(Icons.tag_rounded,
                                  color: _primaryBlue),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: _primaryBlue.withValues(alpha: 0.25),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: _primaryBlue, width: 1.6),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide:
                                    const BorderSide(color: Colors.redAccent),
                              ),
                              focusedErrorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: Colors.redAccent, width: 1.6),
                              ),
                            ),
                            validator: (v) => _validateSerial(v ?? ''),
                          ),
                        );
                      },
                    ),
                  ),
          ),

          if (_errorMsg != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                _errorMsg!,
                style: const TextStyle(
                  color: Colors.redAccent,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),

          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : Text(
                          actionLabel,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
