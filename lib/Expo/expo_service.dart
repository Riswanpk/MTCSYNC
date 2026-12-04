import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../Navigation/user_cache_service.dart';
import 'expo_supabase_config.dart';

// ---------------------------------------------------------------------------
// Parsing helpers (Supabase / PostgREST returns ISO strings & JSON numbers)
// ---------------------------------------------------------------------------

DateTime _parseDate(dynamic field, {DateTime? fallback}) {
  if (field is DateTime) return field.toLocal();
  if (field is String) {
    final parsed = DateTime.tryParse(field);
    if (parsed != null) return parsed.isUtc ? parsed.toLocal() : parsed;
  }
  return fallback ?? DateTime.now();
}

DateTime? _parseNullableDate(dynamic field) {
  if (field == null) return null;
  return _parseDate(field);
}

double _toDouble(dynamic v) => (v as num?)?.toDouble() ?? 0.0;
int _toInt(dynamic v) => (v as num?)?.toInt() ?? 0;

List<String> _parseStringList(dynamic raw, {String? fallback}) {
  final out = <String>[];
  final seen = <String>{};
  if (raw is List) {
    for (final item in raw) {
      final s = item?.toString().trim() ?? '';
      if (s.isNotEmpty && seen.add(s)) out.add(s);
    }
  }
  final fb = fallback?.trim() ?? '';
  if (fb.isNotEmpty && seen.add(fb)) {
    out.insert(0, fb);
  }
  return out;
}

/// timestamptz columns: always send UTC ISO-8601.
String _ts(DateTime d) => d.toUtc().toIso8601String();

/// date columns: send yyyy-MM-dd (local calendar date).
String _dateOnly(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// Data model representing an Exhibition created by an Admin.
class Exhibition {
  final String id;
  final String name;
  final DateTime startDate;
  final DateTime endDate;
  final String location;
  final List<String> selectedUserIds;
  final List<Map<String, dynamic>> selectedUsers;
  final bool isManuallyEnded;
  final DateTime? endedAt;
  final double minCouponAmount;
  final int couponSerialMin;
  final int couponSerialMax;
  final int couponSerialDigits;
  final DateTime createdAt;
  final String createdBy;
  final String createdByName;

  const Exhibition({
    required this.id,
    required this.name,
    required this.startDate,
    required this.endDate,
    required this.location,
    required this.selectedUserIds,
    required this.selectedUsers,
    this.isManuallyEnded = false,
    this.endedAt,
    this.minCouponAmount = 10000.0,
    this.couponSerialMin = 1,
    this.couponSerialMax = 4000,
    this.couponSerialDigits = 4,
    required this.createdAt,
    required this.createdBy,
    required this.createdByName,
  });

  bool get isDateEnded => DateTime.now().isAfter(endDate);

  bool get isActive {
    final now = DateTime.now();
    return now.isAfter(startDate) && !isDateEnded && !isManuallyEnded;
  }

  bool get isUpcoming {
    return DateTime.now().isBefore(startDate);
  }

  /// True only after the Admin manually clicks "End Exhibition".
  bool get isEnded => isManuallyEnded;

  /// Orders can only be added while the exhibition date hasn't expired and Admin hasn't ended it.
  bool get canAddOrders => !isDateEnded && !isManuallyEnded;

  /// Row for the `expo.exhibitions` table.
  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'start_date': _ts(startDate),
      'end_date': _ts(endDate),
      'location': location,
      'selected_user_ids': selectedUserIds,
      'selected_users': selectedUsers,
      'min_coupon_amount': minCouponAmount,
      'coupon_serial_min': couponSerialMin,
      'coupon_serial_max': couponSerialMax,
      'coupon_serial_digits': couponSerialDigits,
      'created_at': _ts(createdAt),
      'created_by': createdBy,
      'created_by_name': createdByName,
    };
  }

  factory Exhibition.fromMap(Map<String, dynamic> data) {
    final rawUserIds = data['selected_user_ids'];
    final List<String> userIds = rawUserIds is List
        ? rawUserIds.map((e) => e.toString()).toList()
        : <String>[];

    final rawUsers = data['selected_users'];
    bool metaEnded = false;
    DateTime? metaEndedAt;
    final List<Map<String, dynamic>> users = <Map<String, dynamic>>[];
    if (rawUsers is List) {
      for (final item in rawUsers) {
        if (item is Map) {
          final m = Map<String, dynamic>.from(item);
          if (m['__meta_ended__'] == true) {
            metaEnded = true;
            metaEndedAt = _parseNullableDate(m['ended_at']) ?? metaEndedAt;
          } else {
            users.add(m);
          }
        }
      }
    }

    final bool manuallyEnded = (data['is_ended'] == true) || metaEnded;
    final DateTime? endedAtVal =
        _parseNullableDate(data['ended_at']) ?? metaEndedAt;
    final parsedMinCoupon = _toDouble(data['min_coupon_amount']);
    final parsedSerialMin = _toInt(data['coupon_serial_min']);
    final parsedSerialMax = _toInt(data['coupon_serial_max']);
    final parsedSerialDigits = _toInt(data['coupon_serial_digits']);

    return Exhibition(
      id: (data['id'] ?? '').toString(),
      name: data['name'] ?? '',
      startDate: _parseDate(data['start_date']),
      endDate: _parseDate(data['end_date']),
      location: data['location'] ?? '',
      selectedUserIds: userIds,
      selectedUsers: users,
      isManuallyEnded: manuallyEnded,
      endedAt: endedAtVal,
      minCouponAmount: parsedMinCoupon > 0 ? parsedMinCoupon : 10000.0,
      couponSerialMin: parsedSerialMin > 0 ? parsedSerialMin : 1,
      couponSerialMax: parsedSerialMax > 0 ? parsedSerialMax : 4000,
      couponSerialDigits: parsedSerialDigits >= 3 ? parsedSerialDigits : 4,
      createdAt: _parseDate(data['created_at']),
      createdBy: data['created_by'] ?? '',
      createdByName: data['created_by_name'] ?? '',
    );
  }
}

/// Item inside an Expo Order (stored as JSONB array in `expo.orders.items`).
class ExpoOrderItem {
  final String mtcCode;
  final String itemName;
  final String description;
  final int qty;
  final double rate;
  final double gst; // percentage e.g. 18.0
  final int gstType; // 0 = EXCLUDE, 1 = INCLUDE
  final double total;
  final String? photoUrl; // Photo of the item (not mandatory)
  final bool isDelivered; // Whether this item has been delivered by branch

  const ExpoOrderItem({
    required this.mtcCode,
    required this.itemName,
    required this.description,
    required this.qty,
    required this.rate,
    required this.gst,
    this.gstType = 0,
    required this.total,
    this.photoUrl,
    this.isDelivered = false,
  });

  ExpoOrderItem copyWith({bool? isDelivered}) {
    return ExpoOrderItem(
      mtcCode: mtcCode,
      itemName: itemName,
      description: description,
      qty: qty,
      rate: rate,
      gst: gst,
      gstType: gstType,
      total: total,
      photoUrl: photoUrl,
      isDelivered: isDelivered ?? this.isDelivered,
    );
  }

  /// Returns the effective GST rate considering the single-unit rate threshold.
  static double effectiveGstRate({
    required double rate,
    required double baseGst,
    double gstThreshold = 0.0,
    double gstAboveThreshold = 0.0,
  }) {
    if (gstThreshold > 0 && gstAboveThreshold > 0 && rate > gstThreshold) {
      return gstAboveThreshold;
    }
    return baseGst;
  }

  /// Taxable base amount before GST.
  /// When gstType == 1 (INCLUDE), extracts base from the GST-inclusive total.
  static double calculateSubtotal(
    int qty,
    double rate,
    double gst, {
    int gstType = 0,
  }) {
    final gross = (qty * rate).toDouble();
    if (gstType == 1) {
      return gst > 0 ? gross / (1.0 + (gst / 100.0)) : gross;
    }
    return gross;
  }

  /// GST component amount for the line item.
  static double calculateGstAmount(
    int qty,
    double rate,
    double gst, {
    int gstType = 0,
  }) {
    final gross = (qty * rate).toDouble();
    if (gstType == 1) {
      return gross - calculateSubtotal(qty, rate, gst, gstType: 1);
    }
    return gross * (gst / 100.0);
  }

  /// Final line item total (rate * qty when INCLUDE; + GST when EXCLUDE).
  static double calculateTotal(
    int qty,
    double rate,
    double gst, {
    int gstType = 0,
  }) {
    final base = (qty * rate).toDouble();
    if (gstType == 1) return base;
    final gstAmount = base * (gst / 100.0);
    return base + gstAmount;
  }

  Map<String, dynamic> toMap() {
    return {
      'mtcCode': mtcCode,
      'itemName': itemName,
      'description': description,
      'qty': qty,
      'rate': rate,
      'gst': gst,
      'gstType': gstType,
      'total': total,
      if (photoUrl != null && photoUrl!.isNotEmpty) 'photoUrl': photoUrl,
      if (isDelivered) 'isDelivered': true,
    };
  }

  factory ExpoOrderItem.fromMap(Map<String, dynamic> map) {
    return ExpoOrderItem(
      mtcCode: map['mtcCode'] ?? '',
      itemName: map['itemName'] ?? '',
      description: map['description'] ?? '',
      qty: _toInt(map['qty']),
      rate: _toDouble(map['rate']),
      gst: _toDouble(map['gst']),
      gstType: _toInt(map['gstType']),
      total: _toDouble(map['total']),
      photoUrl: map['photoUrl'],
      isDelivered: map['isDelivered'] == true,
    );
  }
}

/// Full Expo Order submitted by a user.
class ExpoOrder {
  final String id;
  final int? billNumber; // Unique sequential bill number generated by Postgres sequence
  final String exhibitionId;
  final String exhibitionName;
  final String orderType; // 'Spot Delivery', 'Booking', 'Stall Delivery'
  final DateTime orderDate;
  final String shopName;
  final String customerName;
  final String place;
  final String district;
  final String state;
  final String phone;
  final String preferredBranch;
  final String preferredSalesman;
  final List<ExpoOrderItem> items;
  final double subtotal;
  final double totalGst;
  final double roundOff; // Round-off applied to reach a whole-rupee total
  final double discountAmount;
  final double totalAmount; // Final (rounded) amount payable
  final int totalQty;
  final double advanceAmount; // Advance paid (for booking / stall delivery)
  final double balanceAmount; // Remaining balance due
  final String status; // 'Pending Verification', 'Completed'
  final String paymentMode; // 'Cash', 'UPI', 'UPI + Cash', 'Bank', 'Bank + Cash'
  final double cashAmount; // Cash portion of initial payment
  final double onlineAmount; // UPI / Bank portion of initial payment
  final String? paymentProofUrl; // Public URL of receipt in Supabase Storage
  final List<String> paymentProofUrls; // Multiple receipt URLs in Supabase Storage
  final String? pickupPaymentMode; // Mode used for remaining balance paid at Stall Pickup
  final double pickupAmount; // Total collected at Stall Pickup
  final double pickupCashAmount; // Cash collected at Stall Pickup
  final double pickupOnlineAmount; // UPI / Bank collected at Stall Pickup
  final String? pickupPaymentProofUrl; // Receipt URL uploaded at Stall Pickup
  final List<String> pickupPaymentProofUrls; // Multiple pickup receipt URLs

  List<String> get effectivePaymentProofUrls {
    final seen = <String>{};
    final out = <String>[];
    for (final u in paymentProofUrls) {
      final t = u.trim();
      if (t.isNotEmpty && seen.add(t)) out.add(t);
    }
    final single = paymentProofUrl?.trim() ?? '';
    if (single.isNotEmpty && seen.add(single)) out.insert(0, single);
    return out;
  }

  List<String> get effectivePickupPaymentProofUrls {
    final seen = <String>{};
    final out = <String>[];
    for (final u in pickupPaymentProofUrls) {
      final t = u.trim();
      if (t.isNotEmpty && seen.add(t)) out.add(t);
    }
    final single = pickupPaymentProofUrl?.trim() ?? '';
    if (single.isNotEmpty && seen.add(single)) out.insert(0, single);
    return out;
  }
  final String? deliveryPhotoUrl;
  final DateTime? pickedUpAt; // Timestamp when stall delivery was picked up
  final String notes; // Order notes
  final DateTime? deliveryDate; // Delivery date for booking orders
  final DateTime? stallPickupDate; // Expected pickup date during exhibition for Stall Delivery
  final bool isConvertedToBooking; // True if stall delivery wasn't picked up and got converted to booking
  final String? stallPickupStatus; // 'Pending Pickup', 'Picked Up', 'Converted to Booking'
  final String? claimedById; // User UID currently reviewing/verifying
  final String? verifiedById;
  final String? verifiedByName;
  final bool cashVerified;
  final String? cashVerifiedById;
  final String? cashVerifiedByName;
  final DateTime? cashVerifiedAt;
  final bool onlineVerified;
  final String? onlineVerifiedById;
  final String? onlineVerifiedByName;
  final DateTime? onlineVerifiedAt;
  final String? claimedByName; // Name of reviewer
  final DateTime? claimedAt; // Timestamp when claim was made
  final String branchDeliveryStatus; // 'Pending', 'Partial', 'Delivered'
  final DateTime? branchDeliveredAt; // Timestamp when branch marked order delivered
  final List<Map<String, dynamic>> transferHistory;
  final String createdUserId;
  final String createdUserName;
  final String createdUserBranch;
  final DateTime createdAt;
  final DateTime? completedAt;
  final bool entryDone;
  final bool couponTaken;

  bool get isBranchDelivered =>
      branchDeliveryStatus == 'Delivered' ||
      stallPickupStatus == 'Branch Delivered';

  bool get isBranchPartiallyDelivered =>
      !isBranchDelivered &&
      (branchDeliveryStatus == 'Partial' ||
          items.any((it) => it.isDelivered));

  /// True if [userId] created this order.
  bool wasHandledByUser(String userId) {
    if (userId.isEmpty) return false;
    return createdUserId == userId;
  }

  const ExpoOrder({
    required this.id,
    this.billNumber,
    required this.exhibitionId,
    required this.exhibitionName,
    required this.orderType,
    required this.orderDate,
    required this.shopName,
    required this.customerName,
    required this.place,
    required this.district,
    required this.state,
    required this.phone,
    required this.preferredBranch,
    required this.preferredSalesman,
    required this.items,
    required this.subtotal,
    required this.totalGst,
    this.roundOff = 0.0,
    this.discountAmount = 0.0,
    required this.totalAmount,
    required this.totalQty,
    this.advanceAmount = 0.0,
    this.balanceAmount = 0.0,
    required this.status,
    this.paymentMode = 'Cash',
    this.cashAmount = 0.0,
    this.onlineAmount = 0.0,
    this.paymentProofUrl,
    this.paymentProofUrls = const [],
    this.pickupPaymentMode,
    this.pickupAmount = 0.0,
    this.pickupCashAmount = 0.0,
    this.pickupOnlineAmount = 0.0,
    this.pickupPaymentProofUrl,
    this.pickupPaymentProofUrls = const [],
    this.deliveryPhotoUrl,
    this.pickedUpAt,
    this.notes = '',
    this.deliveryDate,
    this.stallPickupDate,
    this.isConvertedToBooking = false,
    this.stallPickupStatus,
    this.claimedById,
    this.verifiedById,
    this.verifiedByName,
    this.cashVerified = false,
    this.cashVerifiedById,
    this.cashVerifiedByName,
    this.cashVerifiedAt,
    this.onlineVerified = false,
    this.onlineVerifiedById,
    this.onlineVerifiedByName,
    this.onlineVerifiedAt,
    this.claimedByName,
    this.claimedAt,
    this.branchDeliveryStatus = 'Pending',
    this.branchDeliveredAt,
    this.transferHistory = const [],
    required this.createdUserId,
    required this.createdUserName,
    required this.createdUserBranch,
    required this.createdAt,
    this.completedAt,
    this.entryDone = false,
    this.couponTaken = false,
  });

  /// Row for the `expo.orders` table (id / created_at are generated by DB).
  Map<String, dynamic> toMap() {
    return {
      'exhibition_id': exhibitionId,
      'exhibition_name': exhibitionName,
      'order_type': orderType,
      'order_date': _ts(orderDate),
      'shop_name': shopName,
      'customer_name': customerName,
      'place': place,
      'district': district,
      'state': state,
      'phone': phone,
      'preferred_branch': preferredBranch,
      'preferred_salesman': preferredSalesman,
      'items': items.map((e) => e.toMap()).toList(),
      'subtotal': subtotal,
      'total_gst': totalGst,
      'round_off': roundOff,
      'discount_amount': discountAmount,
      'total_amount': totalAmount,
      'total_qty': totalQty,
      'advance_amount': advanceAmount,
      'balance_amount': balanceAmount,
      'status': status,
      'payment_mode': normalizePaymentMode(paymentMode),
      'cash_amount': cashAmount,
      'online_amount': onlineAmount,
      'payment_proof_url': effectivePaymentProofUrls.isNotEmpty
          ? effectivePaymentProofUrls.first
          : null,
      'payment_proof_urls': effectivePaymentProofUrls,
      'pickup_payment_mode':
          (pickupPaymentMode != null && pickupPaymentMode!.isNotEmpty)
              ? normalizePaymentMode(pickupPaymentMode)
              : null,
      'pickup_amount': pickupAmount,
      'pickup_cash_amount': pickupCashAmount,
      'pickup_online_amount': pickupOnlineAmount,
      'pickup_payment_proof_url': effectivePickupPaymentProofUrls.isNotEmpty
          ? effectivePickupPaymentProofUrls.first
          : null,
      'pickup_payment_proof_urls': effectivePickupPaymentProofUrls,
      'picked_up_at': pickedUpAt != null ? _ts(pickedUpAt!) : null,
      'notes': notes.trim().isNotEmpty ? notes.trim() : null,
      'delivery_date': deliveryDate != null ? _dateOnly(deliveryDate!) : null,
      'stall_pickup_date':
          stallPickupDate != null ? _dateOnly(stallPickupDate!) : null,
      'is_converted_to_booking': isConvertedToBooking,
      'stall_pickup_status':
          (stallPickupStatus != null && stallPickupStatus!.isNotEmpty)
              ? stallPickupStatus
              : null,
      'created_user_id': createdUserId,
      'created_user_name': createdUserName,
      'created_user_branch': createdUserBranch,
      'completed_at': completedAt != null ? _ts(completedAt!) : null,
      'entry_done': entryDone,
      'coupon_taken': couponTaken,
    };
  }

  factory ExpoOrder.fromMap(Map<String, dynamic> data) {
    final rawItems = data['items'];
    final List<ExpoOrderItem> itemsList = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => ExpoOrderItem.fromMap(Map<String, dynamic>.from(e)))
            .toList()
        : <ExpoOrderItem>[];

    final totalAmount = _toDouble(data['total_amount']);
    final advance = _toDouble(data['advance_amount']);
    final rawBranchStatus = data['branch_delivery_status']?.toString().trim();
    final fallbackDelivered =
        data['stall_pickup_status']?.toString().trim() == 'Branch Delivered';
    final branchStatus =
        (rawBranchStatus != null && rawBranchStatus.isNotEmpty)
            ? rawBranchStatus
            : (fallbackDelivered ? 'Delivered' : 'Pending');

    return ExpoOrder(
      id: (data['id'] ?? '').toString(),
      billNumber: (data['bill_number'] as num?)?.toInt(),
      exhibitionId: (data['exhibition_id'] ?? '').toString(),
      exhibitionName: data['exhibition_name'] ?? '',
      orderType: data['order_type'] ?? 'Spot Delivery',
      orderDate: _parseDate(data['order_date']),
      shopName: data['shop_name'] ?? '',
      customerName: data['customer_name'] ?? '',
      place: data['place'] ?? '',
      district: data['district'] ?? '',
      state: data['state'] ?? '',
      phone: data['phone'] ?? '',
      preferredBranch: data['preferred_branch'] ?? '',
      preferredSalesman: data['preferred_salesman'] ?? 'N/A',
      items: itemsList,
      subtotal: _toDouble(data['subtotal']),
      totalGst: _toDouble(data['total_gst']),
      roundOff: _toDouble(data['round_off']),
      discountAmount: _toDouble(data['discount_amount']),
      totalAmount: totalAmount,
      totalQty: _toInt(data['total_qty']),
      advanceAmount: advance,
      balanceAmount: data['balance_amount'] != null
          ? _toDouble(data['balance_amount'])
          : (totalAmount - advance),
      status: data['status'] ?? 'Pending',
      paymentMode: normalizePaymentMode(data['payment_mode']?.toString()),
      cashAmount: _toDouble(data['cash_amount']),
      onlineAmount: _toDouble(data['online_amount']),
      paymentProofUrl: data['payment_proof_url'],
      paymentProofUrls: _parseStringList(data['payment_proof_urls'],
          fallback: data['payment_proof_url']?.toString()),
      pickupPaymentMode: data['pickup_payment_mode'] != null &&
              data['pickup_payment_mode'].toString().trim().isNotEmpty
          ? normalizePaymentMode(data['pickup_payment_mode'].toString())
          : null,
      pickupAmount: _toDouble(data['pickup_amount']),
      pickupCashAmount: _toDouble(data['pickup_cash_amount']),
      pickupOnlineAmount: _toDouble(data['pickup_online_amount']),
      pickupPaymentProofUrl: data['pickup_payment_proof_url'],
      pickupPaymentProofUrls: _parseStringList(
          data['pickup_payment_proof_urls'],
          fallback: data['pickup_payment_proof_url']?.toString()),
      deliveryPhotoUrl: data['delivery_photo_url'],
      pickedUpAt: _parseNullableDate(data['picked_up_at']),
      notes: (data['notes'] ?? '').toString(),
      deliveryDate: _parseNullableDate(data['delivery_date']),
      stallPickupDate: _parseNullableDate(data['stall_pickup_date']),
      isConvertedToBooking: data['is_converted_to_booking'] ?? false,
      stallPickupStatus: data['stall_pickup_status'],
      claimedById: data['claimed_by_id']?.toString(),
      verifiedById: data['verified_by_id']?.toString(),
      verifiedByName: data['verified_by_name']?.toString(),
      cashVerified: data['cash_verified'] == true,
      cashVerifiedById: data['cash_verified_by_id']?.toString(),
      cashVerifiedByName: data['cash_verified_by_name']?.toString(),
      cashVerifiedAt: _parseNullableDate(data['cash_verified_at']),
      onlineVerified: data['online_verified'] == true,
      onlineVerifiedById: data['online_verified_by_id']?.toString(),
      onlineVerifiedByName: data['online_verified_by_name']?.toString(),
      onlineVerifiedAt: _parseNullableDate(data['online_verified_at']),
      claimedByName: data['claimed_by_name']?.toString(),
      claimedAt: _parseNullableDate(data['claimed_at']),
      branchDeliveryStatus: branchStatus,
      branchDeliveredAt: _parseNullableDate(data['branch_delivered_at']),
      transferHistory: data['transfer_history'] is List
          ? (data['transfer_history'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : const [],
      createdUserId: data['created_user_id'] ?? '',
      createdUserName: data['created_user_name'] ?? '',
      createdUserBranch: data['created_user_branch'] ?? '',
      createdAt: _parseDate(data['created_at']),
      completedAt: _parseNullableDate(data['completed_at']),
      entryDone: data['entry_done'] == true,
      couponTaken: data['coupon_taken'] == true,
    );
  }

  ExpoOrder copyWith({
    String? id,
    int? billNumber,
    String? exhibitionId,
    String? exhibitionName,
    String? orderType,
    DateTime? orderDate,
    String? shopName,
    String? customerName,
    String? place,
    String? district,
    String? state,
    String? phone,
    String? preferredBranch,
    String? preferredSalesman,
    List<ExpoOrderItem>? items,
    double? subtotal,
    double? totalGst,
    double? roundOff,
    double? discountAmount,
    double? totalAmount,
    int? totalQty,
    double? advanceAmount,
    double? balanceAmount,
    String? status,
    String? paymentMode,
    double? cashAmount,
    double? onlineAmount,
    String? paymentProofUrl,
    List<String>? paymentProofUrls,
    String? pickupPaymentMode,
    double? pickupAmount,
    double? pickupCashAmount,
    double? pickupOnlineAmount,
    String? pickupPaymentProofUrl,
    List<String>? pickupPaymentProofUrls,
    DateTime? pickedUpAt,
    String? notes,
    DateTime? deliveryDate,
    DateTime? stallPickupDate,
    bool? isConvertedToBooking,
    String? stallPickupStatus,
    String? claimedById,
    String? verifiedById,
    String? verifiedByName,
    bool? cashVerified,
    String? cashVerifiedById,
    String? cashVerifiedByName,
    DateTime? cashVerifiedAt,
    bool? onlineVerified,
    String? onlineVerifiedById,
    String? onlineVerifiedByName,
    DateTime? onlineVerifiedAt,
    String? claimedByName,
    DateTime? claimedAt,
    String? branchDeliveryStatus,
    DateTime? branchDeliveredAt,
    List<Map<String, dynamic>>? transferHistory,
    String? createdUserId,
    String? createdUserName,
    String? createdUserBranch,
    DateTime? createdAt,
    DateTime? completedAt,
    bool? entryDone,
    bool? couponTaken,
  }) {
    return ExpoOrder(
      id: id ?? this.id,
      billNumber: billNumber ?? this.billNumber,
      exhibitionId: exhibitionId ?? this.exhibitionId,
      exhibitionName: exhibitionName ?? this.exhibitionName,
      orderType: orderType ?? this.orderType,
      orderDate: orderDate ?? this.orderDate,
      shopName: shopName ?? this.shopName,
      customerName: customerName ?? this.customerName,
      place: place ?? this.place,
      district: district ?? this.district,
      state: state ?? this.state,
      phone: phone ?? this.phone,
      preferredBranch: preferredBranch ?? this.preferredBranch,
      preferredSalesman: preferredSalesman ?? this.preferredSalesman,
      items: items ?? this.items,
      subtotal: subtotal ?? this.subtotal,
      totalGst: totalGst ?? this.totalGst,
      roundOff: roundOff ?? this.roundOff,
      discountAmount: discountAmount ?? this.discountAmount,
      totalAmount: totalAmount ?? this.totalAmount,
      totalQty: totalQty ?? this.totalQty,
      advanceAmount: advanceAmount ?? this.advanceAmount,
      balanceAmount: balanceAmount ?? this.balanceAmount,
      status: status ?? this.status,
      paymentMode: paymentMode ?? this.paymentMode,
      cashAmount: cashAmount ?? this.cashAmount,
      onlineAmount: onlineAmount ?? this.onlineAmount,
      paymentProofUrl: paymentProofUrl ?? this.paymentProofUrl,
      paymentProofUrls: paymentProofUrls ?? this.paymentProofUrls,
      pickupPaymentMode: pickupPaymentMode ?? this.pickupPaymentMode,
      pickupAmount: pickupAmount ?? this.pickupAmount,
      pickupCashAmount: pickupCashAmount ?? this.pickupCashAmount,
      pickupOnlineAmount: pickupOnlineAmount ?? this.pickupOnlineAmount,
      pickupPaymentProofUrl:
          pickupPaymentProofUrl ?? this.pickupPaymentProofUrl,
      pickupPaymentProofUrls:
          pickupPaymentProofUrls ?? this.pickupPaymentProofUrls,
      pickedUpAt: pickedUpAt ?? this.pickedUpAt,
      notes: notes ?? this.notes,
      deliveryDate: deliveryDate ?? this.deliveryDate,
      stallPickupDate: stallPickupDate ?? this.stallPickupDate,
      isConvertedToBooking: isConvertedToBooking ?? this.isConvertedToBooking,
      stallPickupStatus: stallPickupStatus ?? this.stallPickupStatus,
      claimedById: claimedById ?? this.claimedById,
      verifiedById: verifiedById ?? this.verifiedById,
      verifiedByName: verifiedByName ?? this.verifiedByName,
      cashVerified: cashVerified ?? this.cashVerified,
      cashVerifiedById: cashVerifiedById ?? this.cashVerifiedById,
      cashVerifiedByName: cashVerifiedByName ?? this.cashVerifiedByName,
      cashVerifiedAt: cashVerifiedAt ?? this.cashVerifiedAt,
      onlineVerified: onlineVerified ?? this.onlineVerified,
      onlineVerifiedById: onlineVerifiedById ?? this.onlineVerifiedById,
      onlineVerifiedByName: onlineVerifiedByName ?? this.onlineVerifiedByName,
      onlineVerifiedAt: onlineVerifiedAt ?? this.onlineVerifiedAt,
      claimedByName: claimedByName ?? this.claimedByName,
      claimedAt: claimedAt ?? this.claimedAt,
      branchDeliveryStatus: branchDeliveryStatus ?? this.branchDeliveryStatus,
      branchDeliveredAt: branchDeliveredAt ?? this.branchDeliveredAt,
      transferHistory: transferHistory ?? this.transferHistory,
      createdUserId: createdUserId ?? this.createdUserId,
      createdUserName: createdUserName ?? this.createdUserName,
      createdUserBranch: createdUserBranch ?? this.createdUserBranch,
      createdAt: createdAt ?? this.createdAt,
      completedAt: completedAt ?? this.completedAt,
      entryDone: entryDone ?? this.entryDone,
      couponTaken: couponTaken ?? this.couponTaken,
    );
  }

  static const List<String> paymentModes = [
    'Cash',
    'UPI',
    'UPI + Cash',
    'Bank',
    'Bank + Cash',
  ];

  static String normalizePaymentMode(String? mode) {
    final trimmed = (mode ?? '').trim();
    if (trimmed.isEmpty) return 'Cash';
    if (trimmed == 'Bank Transfer') return 'Bank';
    return trimmed;
  }

  static bool modeRequiresReceipt(String mode) {
    final m = normalizePaymentMode(mode);
    return m == 'UPI' || m == 'UPI + Cash' || m == 'Bank' || m == 'Bank + Cash';
  }

  static bool modeIsSplit(String mode) {
    final m = normalizePaymentMode(mode);
    return m == 'UPI + Cash' || m == 'Bank + Cash';
  }

  static bool modeHasCash(String mode) {
    final m = normalizePaymentMode(mode);
    return m == 'Cash' || m == 'UPI + Cash' || m == 'Bank + Cash';
  }

  static bool modeUsesUpiBucket(String mode) {
    final m = normalizePaymentMode(mode);
    return m == 'UPI' || m == 'UPI + Cash';
  }

  static String onlineLabelForMode(String mode) {
    final m = normalizePaymentMode(mode);
    if (m == 'UPI' || m == 'UPI + Cash') return 'UPI';
    if (m == 'Bank' || m == 'Bank + Cash') return 'Bank';
    return 'Online';
  }

  String get normalizedPaymentMode => normalizePaymentMode(paymentMode);

  double get initialPaidAmount =>
      orderType == 'Spot Delivery' ? totalAmount : advanceAmount;

  double get effectiveCashAmount {
    final m = normalizedPaymentMode;
    if (!modeHasCash(m)) return 0.0;
    if (modeIsSplit(m)) return cashAmount;
    return cashAmount > 0 ? cashAmount : initialPaidAmount;
  }

  double get effectiveOnlineAmount {
    final m = normalizedPaymentMode;
    if (m == 'Cash') return 0.0;
    if (modeIsSplit(m)) return onlineAmount;
    return onlineAmount > 0 ? onlineAmount : initialPaidAmount;
  }

  double get effectivePickupCashAmount {
    if (pickupPaymentMode == null || pickupAmount <= 0) return 0.0;
    final m = normalizePaymentMode(pickupPaymentMode);
    if (!modeHasCash(m)) return 0.0;
    if (modeIsSplit(m)) return pickupCashAmount;
    return pickupCashAmount > 0 ? pickupCashAmount : pickupAmount;
  }

  double get effectivePickupOnlineAmount {
    if (pickupPaymentMode == null || pickupAmount <= 0) return 0.0;
    final m = normalizePaymentMode(pickupPaymentMode);
    if (m == 'Cash') return 0.0;
    if (modeIsSplit(m)) return pickupOnlineAmount;
    return pickupOnlineAmount > 0 ? pickupOnlineAmount : pickupAmount;
  }

  double get totalPaidAmount => initialPaidAmount + pickupAmount;

  /// Total GST across items whose GST is excluded (`gstType == 0`).
  double get totalExcludedGst {
    double sum = 0.0;
    for (final it in items) {
      if (it.gstType == 0) {
        sum += ExpoOrderItem.calculateGstAmount(
          it.qty,
          it.rate,
          it.gst,
          gstType: 0,
        );
      }
    }
    return sum;
  }

  double get totalCashCollected =>
      effectiveCashAmount + effectivePickupCashAmount;

  /// Cash amount currently pending collection/verification.
  /// For Stall Delivery picked up with a pickup payment, only the pickup cash
  /// is pending (the initial advance cash was already collected/verified).
  double get pendingCashToCollect {
    if (stallPickupStatus == 'Picked Up' && pickupAmount > 0) {
      return effectivePickupCashAmount;
    }
    return effectiveCashAmount;
  }

  bool get hasCashComponent =>
      modeHasCash(paymentMode) ||
      (pickupPaymentMode != null &&
          pickupAmount > 0 &&
          modeHasCash(pickupPaymentMode!));

  bool get isSplitPayment =>
      (stallPickupStatus == 'Picked Up' &&
              pickupAmount > 0 &&
              pickupPaymentMode != null)
          ? modeIsSplit(pickupPaymentMode!)
          : modeIsSplit(paymentMode);

  bool get requiresCashVerification =>
      hasCashComponent && totalCashCollected > 0;

  bool get requiresOnlineVerification =>
      (modeRequiresReceipt(paymentMode) && effectiveOnlineAmount > 0) ||
      (pickupPaymentMode != null &&
          modeRequiresReceipt(pickupPaymentMode!) &&
          effectivePickupOnlineAmount > 0);

  bool get isCashPartVerified =>
      status == 'Completed' || cashVerified || !requiresCashVerification;

  bool get isOnlinePartVerified =>
      status == 'Completed' || onlineVerified || !requiresOnlineVerification;

  bool get hasUnverifiedCash =>
      status != 'Completed' && requiresCashVerification && !cashVerified;

  bool get hasUnverifiedOnline =>
      status != 'Completed' && requiresOnlineVerification && !onlineVerified;

  String get onlineMethodLabel =>
      (stallPickupStatus == 'Picked Up' &&
              pickupAmount > 0 &&
              pickupPaymentMode != null)
          ? onlineLabelForMode(pickupPaymentMode!)
          : onlineLabelForMode(paymentMode);

  bool isClaimedByOtherUser(String currentUserId, [DateTime? nowTime]) {
    final refNow = nowTime ?? DateTime.now();
    return claimedById != null &&
        claimedById!.isNotEmpty &&
        claimedById != currentUserId &&
        claimedAt != null &&
        refNow.difference(claimedAt!).inMinutes < 5;
  }
}

/// Represents a single added or edited item produced by Excel catalog sync.
class ExpoItemSyncChange {
  final String mtcCode;
  final String itemName;
  final double gst;
  final int gstType; // 0 = EXCLUDE, 1 = INCLUDE
  final double gstAboveThreshold;
  final double gstThreshold;
  final bool isAdded;

  final String? oldItemName;
  final double? oldGst;
  final int? oldGstType;
  final double? oldGstAboveThreshold;
  final double? oldGstThreshold;

  const ExpoItemSyncChange({
    required this.mtcCode,
    required this.itemName,
    required this.gst,
    required this.gstType,
    required this.gstAboveThreshold,
    required this.gstThreshold,
    required this.isAdded,
    this.oldItemName,
    this.oldGst,
    this.oldGstType,
    this.oldGstAboveThreshold,
    this.oldGstThreshold,
  });

  factory ExpoItemSyncChange.fromMap(
    Map<String, dynamic> m, {
    required bool isAdded,
  }) {
    return ExpoItemSyncChange(
      mtcCode: (m['mtc_code'] ?? '').toString(),
      itemName: (m['item_name'] ?? '').toString(),
      gst: (m['gst'] as num?)?.toDouble() ?? 0.0,
      gstType: (m['gst_type'] as num?)?.toInt() ?? 0,
      gstAboveThreshold: (m['gst_above_threshold'] as num?)?.toDouble() ?? 0.0,
      gstThreshold: (m['gst_threshold'] as num?)?.toDouble() ?? 0.0,
      isAdded: isAdded,
      oldItemName: m['old_item_name']?.toString(),
      oldGst: (m['old_gst'] as num?)?.toDouble(),
      oldGstType: (m['old_gst_type'] as num?)?.toInt(),
      oldGstAboveThreshold:
          (m['old_gst_above_threshold'] as num?)?.toDouble(),
      oldGstThreshold: (m['old_gst_threshold'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'mtc_code': mtcCode,
      'item_name': itemName,
      'gst': gst,
      'gst_type': gstType,
      'gst_above_threshold': gstAboveThreshold,
      'gst_threshold': gstThreshold,
      if (!isAdded) ...{
        'old_item_name': oldItemName,
        'old_gst': oldGst,
        'old_gst_type': oldGstType,
        'old_gst_above_threshold': oldGstAboveThreshold,
        'old_gst_threshold': oldGstThreshold,
      },
    };
  }

  List<String> get changedFields {
    if (isAdded) return const ['New Item'];
    final fields = <String>[];
    if (oldItemName != null && oldItemName != itemName) fields.add('Name');
    if (oldGst != null && oldGst != gst) fields.add('GST %');
    if (oldGstType != null && oldGstType != gstType) fields.add('GST Type');
    if ((oldGstAboveThreshold ?? 0.0) != gstAboveThreshold ||
        (oldGstThreshold ?? 0.0) != gstThreshold) {
      fields.add('GST Schedule');
    }
    return fields;
  }
}

/// Summary returned after syncing an uploaded Excel catalog into `expo.items`.
class ExpoItemsSyncResult {
  final String fileName;
  final int totalRows;
  final int addedCount;
  final int editedCount;
  final int unchangedCount;
  final int skippedRows;
  final int duplicateCodes;
  final List<ExpoItemSyncChange> addedItems;
  final List<ExpoItemSyncChange> editedItems;
  final DateTime? createdAt;
  final String? uploadedByName;

  const ExpoItemsSyncResult({
    required this.fileName,
    required this.totalRows,
    required this.addedCount,
    required this.editedCount,
    required this.unchangedCount,
    this.skippedRows = 0,
    this.duplicateCodes = 0,
    required this.addedItems,
    required this.editedItems,
    this.createdAt,
    this.uploadedByName,
  });

  factory ExpoItemsSyncResult.fromLogMap(Map<String, dynamic> row) {
    final rawAdded = (row['added_items'] as List?) ?? const [];
    final rawEdited = (row['edited_items'] as List?) ?? const [];
    return ExpoItemsSyncResult(
      fileName: (row['file_name'] ?? '').toString(),
      totalRows: _toInt(row['total_rows']),
      addedCount: _toInt(row['added_count']),
      editedCount: _toInt(row['edited_count']),
      unchangedCount: _toInt(row['unchanged_count']),
      addedItems: rawAdded
          .whereType<Map>()
          .map((e) => ExpoItemSyncChange.fromMap(
                Map<String, dynamic>.from(e),
                isAdded: true,
              ))
          .toList(),
      editedItems: rawEdited
          .whereType<Map>()
          .map((e) => ExpoItemSyncChange.fromMap(
                Map<String, dynamic>.from(e),
                isAdded: false,
              ))
          .toList(),
      createdAt: _parseNullableDate(row['created_at']),
      uploadedByName: row['uploaded_by_name']?.toString(),
    );
  }
}

/// Service handling all Expo operations on the Supabase `expo` schema
/// (Postgres tables + Realtime + Storage).
///
/// Tables inside `expo` schema (see docs/expo_supabase_setup.md):
///   expo.exhibitions, expo.orders, expo.customers, expo.items
class ExpoService {
  ExpoService._();
  static final ExpoService instance = ExpoService._();

  static const String _exhibitionsTable = 'exhibitions';
  static const String _ordersTable = 'orders';
  static const String _customersTable = 'customers';
  static const String _itemsTable = 'items';
  static const String _itemUploadLogsTable = 'item_upload_logs';
  static const String _customerCouponsTable = 'customer_coupons';

  final Set<String> _autoConvertedExhibitionIds = {};

  _SharedReplayStream<List<Exhibition>>? _exhibitionsSharedStream;
  _SharedReplayStream<List<ExpoOrder>>? _allOrdersSharedStream;
  final Map<String, _SharedReplayStream<List<ExpoOrder>>> _ordersSharedStreams =
      {};

  SupabaseClient get _db => ExpoSupabaseConfig.client;

  PostgrestQueryBuilder _table(String tableName) =>
      _db.schema(ExpoSupabaseConfig.schema).from(tableName);

  // --- Exhibitions Management ---

  Stream<List<Exhibition>> streamExhibitions() {
    _exhibitionsSharedStream ??= _SharedReplayStream<List<Exhibition>>(
      () => _db
          .schema(ExpoSupabaseConfig.schema)
          .from(_exhibitionsTable)
          .stream(primaryKey: ['id'])
          .order('start_date', ascending: false)
          .map((rows) => rows.map(Exhibition.fromMap).toList()),
    );
    return _exhibitionsSharedStream!.stream;
  }

  /// Forces a fresh REST fetch of all exhibitions and pushes the result into
  /// the shared exhibitions stream without reopening the Realtime channel.
  Future<void> refreshExhibitions() async {
    final rows = await _table(_exhibitionsTable)
        .select()
        .order('start_date', ascending: false);
    final list = (rows as List)
        .whereType<Map>()
        .map((r) => Exhibition.fromMap(Map<String, dynamic>.from(r)))
        .toList();
    _exhibitionsSharedStream?.push(list);
  }

  Stream<List<Exhibition>> streamExhibitionsForUser(String userId) {
    return streamExhibitions().map((all) {
      final list = all.where((e) => e.selectedUserIds.contains(userId)).toList();
      list.sort((a, b) => b.startDate.compareTo(a.startDate));
      return list;
    });
  }

  Future<void> saveExhibition({
    String? id,
    required String name,
    required DateTime startDate,
    required DateTime endDate,
    required String location,
    required List<Map<String, dynamic>> selectedUsers,
    double minCouponAmount = 10000.0,
    int couponSerialMin = 1,
    int couponSerialMax = 4000,
    int couponSerialDigits = 4,
  }) async {
    final user = FirebaseAuth.instance.currentUser;
    final cache = UserCacheService.instance;
    await cache.ensureLoaded();

    final usersToSave = selectedUsers
        .where((u) => u['__meta_ended__'] != true)
        .map((u) => Map<String, dynamic>.from(u))
        .toList();

    final userIds = usersToSave
        .map((u) => u['uid']?.toString() ?? '')
        .where((uid) => uid.isNotEmpty)
        .toList();

    if (id != null && id.isNotEmpty) {
      try {
        final existing = await _table(_exhibitionsTable)
            .select('selected_users')
            .eq('id', id)
            .maybeSingle();
        final rawExisting = existing?['selected_users'];
        if (rawExisting is List) {
          for (final item in rawExisting) {
            if (item is Map && item['__meta_ended__'] == true) {
              usersToSave.add(Map<String, dynamic>.from(item));
              break;
            }
          }
        }
      } catch (_) {}
    }

    final row = <String, dynamic>{
      'name': name.trim(),
      'start_date': _ts(startDate),
      'end_date': _ts(endDate),
      'location': location.trim(),
      'selected_user_ids': userIds,
      'selected_users': usersToSave,
      'min_coupon_amount': minCouponAmount > 0 ? minCouponAmount : 10000.0,
      'coupon_serial_min': couponSerialMin > 0 ? couponSerialMin : 1,
      'coupon_serial_max': couponSerialMax > 0 ? couponSerialMax : 4000,
      'coupon_serial_digits': couponSerialDigits >= 3 ? couponSerialDigits : 4,
    };

    if (id == null || id.isEmpty) {
      row['created_by'] = user?.uid ?? '';
      row['created_by_name'] =
          cache.username ?? user?.displayName ?? 'Admin';
      await _table(_exhibitionsTable).insert(row);
    } else {
      await _table(_exhibitionsTable).update(row).eq('id', id);
    }
  }

  Future<void> deleteExhibition(String exhibitionId) async {
    // Orders are removed automatically via ON DELETE CASCADE.
    await _table(_exhibitionsTable).delete().eq('id', exhibitionId);
  }

  // --- Orders Management ---

  Stream<List<ExpoOrder>> streamOrders({
    required String exhibitionId,
    String? status,
    String? userId,
  }) {
    final filterStatus =
        status != null && status.isNotEmpty && status != 'All';
    final filterUser = userId != null && userId.isNotEmpty;

    final shared = _ordersSharedStreams.putIfAbsent(
      exhibitionId,
      () => _SharedReplayStream<List<ExpoOrder>>(
        () => _db
            .schema(ExpoSupabaseConfig.schema)
            .from(_ordersTable)
            .stream(primaryKey: ['id'])
            .eq('exhibition_id', exhibitionId)
            .map((rows) {
          final orders = rows.map(ExpoOrder.fromMap).toList();
          orders.sort((a, b) => b.orderDate.compareTo(a.orderDate));
          return orders;
        }),
      ),
    );

    if (!filterStatus && !filterUser) {
      return shared.stream;
    }

    return shared.stream.map((orders) {
      return orders
          .where((o) => !filterStatus || o.status == status)
          .where((o) => !filterUser || o.createdUserId == userId)
          .toList();
    });
  }

  /// Inserts the order. The DB trigger `expo_orders_upsert_customer`
  /// automatically upserts the customer into `expo.customers`.
  Future<String> createOrder(ExpoOrder order) async {
    final row = order.toMap();
    final inserted =
        await _table(_ordersTable).insert(row).select('id').single();
    return (inserted['id'] ?? '').toString();
  }

  /// Searches customers of an exhibition by phone number (prefix match).
  /// Returns maps with camelCase keys used by the order form.
  Future<List<Map<String, dynamic>>> searchExpoCustomersByPhone({
    required String exhibitionName,
    required String phoneQuery,
    int limit = 8,
  }) async {
    final cleanQuery = phoneQuery.replaceAll(RegExp(r'\D'), '');
    final cleanExhibition = exhibitionName.trim();
    if (cleanQuery.length < 3 || cleanExhibition.isEmpty) return [];

    try {
      final rows = await _table(_customersTable)
          .select()
          .eq('exhibition_name', cleanExhibition)
          .like('phone', '$cleanQuery%')
          .order('last_updated', ascending: false)
          .limit(limit);

      return rows
          .map<Map<String, dynamic>>((r) => {
                'phone': r['phone'] ?? '',
                'shopName': r['shop_name'] ?? '',
                'customerName': r['customer_name'] ?? '',
                'place': r['place'] ?? '',
                'district': r['district'] ?? '',
                'state': r['state'] ?? '',
                'preferredBranch': r['preferred_branch'] ?? '',
                'preferredSalesman': r['preferred_salesman'] ?? '',
              })
          .toList();
    } catch (e) {
      debugPrint('Error searching expo customers: $e');
      return [];
    }
  }

  /// Returns the sum of `advance_amount` paid by a customer across Booking
  /// orders only (excludes Spot Delivery and Stall Delivery) in the given exhibition.
  Future<double> getCustomerTotalAdvance({
    required String exhibitionName,
    required String phone,
  }) async {
    final cleanPhone = phone.trim();
    if (cleanPhone.isEmpty) return 0.0;
    try {
      final rows = await _table(_ordersTable)
          .select('advance_amount')
          .eq('exhibition_name', exhibitionName)
          .eq('phone', cleanPhone)
          .eq('order_type', 'Booking');
      double total = 0.0;
      for (final row in (rows as List)) {
        total += _toDouble((row as Map)['advance_amount']);
      }
      return total;
    } catch (e) {
      debugPrint('Error fetching customer total advance: $e');
      return 0.0;
    }
  }

  Future<Map<String, String>> _currentVerifierInfo() async {
    final currentUser = FirebaseAuth.instance.currentUser;
    final cache = UserCacheService.instance;
    await cache.ensureLoaded();
    final uid = currentUser?.uid ?? '';
    final name = (cache.username != null && cache.username!.trim().isNotEmpty)
        ? cache.username!.trim()
        : (currentUser?.displayName ?? currentUser?.email ?? 'Accounts User');
    return {'uid': uid, 'name': name};
  }

  Future<void> updateOrderStatus(String orderId, String newStatus) async {
    final verifier = await _currentVerifierInfo();
    final now = _ts(DateTime.now());
    final payload = <String, dynamic>{
      'status': newStatus,
      'completed_at': newStatus == 'Completed' ? now : null,
      if (newStatus == 'Completed' && verifier['uid']!.isNotEmpty) ...{
        'verified_by_id': verifier['uid'],
        'verified_by_name': verifier['name'],
      },
      'claimed_by_id': null,
      'claimed_by_name': null,
      'claimed_at': null,
    };
    if (newStatus == 'Completed') {
      final existing = await getOrderById(orderId);
      if (existing != null) {
        if (existing.requiresCashVerification && !existing.cashVerified) {
          payload['cash_verified'] = true;
          payload['cash_verified_by_id'] = verifier['uid'];
          payload['cash_verified_by_name'] = verifier['name'];
          payload['cash_verified_at'] = now;
        }
        if (existing.requiresOnlineVerification && !existing.onlineVerified) {
          payload['online_verified'] = true;
          payload['online_verified_by_id'] = verifier['uid'];
          payload['online_verified_by_name'] = verifier['name'];
          payload['online_verified_at'] = now;
        }
      }
    }
    await _table(_ordersTable).update(payload).eq('id', orderId);
  }

  /// Bulk updates multiple orders to a new status (e.g. verifying selected cash orders).
  Future<void> updateMultipleOrdersStatus(List<String> orderIds, String newStatus) async {
    if (orderIds.isEmpty) return;
    final verifier = await _currentVerifierInfo();
    await _table(_ordersTable).update({
      'status': newStatus,
      'completed_at':
          newStatus == 'Completed' ? _ts(DateTime.now()) : null,
      if (newStatus == 'Completed' && verifier['uid']!.isNotEmpty) ...{
        'verified_by_id': verifier['uid'],
        'verified_by_name': verifier['name'],
      },
      'claimed_by_id': null,
      'claimed_by_name': null,
      'claimed_at': null,
    }).filter('id', 'in', orderIds);
  }

  /// Verifies only the cash portion of selected orders during batch cash collection.
  /// - Cash-only orders (or split orders whose online part is already verified) are
  ///   marked 'Completed'.
  /// - Split orders whose online part (UPI/Bank) is still unverified have `cash_verified`
  ///   set to true and remain in 'Pending Verification' until the online part is verified
  ///   in the detail view.
  Future<Map<String, int>> verifyBatchCashOrders(List<ExpoOrder> orders) async {
    if (orders.isEmpty) return {'completed': 0, 'partial': 0};
    final verifier = await _currentVerifierInfo();
    final now = _ts(DateTime.now());

    final completingIds = <String>[];
    final partialCashOnlyIds = <String>[];

    for (final o in orders) {
      if (!o.requiresOnlineVerification || o.onlineVerified) {
        completingIds.add(o.id);
      } else {
        partialCashOnlyIds.add(o.id);
      }
    }

    if (completingIds.isNotEmpty) {
      await _table(_ordersTable).update({
        'cash_verified': true,
        'cash_verified_by_id': verifier['uid'],
        'cash_verified_by_name': verifier['name'],
        'cash_verified_at': now,
        'status': 'Completed',
        'completed_at': now,
        'verified_by_id': verifier['uid'],
        'verified_by_name': verifier['name'],
        'claimed_by_id': null,
        'claimed_by_name': null,
        'claimed_at': null,
      }).filter('id', 'in', completingIds);
    }

    if (partialCashOnlyIds.isNotEmpty) {
      await _table(_ordersTable).update({
        'cash_verified': true,
        'cash_verified_by_id': verifier['uid'],
        'cash_verified_by_name': verifier['name'],
        'cash_verified_at': now,
        'claimed_by_id': null,
        'claimed_by_name': null,
        'claimed_at': null,
      }).filter('id', 'in', partialCashOnlyIds);
    }

    return {
      'completed': completingIds.length,
      'partial': partialCashOnlyIds.length,
    };
  }

  /// Verifies a specific payment part (Cash and/or Online) of an order.
  /// Marks the order 'Completed' only once both required parts are verified.
  Future<ExpoOrder> verifyOrderPart({
    required ExpoOrder order,
    required bool verifyCash,
    required bool verifyOnline,
  }) async {
    final verifier = await _currentVerifierInfo();
    final nowDate = DateTime.now();
    final now = _ts(nowDate);

    final payload = <String, dynamic>{
      'claimed_by_id': null,
      'claimed_by_name': null,
      'claimed_at': null,
    };

    if (verifyCash) {
      payload['cash_verified'] = true;
      payload['cash_verified_by_id'] = verifier['uid'];
      payload['cash_verified_by_name'] = verifier['name'];
      payload['cash_verified_at'] = now;
    }

    if (verifyOnline) {
      payload['online_verified'] = true;
      payload['online_verified_by_id'] = verifier['uid'];
      payload['online_verified_by_name'] = verifier['name'];
      payload['online_verified_at'] = now;
    }

    final willCashBeVerified = verifyCash || order.isCashPartVerified;
    final willOnlineBeVerified = verifyOnline || order.isOnlinePartVerified;
    final willComplete = willCashBeVerified && willOnlineBeVerified;

    if (willComplete) {
      payload['status'] = 'Completed';
      payload['completed_at'] = now;
      payload['verified_by_id'] = verifier['uid'];
      payload['verified_by_name'] = verifier['name'];
    }

    final updatedRow = await _table(_ordersTable)
        .update(payload)
        .eq('id', order.id)
        .select()
        .single();
    return ExpoOrder.fromMap(updatedRow);
  }

  /// Attempts to atomically claim an order for verification queue so two
  /// accounts users do not review or modify the same order simultaneously.
  Future<Map<String, dynamic>> claimOrderForVerification({
    required String orderId,
    required String userId,
    required String userName,
    int timeoutMinutes = 5,
  }) async {
    try {
      final res = await _db.schema(ExpoSupabaseConfig.schema).rpc(
        'claim_order_for_verification',
        params: {
          'p_order_id': orderId,
          'p_user_id': userId,
          'p_user_name': userName,
          'p_timeout_minutes': timeoutMinutes,
        },
      );
      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
      return {'success': true};
    } catch (e) {
      debugPrint('Error claiming order queue: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Releases the claim lock on an order so another accounts user can pick it up.
  Future<void> releaseOrderClaim({
    required String orderId,
    required String userId,
  }) async {
    try {
      await _db.schema(ExpoSupabaseConfig.schema).rpc(
        'release_order_claim',
        params: {
          'p_order_id': orderId,
          'p_user_id': userId,
        },
      );
    } catch (e) {
      debugPrint('Error releasing order claim: $e');
    }
  }

  /// Updates an existing unverified order in `expo.orders`.
  Future<void> updateOrder(String orderId, ExpoOrder order) async {
    final row = order.toMap();
    await _table(_ordersTable).update(row).eq('id', orderId);
  }

  /// Permanently deletes an order and any uploaded receipt/item/delivery images
  /// from Supabase Storage.
  Future<void> deleteOrder(ExpoOrder order) async {
    final urls = <String>{
      ...order.effectivePaymentProofUrls,
      ...order.effectivePickupPaymentProofUrls,
      if (order.deliveryPhotoUrl != null && order.deliveryPhotoUrl!.isNotEmpty)
        order.deliveryPhotoUrl!,
      for (final it in order.items)
        if (it.photoUrl != null && it.photoUrl!.isNotEmpty) it.photoUrl!,
    }.toList();

    for (final url in urls) {
      try {
        final uri = Uri.tryParse(url);
        if (uri == null) continue;
        final idx = uri.pathSegments.indexOf('public');
        if (idx >= 0 && idx + 2 < uri.pathSegments.length) {
          final bucket = uri.pathSegments[idx + 1];
          final objectPath = uri.pathSegments.sublist(idx + 2).join('/');
          await _db.storage.from(bucket).remove([objectPath]);
        }
      } catch (e) {
        debugPrint('Error deleting storage file for order ${order.id}: $e');
      }
    }

    await _table(_ordersTable).delete().eq('id', order.id);

    try {
      await reconcileExhibitionCoupons(order.exhibitionId);
    } catch (e) {
      debugPrint(
          'Error reconciling coupons after deleting order ${order.id}: $e');
    }
  }

  /// Updates customer details across one or more expo orders and syncs
  /// the corresponding `expo.customers` record.
  Future<void> updateCustomerDetailsForOrders(
    List<String> orderIds, {
    required String phone,
    required String shopName,
    required String customerName,
    required String place,
    required String district,
    required String state,
    String? preferredBranch,
    String? preferredSalesman,
    String? exhibitionId,
    String? oldPhone,
  }) async {
    if (orderIds.isEmpty) return;
    final cleanPhone = phone.trim();
    final orderPayload = <String, dynamic>{
      'phone': cleanPhone,
      'shop_name': shopName.trim(),
      'customer_name': customerName.trim(),
      'place': place.trim(),
      'district': district.trim(),
      'state': state.trim(),
      if (preferredBranch != null && preferredBranch.trim().isNotEmpty)
        'preferred_branch': preferredBranch.trim(),
      if (preferredSalesman != null && preferredSalesman.trim().isNotEmpty)
        'preferred_salesman': preferredSalesman.trim(),
    };
    await _table(_ordersTable).update(orderPayload).inFilter('id', orderIds);

    if (exhibitionId != null && exhibitionId.isNotEmpty) {
      try {
        final matchPhone =
            (oldPhone != null && oldPhone.trim().isNotEmpty)
                ? oldPhone.trim()
                : cleanPhone;
        final customerPayload = <String, dynamic>{
          'phone': cleanPhone,
          'shop_name': shopName.trim(),
          'customer_name': customerName.trim(),
          'place': place.trim(),
          'district': district.trim(),
          'state': state.trim(),
          if (preferredBranch != null && preferredBranch.trim().isNotEmpty)
            'preferred_branch': preferredBranch.trim(),
          if (preferredSalesman != null && preferredSalesman.trim().isNotEmpty)
            'preferred_salesman': preferredSalesman.trim(),
          'last_updated': _ts(DateTime.now()),
        };
        await _table(_customersTable)
            .update(customerPayload)
            .eq('exhibition_id', exhibitionId)
            .eq('phone', matchPhone);
      } catch (e) {
        debugPrint('Error syncing expo.customers on edit: $e');
      }
    }
  }

  /// Fetches a single order by ID, or null if not found.
  Future<ExpoOrder?> getOrderById(String orderId) async {
    try {
      final row =
          await _table(_ordersTable).select().eq('id', orderId).maybeSingle();
      return row != null ? ExpoOrder.fromMap(row) : null;
    } catch (e) {
      debugPrint('Error fetching order $orderId: $e');
      return null;
    }
  }

  /// Marks a stall delivery order as picked up by the customer at the stall,
  /// optionally recording remaining balance payment (and split/receipt details).
  Future<void> markStallDeliveryPickedUp(
    String orderId, {
    required double currentBalance,
    String? pickupPaymentMode,
    double pickupAmount = 0.0,
    double pickupDiscount = 0.0,
    double pickupCashAmount = 0.0,
    double pickupOnlineAmount = 0.0,
    String? pickupPaymentProofUrl,
    List<String>? pickupPaymentProofUrls,
    String? deliveryPhotoUrl,
    bool completeImmediately = true,
  }) async {
    final now = _ts(DateTime.now());
    final remaining = currentBalance - pickupAmount - pickupDiscount;
    final newBalance = remaining < 0.01 ? 0.0 : remaining;

    final Map<String, dynamic> payload = {
      'stall_pickup_status': 'Picked Up',
      'picked_up_at': now,
      'balance_amount': newBalance,
    };

    if (pickupDiscount > 0) {
      payload['discount_amount'] = pickupDiscount;
    }

    if (deliveryPhotoUrl != null && deliveryPhotoUrl.isNotEmpty) {
      payload['delivery_photo_url'] = deliveryPhotoUrl;
    }

    if (pickupAmount > 0 && pickupPaymentMode != null) {
      payload['pickup_payment_mode'] =
          ExpoOrder.normalizePaymentMode(pickupPaymentMode);
      payload['pickup_amount'] = pickupAmount;
      payload['pickup_cash_amount'] = pickupCashAmount;
      payload['pickup_online_amount'] = pickupOnlineAmount;
      final cleanUrls = <String>[
        ...?pickupPaymentProofUrls?.where((u) => u.trim().isNotEmpty),
        if (pickupPaymentProofUrl != null &&
            pickupPaymentProofUrl.trim().isNotEmpty &&
            !(pickupPaymentProofUrls ?? const [])
                .contains(pickupPaymentProofUrl))
          pickupPaymentProofUrl.trim(),
      ];
      if (cleanUrls.isNotEmpty) {
        payload['pickup_payment_proof_url'] = cleanUrls.first;
        payload['pickup_payment_proof_urls'] = cleanUrls;
      }
    }

    if (completeImmediately) {
      final verifier = await _currentVerifierInfo();
      payload['status'] = 'Completed';
      payload['completed_at'] = now;
      if (verifier['uid']!.isNotEmpty) {
        payload['verified_by_id'] = verifier['uid'];
        payload['verified_by_name'] = verifier['name'];
      }
      if (pickupCashAmount > 0) {
        payload['cash_verified'] = true;
        payload['cash_verified_by_id'] = verifier['uid'];
        payload['cash_verified_by_name'] = verifier['name'];
        payload['cash_verified_at'] = now;
      }
      if (pickupOnlineAmount > 0) {
        payload['online_verified'] = true;
        payload['online_verified_by_id'] = verifier['uid'];
        payload['online_verified_by_name'] = verifier['name'];
        payload['online_verified_at'] = now;
      }
      payload['claimed_by_id'] = null;
      payload['claimed_by_name'] = null;
      payload['claimed_at'] = null;
    } else {
      payload['status'] = 'Pending Verification';
      payload['completed_at'] = null;
      if (pickupCashAmount > 0) {
        payload['cash_verified'] = false;
        payload['cash_verified_by_id'] = null;
        payload['cash_verified_by_name'] = null;
        payload['cash_verified_at'] = null;
      }
      if (pickupOnlineAmount > 0) {
        payload['online_verified'] = false;
        payload['online_verified_by_id'] = null;
        payload['online_verified_by_name'] = null;
        payload['online_verified_at'] = null;
      }
      payload['claimed_by_id'] = null;
      payload['claimed_by_name'] = null;
      payload['claimed_at'] = null;
    }

    await _table(_ordersTable).update(payload).eq('id', orderId);
  }

  /// Manually converts an unpicked Stall Delivery order into a Booking order.
  Future<void> convertStallDeliveryToBooking(String orderId) async {
    await _table(_ordersTable).update({
      'order_type': 'Booking',
      'is_converted_to_booking': true,
      'stall_pickup_status': 'Converted to Booking',
    }).eq('id', orderId);
  }

  /// Automatically converts all unpicked Stall Delivery orders of an ended
  /// exhibition into Booking orders (once per ended exhibition per session).
  Future<int> autoConvertExpiredStallDeliveries(Exhibition exhibition) async {
    if (!exhibition.isEnded) return 0;
    if (_autoConvertedExhibitionIds.contains(exhibition.id)) return 0;

    _autoConvertedExhibitionIds.add(exhibition.id);
    try {
      final rows = await _table(_ordersTable)
          .update({
            'order_type': 'Booking',
            'is_converted_to_booking': true,
            'stall_pickup_status': 'Converted to Booking',
          })
          .eq('exhibition_id', exhibition.id)
          .eq('order_type', 'Stall Delivery')
          .or('stall_pickup_status.is.null,stall_pickup_status.neq.Picked Up')
          .select('id');
      return (rows as List).length;
    } catch (e) {
      _autoConvertedExhibitionIds.remove(exhibition.id);
      debugPrint('Error auto-converting expired stall deliveries: $e');
      return 0;
    }
  }

  Future<int> endExhibition(Exhibition exhibition) async {
    final convertedRows = await _table(_ordersTable)
        .update({
          'order_type': 'Booking',
          'is_converted_to_booking': true,
          'stall_pickup_status': 'Converted to Booking',
        })
        .eq('exhibition_id', exhibition.id)
        .eq('order_type', 'Stall Delivery')
        .or('stall_pickup_status.is.null,stall_pickup_status.neq.Picked Up')
        .select('id');

    final nowIso = _ts(DateTime.now());
    final cleanUsers = exhibition.selectedUsers
        .where((u) => u['__meta_ended__'] != true)
        .toList();
    final updatedUsers = <Map<String, dynamic>>[
      ...cleanUsers,
      {'__meta_ended__': true, 'ended_at': nowIso},
    ];

    try {
      await _table(_exhibitionsTable).update({
        'is_ended': true,
        'ended_at': nowIso,
        'selected_users': updatedUsers,
      }).eq('id', exhibition.id);
    } catch (_) {
      await _table(_exhibitionsTable).update({
        'selected_users': updatedUsers,
      }).eq('id', exhibition.id);
    }

    return (convertedRows as List).length;
  }

  Future<List<ExpoOrder>> fetchOrdersForExhibition(String exhibitionId) async {
    const int pageSize = 1000;
    final List<Map<String, dynamic>> allRows = [];
    int offset = 0;

    while (true) {
      final rows = await _table(_ordersTable)
          .select()
          .eq('exhibition_id', exhibitionId)
          .order('id', ascending: true)
          .range(offset, offset + pageSize - 1);
      final batch = (rows as List)
          .whereType<Map>()
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
      allRows.addAll(batch);
      if (batch.length < pageSize) break;
      offset += pageSize;
    }

    final orders = allRows.map<ExpoOrder>(ExpoOrder.fromMap).toList();
    orders.sort((a, b) {
      if (a.billNumber != null && b.billNumber != null) {
        return a.billNumber!.compareTo(b.billNumber!);
      }
      return a.orderDate.compareTo(b.orderDate);
    });
    return orders;
  }

  Future<void> updateOrderEntryDone(String orderId, bool entryDone) async {
    await _table(_ordersTable).update({
      'entry_done': entryDone,
    }).eq('id', orderId);
  }

  Future<void> updateOrderCouponTaken(String orderId, bool couponTaken) async {
    await _table(_ordersTable).update({
      'coupon_taken': couponTaken,
    }).eq('id', orderId);
  }

  /// Normalizes a customer phone number for consistent grouping and lookup.
  static String normalizeCustomerPhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 10) {
      return digits.substring(digits.length - 10);
    }
    return digits;
  }

  /// Derives the exhibition coupon grouping key for [order].
  static String customerKeyForOrder(ExpoOrder order) {
    final cleanPhone = normalizeCustomerPhone(order.phone);
    if (cleanPhone.isNotEmpty) return cleanPhone;
    return 'name:${order.customerName.trim().toLowerCase()}|${order.shopName.trim().toLowerCase()}';
  }

  Future<void> _syncOrderCouponTakenFlag({
    required String exhibitionId,
    required String customerKey,
    required bool couponTaken,
  }) async {
    final cleanKey = normalizeCustomerPhone(customerKey);
    if (cleanKey.isEmpty) return;
    try {
      final query = _table(_ordersTable)
          .update({'coupon_taken': couponTaken})
          .eq('exhibition_id', exhibitionId);
      if (cleanKey.length == 10) {
        await query.ilike('phone', '%$cleanKey');
      } else {
        await query.eq('phone', cleanKey);
      }
    } catch (e) {
      debugPrint('Error syncing coupon_taken on orders: $e');
    }
  }

  /// Reconciles `expo.customer_coupons` against active orders in [exhibitionId]
  /// so deleted or reduced orders release orphaned or excess coupon serials.
  Future<({
    Map<String, int> couponsTaken,
    Map<String, List<Map<String, dynamic>>> couponSerials,
    Map<String, List<Map<String, dynamic>>> addedBy,
  })> reconcileExhibitionCoupons(
    String exhibitionId, {
    List<ExpoOrder>? preloadedOrders,
    double? minCouponAmount,
  }) async {
    final orders =
        preloadedOrders ?? await fetchOrdersForExhibition(exhibitionId);

    double minAmt = minCouponAmount ?? 10000.0;
    if (minCouponAmount == null) {
      try {
        final exRow = await _table(_exhibitionsTable)
            .select('min_coupon_amount')
            .eq('id', exhibitionId)
            .maybeSingle();
        final fetchedMin = _toDouble(exRow?['min_coupon_amount']);
        if (fetchedMin > 0) minAmt = fetchedMin;
      } catch (e) {
        debugPrint('Error fetching min_coupon_amount for $exhibitionId: $e');
      }
    }

    final paidByKey = <String, double>{};
    for (final o in orders) {
      final key = customerKeyForOrder(o);
      paidByKey[key] = (paidByKey[key] ?? 0.0) + o.totalPaidAmount;
    }

    final eligibleByKey = <String, int>{};
    for (final entry in paidByKey.entries) {
      final paid = entry.value;
      eligibleByKey[entry.key] =
          (minAmt > 0 && paid >= minAmt) ? (paid ~/ minAmt) : 0;
    }

    final rows = await _table(_customerCouponsTable)
        .select('customer_phone, coupons_taken, coupon_serials, added_by')
        .eq('exhibition_id', exhibitionId);

    final couponsTaken = <String, int>{};
    final couponSerials = <String, List<Map<String, dynamic>>>{};
    final addedByMap = <String, List<Map<String, dynamic>>>{};

    for (final row in rows) {
      final phone = (row['customer_phone'] ?? '').toString();
      if (phone.isEmpty) continue;

      final eligible = eligibleByKey[phone] ?? 0;
      final taken = _toInt(row['coupons_taken']);
      final rawSerials = row['coupon_serials'];
      final serials = rawSerials is List
          ? rawSerials
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];
      final rawAddedBy = row['added_by'];
      final addedBy = rawAddedBy is List
          ? rawAddedBy
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
          : <Map<String, dynamic>>[];

      if (eligible <= 0) {
        await _table(_customerCouponsTable)
            .delete()
            .eq('exhibition_id', exhibitionId)
            .eq('customer_phone', phone);
        continue;
      }

      final newTaken = taken.clamp(0, eligible);
      final newSerials = serials.length > newTaken
          ? serials.take(newTaken).toList()
          : serials;
      final keptSerialSet = newSerials
          .map((e) => (e['serial'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .toSet();
      final newAddedBy = newTaken == 0
          ? <Map<String, dynamic>>[]
          : (addedBy.isEmpty
              ? addedBy
              : addedBy
                  .where((e) =>
                      keptSerialSet.isEmpty ||
                      keptSerialSet
                          .contains((e['serial'] ?? '').toString().trim()))
                  .toList());

      if (newTaken != taken ||
          newSerials.length != serials.length ||
          newAddedBy.length != addedBy.length) {
        await _table(_customerCouponsTable).update({
          'coupons_taken': newTaken,
          'coupon_serials': newSerials,
          if (addedBy.isNotEmpty) 'added_by': newAddedBy,
        }).eq('exhibition_id', exhibitionId).eq('customer_phone', phone);

        if (newTaken == 0) {
          await _syncOrderCouponTakenFlag(
            exhibitionId: exhibitionId,
            customerKey: phone,
            couponTaken: false,
          );
        }
      }

      couponsTaken[phone] = newTaken;
      couponSerials[phone] = newSerials;
      if (newAddedBy.isNotEmpty) {
        addedByMap[phone] = newAddedBy;
      }
    }

    return (
      couponsTaken: couponsTaken,
      couponSerials: couponSerials,
      addedBy: addedByMap,
    );
  }

  /// Fetches cumulative coupons taken per customer key for an exhibition.
  Future<Map<String, int>> fetchCustomerCouponsForExhibition(
      String exhibitionId) async {
    final rows = await _table(_customerCouponsTable)
        .select('customer_phone, coupons_taken')
        .eq('exhibition_id', exhibitionId);
    final result = <String, int>{};
    for (final row in rows) {
      final phone = (row['customer_phone'] ?? '').toString();
      if (phone.isEmpty) continue;
      result[phone] = _toInt(row['coupons_taken']);
    }
    return result;
  }

  /// Fetches coupon serial numbers per customer key for an exhibition.
  Future<Map<String, List<Map<String, dynamic>>>>
      fetchCustomerCouponSerialsForExhibition(String exhibitionId) async {
    final rows = await _table(_customerCouponsTable)
        .select('customer_phone, coupon_serials')
        .eq('exhibition_id', exhibitionId);
    final result = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      final phone = (row['customer_phone'] ?? '').toString();
      if (phone.isEmpty) continue;
      final raw = row['coupon_serials'];
      if (raw is List) {
        result[phone] = raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    }
    return result;
  }

  /// Upserts cumulative coupons taken for a customer in an exhibition.
  Future<void> upsertCustomerCouponsTaken({
    required String exhibitionId,
    required String customerPhone,
    required int couponsTaken,
    List<Map<String, dynamic>>? couponSerials,
    List<Map<String, dynamic>>? addedBy,
  }) async {
    final safeCount = couponsTaken < 0 ? 0 : couponsTaken;
    final payload = <String, dynamic>{
      'exhibition_id': exhibitionId,
      'customer_phone': customerPhone,
      'coupons_taken': safeCount,
    };
    if (couponSerials != null) {
      payload['coupon_serials'] = couponSerials;
    } else if (safeCount == 0) {
      payload['coupon_serials'] = const <Map<String, dynamic>>[];
    }
    if (addedBy != null) {
      payload['added_by'] = addedBy;
    }
    await _table(_customerCouponsTable).upsert(
      payload,
      onConflict: 'exhibition_id,customer_phone',
    );
    await _syncOrderCouponTakenFlag(
      exhibitionId: exhibitionId,
      customerKey: customerPhone,
      couponTaken: safeCount > 0,
    );
  }

  Stream<List<ExpoOrder>> streamAllOrders() {
    _allOrdersSharedStream ??= _SharedReplayStream<List<ExpoOrder>>(
      () => _db
          .schema(ExpoSupabaseConfig.schema)
          .from(_ordersTable)
          .stream(primaryKey: ['id'])
          .order('order_date', ascending: false)
          .map((rows) => rows.map(ExpoOrder.fromMap).toList()),
    );
    return _allOrdersSharedStream!.stream;
  }

  Future<void> assignOrdersToSalesman({
    required List<String> orderIds,
    required String salesmanName,
  }) async {
    if (orderIds.isEmpty) return;
    await _table(_ordersTable).update({
      'preferred_salesman': salesmanName,
    }).filter('id', 'in', orderIds);
  }

  Future<void> transferOrderBranch({
    required ExpoOrder order,
    required String targetBranch,
    required String transferredByName,
  }) async {
    final normalizedTarget = targetBranch.trim().toUpperCase();
    final entry = <String, dynamic>{
      'fromBranch': order.preferredBranch,
      'toBranch': normalizedTarget,
      'fromSalesman': order.preferredSalesman,
      'transferredBy': transferredByName,
      'transferredAt': _ts(DateTime.now()),
    };
    final updatedHistory = [...order.transferHistory, entry];
    await _table(_ordersTable).update({
      'preferred_branch': normalizedTarget,
      'preferred_salesman': 'N/A',
      'transfer_history': updatedHistory,
    }).eq('id', order.id);
  }

  Future<void> updateBranchDeliveryStatus({
    required ExpoOrder order,
    required bool delivered,
  }) async {
    final nowIso = _ts(DateTime.now());
    final statusStr = delivered ? 'Delivered' : 'Pending';
    final String? fallbackStallStatus = delivered
        ? 'Branch Delivered'
        : (order.isConvertedToBooking ? 'Converted to Booking' : null);
    final updatedItems = order.items
        .map((it) => it.copyWith(isDelivered: delivered))
        .toList();

    try {
      await _table(_ordersTable).update({
        'items': updatedItems.map((it) => it.toMap()).toList(),
        'branch_delivery_status': statusStr,
        'branch_delivered_at': delivered ? nowIso : null,
        'stall_pickup_status': fallbackStallStatus,
      }).eq('id', order.id);
    } catch (_) {
      await _table(_ordersTable).update({
        'stall_pickup_status': fallbackStallStatus,
      }).eq('id', order.id);
    }
  }

  Future<void> updateBranchItemDelivery({
    required ExpoOrder order,
    required List<ExpoOrderItem> updatedItems,
  }) async {
    final nowIso = _ts(DateTime.now());
    final allDelivered =
        updatedItems.isNotEmpty && updatedItems.every((it) => it.isDelivered);
    final anyDelivered = updatedItems.any((it) => it.isDelivered);
    final statusStr = allDelivered
        ? 'Delivered'
        : (anyDelivered ? 'Partial' : 'Pending');
    final String? fallbackStallStatus = allDelivered
        ? 'Branch Delivered'
        : (order.isConvertedToBooking ? 'Converted to Booking' : null);

    await _table(_ordersTable).update({
      'items': updatedItems.map((it) => it.toMap()).toList(),
      'branch_delivery_status': statusStr,
      'branch_delivered_at': allDelivered ? nowIso : null,
      'stall_pickup_status': fallbackStallStatus,
    }).eq('id', order.id);
  }

  Future<List<Map<String, dynamic>>> getBranchAssignableUsers(
      String branch) async {
    final allUsers = await UserCacheService.instance.getAllUsers();
    final targetBranch = branch.trim().toUpperCase();
    const allowedRoles = {
      'manager',
      'asst_manager',
      'asst manager',
      'assistant manager',
      'sales',
    };

    int roleRank(String role) {
      if (role == 'manager') return 0;
      if (role == 'asst_manager' ||
          role == 'asst manager' ||
          role == 'assistant manager') {
        return 1;
      }
      return 2;
    }

    final filtered = allUsers.where((u) {
      final uBranch = (u['branch'] ?? '').toString().trim().toUpperCase();
      final uRole = (u['role'] ?? '').toString().trim().toLowerCase();
      final uName = (u['username'] ?? '').toString().trim();
      return uBranch == targetBranch &&
          allowedRoles.contains(uRole) &&
          uName.isNotEmpty;
    }).toList();

    filtered.sort((a, b) {
      final rankA =
          roleRank((a['role'] ?? '').toString().trim().toLowerCase());
      final rankB =
          roleRank((b['role'] ?? '').toString().trim().toLowerCase());
      if (rankA != rankB) return rankA.compareTo(rankB);
      return (a['username'] ?? '')
          .toString()
          .toLowerCase()
          .compareTo((b['username'] ?? '').toString().toLowerCase());
    });

    return filtered;
  }

  // --- Helpers for User Selection & Salesmen Filtering ---

  /// Retrieves all cached users grouped by branch.
  Future<Map<String, List<Map<String, dynamic>>>> getUsersByBranch({
    bool forceRefresh = false,
  }) async {
    final allUsers =
        await UserCacheService.instance.getAllUsers(forceRefresh: forceRefresh);
    final Map<String, List<Map<String, dynamic>>> branchMap = {};

    for (final user in allUsers) {
      final branch =
          (user['branch'] ?? 'Unknown').toString().trim().toUpperCase();
      if (branch.isEmpty) continue;
      branchMap.putIfAbsent(branch, () => []).add(user);
    }

    for (final list in branchMap.values) {
      list.sort((a, b) => (a['username'] ?? '')
          .toString()
          .toLowerCase()
          .compareTo((b['username'] ?? '').toString().toLowerCase()));
    }

    return branchMap;
  }

  /// Retrieves list of salesmen for a particular branch with 'N/A' as first choice.
  Future<List<String>> getSalesmenNamesForBranch(String branch) async {
    final allUsers = await UserCacheService.instance.getAllUsers();
    final normalizedBranch = branch.trim().toUpperCase();

    final branchSalesmen = allUsers.where((u) {
      final uBranch = (u['branch'] ?? '').toString().trim().toUpperCase();
      return uBranch == normalizedBranch;
    }).map((u) {
      final name = (u['username'] ?? '').toString().trim();
      return name.isNotEmpty ? name : (u['email'] ?? '').toString().trim();
    }).where((name) => name.isNotEmpty).toSet().toList();

    branchSalesmen.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['N/A', ...branchSalesmen];
  }

  /// Uploads a file (photo or proof) to the appropriate Supabase Storage bucket
  /// (`expo-item-photos`, `expo-upi-proofs`, or `expo-bank-proofs`) and
  /// returns its public URL.
  Future<String> uploadFile(File file, {required String bucketName}) async {
    final fileName =
        '${DateTime.now().millisecondsSinceEpoch}_${file.path.split(Platform.pathSeparator).last}';
    final bucket = _db.storage.from(bucketName);

    await bucket.upload(
      fileName,
      file,
      fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false),
    );
    return bucket.getPublicUrl(fileName);
  }

  /// Fetches Item Name, GST, GST Type & Threshold rules by MTC code from
  /// the `expo.items` catalog table.
  Future<Map<String, dynamic>?> fetchItemDetailsByMtcCode(String mtcCode) async {
    final cleanCode = mtcCode.trim().toUpperCase();
    if (cleanCode.isEmpty) return null;

    try {
      Map<String, dynamic>? row = await _table(_itemsTable)
          .select(
              'mtc_code, item_name, gst, gst_type, gst_above_threshold, gst_threshold')
          .eq('mtc_code', cleanCode)
          .maybeSingle();

      if (row == null &&
          !cleanCode.startsWith('MTC') &&
          RegExp(r'^\d+$').hasMatch(cleanCode)) {
        row = await _table(_itemsTable)
            .select(
                'mtc_code, item_name, gst, gst_type, gst_above_threshold, gst_threshold')
            .eq('mtc_code', 'MTC$cleanCode')
            .maybeSingle();
      }

      if (row != null) {
        return {
          'mtcCode': row['mtc_code'] ?? cleanCode,
          'itemName': row['item_name'] ?? '',
          'gst': (row['gst'] as num?)?.toDouble() ?? 18.0,
          'gstType': (row['gst_type'] as num?)?.toInt() ?? 0,
          'gstAboveThreshold':
              (row['gst_above_threshold'] as num?)?.toDouble() ?? 0.0,
          'gstThreshold': (row['gst_threshold'] as num?)?.toDouble() ?? 0.0,
        };
      }
    } catch (e) {
      debugPrint('Error fetching expo.items: $e');
    }

    // API integration hook: external item API can be plugged in here.
    return null;
  }

  /// Returns the current total item count in `expo.items`.
  Future<int> fetchExpoItemsCount() async {
    return _table(_itemsTable).count(CountOption.exact);
  }

  /// Syncs converted catalog rows to `expo.items` in batches using `expo.sync_items_batch`,
  /// updating only rows whose synced fields differ and inserting new items.
  Future<ExpoItemsSyncResult> syncItemsCatalog(
    List<Map<String, dynamic>> convertedItems, {
    required String fileName,
    int skippedRows = 0,
    int duplicateCodes = 0,
    void Function(int processed, int total)? onProgress,
  }) async {
    const int batchSize = 800;
    final int total = convertedItems.length;
    int addedCount = 0;
    int editedCount = 0;
    int unchangedCount = 0;
    final List<ExpoItemSyncChange> addedItems = [];
    final List<ExpoItemSyncChange> editedItems = [];

    for (int offset = 0; offset < total; offset += batchSize) {
      final int end = (offset + batchSize < total) ? offset + batchSize : total;
      final chunk = convertedItems.sublist(offset, end);

      final res = await _db.schema(ExpoSupabaseConfig.schema).rpc(
        'sync_items_batch',
        params: {'p_items': chunk},
      );

      if (res is Map) {
        final map = Map<String, dynamic>.from(res);
        addedCount += _toInt(map['added_count']);
        editedCount += _toInt(map['edited_count']);
        unchangedCount += _toInt(map['unchanged_count']);

        final rawAdded = map['added_items'];
        if (rawAdded is List) {
          for (final item in rawAdded) {
            if (item is Map) {
              addedItems.add(ExpoItemSyncChange.fromMap(
                Map<String, dynamic>.from(item),
                isAdded: true,
              ));
            }
          }
        }

        final rawEdited = map['edited_items'];
        if (rawEdited is List) {
          for (final item in rawEdited) {
            if (item is Map) {
              editedItems.add(ExpoItemSyncChange.fromMap(
                Map<String, dynamic>.from(item),
                isAdded: false,
              ));
            }
          }
        }
      }

      onProgress?.call(end, total);
    }

    final currentUser = FirebaseAuth.instance.currentUser;
    String uploaderName = '';
    if (currentUser != null) {
      try {
        final cache = UserCacheService.instance;
        await cache.ensureLoaded();
        uploaderName = cache.username ?? currentUser.email ?? '';
      } catch (_) {}
    }

    // Store audit log (cap stored item snapshots at 500 per bucket to keep log lightweight)
    try {
      await _table(_itemUploadLogsTable).insert({
        'file_name': fileName,
        'total_rows': total,
        'added_count': addedCount,
        'edited_count': editedCount,
        'unchanged_count': unchangedCount,
        'added_items': addedItems.take(500).map((e) => e.toMap()).toList(),
        'edited_items': editedItems.take(500).map((e) => e.toMap()).toList(),
        'uploaded_by_id': currentUser?.uid ?? '',
        'uploaded_by_name': uploaderName,
      });
    } catch (e) {
      debugPrint('Failed to write expo.item_upload_logs: $e');
    }

    return ExpoItemsSyncResult(
      fileName: fileName,
      totalRows: total,
      addedCount: addedCount,
      editedCount: editedCount,
      unchangedCount: unchangedCount,
      skippedRows: skippedRows,
      duplicateCodes: duplicateCodes,
      addedItems: addedItems,
      editedItems: editedItems,
      createdAt: DateTime.now(),
      uploadedByName: uploaderName,
    );
  }

  /// Fetches recent Excel catalog upload summaries from `expo.item_upload_logs`.
  Future<List<ExpoItemsSyncResult>> fetchRecentItemUploadLogs({
    int limit = 10,
  }) async {
    try {
      final rows = await _table(_itemUploadLogsTable)
          .select()
          .order('created_at', ascending: false)
          .limit(limit);
      return (rows as List)
          .whereType<Map>()
          .map((e) => ExpoItemsSyncResult.fromLogMap(
                Map<String, dynamic>.from(e),
              ))
          .toList();
    } catch (e) {
      debugPrint('Failed to fetch expo.item_upload_logs: $e');
      return [];
    }
  }
}

/// Shares a single upstream Supabase Realtime stream across multiple listeners
/// with latest-value replay and a brief cancel grace period to prevent
/// `SocketJoinRateLimitReached` / `ChannelRateLimitReached` on widget rebuilds.
class _SharedReplayStream<T> {
  final Stream<T> Function() _factory;
  StreamSubscription<T>? _sub;
  Timer? _cancelTimer;
  T? _latest;
  bool _hasLatest = false;
  final Set<StreamController<T>> _listeners = {};

  _SharedReplayStream(this._factory);

  Stream<T> get stream {
    late StreamController<T> controller;
    controller = StreamController<T>(
      onListen: () {
        _cancelTimer?.cancel();
        _cancelTimer = null;
        _listeners.add(controller);
        if (_hasLatest) {
          controller.add(_latest as T);
        }
        _ensureSubscribed();
      },
      onCancel: () {
        _listeners.remove(controller);
        if (_listeners.isEmpty) {
          _cancelTimer?.cancel();
          _cancelTimer = Timer(const Duration(seconds: 5), () {
            if (_listeners.isEmpty) {
              _sub?.cancel();
              _sub = null;
            }
          });
        }
      },
    );
    return controller.stream;
  }

  void push(T data) {
    _latest = data;
    _hasLatest = true;
    for (final c in _listeners.toList()) {
      if (!c.isClosed) c.add(data);
    }
  }

  void _ensureSubscribed() {
    if (_sub != null) return;
    _sub = _factory().listen(
      (data) {
        _latest = data;
        _hasLatest = true;
        for (final c in _listeners.toList()) {
          if (!c.isClosed) c.add(data);
        }
      },
      onError: (Object err, StackTrace st) {
        for (final c in _listeners.toList()) {
          if (!c.isClosed) c.addError(err, st);
        }
        _sub?.cancel();
        _sub = null;
      },
    );
  }
}
