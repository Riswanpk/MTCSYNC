import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'expo_draft_service.dart';
import 'expo_service.dart';
import 'expo_supabase_config.dart';

class PendingExpoOrder {
  final String queueId;
  final String? draftId;
  final Map<String, dynamic> orderMap;
  final List<String> paymentProofPaths;
  final List<String?> itemPhotoPaths;
  final String paymentMode;
  final DateTime queuedAt;
  final int retryCount;
  final String? lastError;

  const PendingExpoOrder({
    required this.queueId,
    this.draftId,
    required this.orderMap,
    required this.paymentProofPaths,
    required this.itemPhotoPaths,
    required this.paymentMode,
    required this.queuedAt,
    this.retryCount = 0,
    this.lastError,
  });

  PendingExpoOrder copyWith({
    int? retryCount,
    String? lastError,
  }) {
    return PendingExpoOrder(
      queueId: queueId,
      draftId: draftId,
      orderMap: orderMap,
      paymentProofPaths: paymentProofPaths,
      itemPhotoPaths: itemPhotoPaths,
      paymentMode: paymentMode,
      queuedAt: queuedAt,
      retryCount: retryCount ?? this.retryCount,
      lastError: lastError ?? this.lastError,
    );
  }

  Map<String, dynamic> toMap() => {
        'queueId': queueId,
        'draftId': draftId,
        'orderMap': orderMap,
        'paymentProofPaths': paymentProofPaths,
        'itemPhotoPaths': itemPhotoPaths,
        'paymentMode': paymentMode,
        'queuedAt': queuedAt.toIso8601String(),
        'retryCount': retryCount,
        'lastError': lastError,
      };

  factory PendingExpoOrder.fromMap(Map<String, dynamic> m) {
    return PendingExpoOrder(
      queueId: (m['queueId'] ?? '').toString(),
      draftId: m['draftId']?.toString(),
      orderMap: Map<String, dynamic>.from(m['orderMap'] as Map),
      paymentProofPaths: ((m['paymentProofPaths'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      itemPhotoPaths: ((m['itemPhotoPaths'] as List?) ?? const [])
          .map((e) => e?.toString())
          .toList(),
      paymentMode: (m['paymentMode'] ?? 'Cash').toString(),
      queuedAt: DateTime.tryParse((m['queuedAt'] ?? '').toString()) ??
          DateTime.now(),
      retryCount: (m['retryCount'] as num?)?.toInt() ?? 0,
      lastError: m['lastError']?.toString(),
    );
  }
}

/// Persists failed/offline Expo order submissions locally and automatically
/// retries uploading receipts/photos and submitting to Supabase.
class ExpoPendingOrderQueue {
  ExpoPendingOrderQueue._();
  static final ExpoPendingOrderQueue instance = ExpoPendingOrderQueue._();

  static const String _storageKey = 'expo_pending_orders_queue_v1';

  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _retryTimer;
  bool _isProcessing = false;
  bool _started = false;

  Future<List<PendingExpoOrder>> loadQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      pendingCount.value = 0;
      return [];
    }
    try {
      final decoded = jsonDecode(raw) as List;
      final list = decoded
          .whereType<Map>()
          .map((e) => PendingExpoOrder.fromMap(Map<String, dynamic>.from(e)))
          .toList();
      pendingCount.value = list.length;
      return list;
    } catch (e) {
      debugPrint('Error reading ExpoPendingOrderQueue: $e');
      return [];
    }
  }

  Future<void> _saveQueue(List<PendingExpoOrder> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(list.map((e) => e.toMap()).toList()),
    );
    pendingCount.value = list.length;
  }

  Future<void> enqueue(PendingExpoOrder item) async {
    final list = await loadQueue();
    list.add(item);
    await _saveQueue(list);
    startAutoRetry();
  }

  void startAutoRetry() {
    if (_started) {
      unawaited(processQueue());
      return;
    }
    _started = true;
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final hasNet = results.any((r) => r != ConnectivityResult.none);
      if (hasNet) {
        unawaited(processQueue());
      }
    });
    _retryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (pendingCount.value > 0) {
        unawaited(processQueue());
      }
    });
    unawaited(processQueue());
  }

  void dispose() {
    _connSub?.cancel();
    _connSub = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _started = false;
  }

  Future<void> processQueue() async {
    if (_isProcessing) return;
    _isProcessing = true;
    try {
      var list = await loadQueue();
      if (list.isEmpty) return;

      final remaining = <PendingExpoOrder>[];
      for (final entry in list) {
        try {
          await _submitQueuedOrder(entry);
          if (entry.draftId != null && entry.draftId!.isNotEmpty) {
            await ExpoDraftService.instance.deleteDraft(entry.draftId!);
          }
        } catch (e) {
          debugPrint(
              'Auto-retry failed for queued order ${entry.queueId}: $e');
          remaining.add(entry.copyWith(
            retryCount: entry.retryCount + 1,
            lastError: e.toString(),
          ));
        }
      }
      await _saveQueue(remaining);
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _submitQueuedOrder(PendingExpoOrder entry) async {
    final order = ExpoOrder.fromMap(entry.orderMap);

    // 1. Upload any pending local receipt files
    final List<String> uploadedProofUrls = [];
    if (entry.paymentProofPaths.isNotEmpty &&
        ExpoOrder.modeRequiresReceipt(entry.paymentMode)) {
      final bucket = ExpoOrder.modeUsesUpiBucket(entry.paymentMode)
          ? ExpoSupabaseConfig.bucketUpiProofs
          : ExpoSupabaseConfig.bucketBankProofs;
      for (final p in entry.paymentProofPaths) {
        final f = File(p);
        if (f.existsSync()) {
          final url = await ExpoService.instance.uploadFile(f, bucketName: bucket);
          uploadedProofUrls.add(url);
        }
      }
    }

    final allProofUrls = <String>[
      ...order.effectivePaymentProofUrls,
      ...uploadedProofUrls,
    ];

    // 2. Upload any pending local item photos
    final updatedItems = <ExpoOrderItem>[];
    for (int i = 0; i < order.items.length; i++) {
      final it = order.items[i];
      String? photoUrl = it.photoUrl;
      if (i < entry.itemPhotoPaths.length && entry.itemPhotoPaths[i] != null) {
        final f = File(entry.itemPhotoPaths[i]!);
        if (f.existsSync()) {
          photoUrl = await ExpoService.instance.uploadFile(
            f,
            bucketName: ExpoSupabaseConfig.bucketItemPhotos,
          );
        }
      }
      updatedItems.add(ExpoOrderItem(
        mtcCode: it.mtcCode,
        itemName: it.itemName,
        description: it.description,
        qty: it.qty,
        rate: it.rate,
        gst: it.gst,
        gstType: it.gstType,
        total: it.total,
        photoUrl: photoUrl,
      ));
    }

    final finalOrder = order.copyWith(
      items: updatedItems,
      paymentProofUrl: allProofUrls.isNotEmpty ? allProofUrls.first : null,
      paymentProofUrls: allProofUrls,
    );

    await ExpoService.instance.createOrder(finalOrder);
  }
}
