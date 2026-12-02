import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'tile_viewer/make_call.dart';
import 'tile_viewer/check_call_log_helper.dart';
import 'tile_viewer/fetch_last_remarks.dart';
import 'tile_viewer/update_call_status_in_firestore.dart';
import 'tile_viewer/update_remarks_in_firestore.dart';
import 'tile_viewer/edit_customer_dialog.dart';
import 'tile_viewer/customer_header_card.dart';
import 'tile_viewer/customer_status_indicator.dart';
import 'tile_viewer/customer_details_section.dart';
import 'tile_viewer/customer_last_remarks_section.dart';
import 'tile_viewer/customer_remarks_section.dart';
import 'tile_viewer/add_to_leads_button.dart';

class SalesCustomerTileViewer extends StatefulWidget {
  final Map<String, dynamic> customer;
  final Future<void> Function(String remarks)? onStatusChanged;
  final String? docId;
  const SalesCustomerTileViewer(
      {super.key, required this.customer, this.onStatusChanged, this.docId});

  @override
  State<SalesCustomerTileViewer> createState() =>
      _SalesCustomerTileViewerState();
}

class _SalesCustomerTileViewerState extends State<SalesCustomerTileViewer>
    with WidgetsBindingObserver {
  late Map<String, dynamic> customer;
  bool called = false;
  TextEditingController remarksController = TextEditingController();
  String? _pendingCallNumber;
  DateTime? _callStartTime;
  bool _remarksSaved = false;
  bool _remarksEntered = false;
  bool _checkingCall = false;
  bool _isSavingRemarks = false;
  List<Map<String, String>> _pastRemarks = [];
  bool _loadingLastRemarks = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    customer = Map<String, dynamic>.from(widget.customer);
    called = customer['callMade'] == true;
    remarksController.text = customer['remarks'] ?? '';
    _remarksEntered = remarksController.text.trim().isNotEmpty;
    remarksController.addListener(_onRemarksTextChanged);
    _fetchLastRemarksData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      final anim = route?.animation;
      if (anim != null && !anim.isCompleted) {
        void listener(AnimationStatus status) {
          if (status == AnimationStatus.completed) {
            anim.removeStatusListener(listener);
            if (mounted) {
              _restorePendingCallState();
            }
          }
        }
        anim.addStatusListener(listener);
      } else {
        _restorePendingCallState();
      }
    });
  }

  void _onRemarksTextChanged() {
    final bool hasText = remarksController.text.trim().isNotEmpty;
    final bool prevEntered = _remarksEntered;
    if (_remarksSaved || hasText != prevEntered) {
      setState(() {
        _remarksSaved = false;
        _remarksEntered = hasText;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    remarksController.removeListener(_onRemarksTextChanged);
    remarksController.dispose();
    super.dispose();
  }

  Future<void> _fetchLastRemarksData() async {
    if (!mounted) return;
    setState(() {
      _loadingLastRemarks = true;
    });
    final results = await fetchLastRemarks(
      customer: customer,
      targetUserEmail: widget.docId,
    );
    if (mounted) {
      setState(() {
        _pastRemarks = results;
        _loadingLastRemarks = false;
      });
    }
  }

  Future<void> _restorePendingCallState() async {
    if (called) return;
    final prefs = await SharedPreferences.getInstance();
    final key = customerUniqueKey(customer);
    final savedNumber = prefs.getString('pending_call_number_$key');
    final savedTime = prefs.getInt('pending_call_time_$key');
    if (savedNumber != null &&
        savedNumber.isNotEmpty &&
        savedTime != null &&
        savedTime > 0) {
      _pendingCallNumber = savedNumber;
      _callStartTime = DateTime.fromMillisecondsSinceEpoch(savedTime);
      final detected = await _checkIfCallWasMade();
      if (!detected && mounted && !called) {
        await checkForAnyRecentCall(
          customer: customer,
          context: context,
          mounted: mounted,
          onCallDetected: _onCallDetectedFromLog,
        );
      }
    } else if (mounted && !called) {
      // Even without a saved pending call state (e.g. if killed by MIUI/HyperOS or dialed earlier today),
      // check if a valid outgoing call (>15s) to this customer was already made today.
      await checkForAnyRecentCall(
        customer: customer,
        context: context,
        mounted: mounted,
        onCallDetected: _onCallDetectedFromLog,
      );
    }
  }

  Future<void> _onCallDetectedFromLog() async {
    if (mounted) {
      setState(() {
        called = true;
      });
    } else {
      called = true;
    }
    customer['callMade'] = true;
    widget.customer['callMade'] = true;
    _pendingCallNumber = null;
    _callStartTime = null;

    // Always trigger direct targeted status update
    if (mounted) {
      updateCallStatusInFirestore(
        customer: customer,
        context: context,
        mounted: mounted,
        docId: widget.docId,
      );
    }

    if (widget.onStatusChanged != null) {
      await widget.onStatusChanged!(remarksController.text.trim());
    }

    if (mounted) {
      Future.delayed(const Duration(milliseconds: 300), () {
        try {
          if (mounted) {
            Scrollable.ensureVisible(
              context,
              alignment: 1.0,
              duration: const Duration(milliseconds: 500),
            );
          }
        } catch (_) {}
      });
    }
  }

  Future<bool> _checkIfCallWasMade() async {
    if (!mounted) return false;
    if (_pendingCallNumber == null || _callStartTime == null) return false;
    if (_checkingCall) return false;
    _checkingCall = true;
    try {
      return await checkIfCallWasMade(
        customer: customer,
        pendingCallNumber: _pendingCallNumber,
        callStartTime: _callStartTime,
        context: context,
        mounted: mounted,
        onCallDetected: _onCallDetectedFromLog,
      );
    } finally {
      _checkingCall = false;
    }
  }

  Future<void> _reloadCallStatus() async {
    await reloadCallStatus(
      customer: customer,
      called: called,
      context: context,
      mounted: mounted,
      onCallDetected: _onCallDetectedFromLog,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !called) {
      // On Redmi/Xiaomi (MIUI/HyperOS) and Nothing OS, the system dialer often writes the
      // CallLog entry 1-5 seconds AFTER the user returns to the app. Retry progressively.
      Future<void> attemptDetection() async {
        if (!mounted || called) return;
        if (_pendingCallNumber != null) {
          await _checkIfCallWasMade();
        }
        if (mounted && !called) {
          await checkForAnyRecentCall(
            customer: customer,
            context: context,
            mounted: mounted,
            onCallDetected: _onCallDetectedFromLog,
          );
        }
      }

      attemptDetection().then((_) {
        for (final delaySec in const [1, 3, 6]) {
          if (!called && mounted) {
            Future.delayed(Duration(seconds: delaySec), () {
              if (mounted && !called) {
                attemptDetection();
              }
            });
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color blue = const Color(0xFF005BAC);
    final Color green = const Color.fromARGB(255, 108, 186, 13);
    final primaryColor = called ? green : blue;
    final swappedColor = called ? green : blue;

    String? contact1 = customer['contact1'] ?? customer['contact'];
    String? contact2 = customer['contact2'];
    String? customerName = customer['name'];
    String? address = customer['address'];
    List<MapEntry<String, dynamic>> fields = [];

    if (contact1 != null && contact1.isNotEmpty) {
      fields.add(MapEntry('contact_no_1', contact1));
    }
    if (contact2 != null && contact2.isNotEmpty) {
      fields.add(MapEntry('contact_no_2', contact2));
    }
    if (address != null && address.isNotEmpty) {
      fields.add(MapEntry('address', address));
    }

    const ignoredKeys = {
      'slno',
      'remarks',
      'callMade',
      'callDate',
      'contact',
      'contact1',
      'contact2',
      'address',
      'lastCalledNumber',
      'lastRemarks',
      'pendingDeletion',
      'pendingEditing',
      'isEdited',
      'editApproved',
      'pendingEditData',
      'name',
    };

    customer.forEach((key, value) {
      if (ignoredKeys.contains(key) || ignoredKeys.contains(key.toLowerCase())) {
        return;
      }
      fields.add(MapEntry(key, value));
    });

    bool remarksEntered = remarksController.text.trim().isNotEmpty;

    return PopScope(
      canPop: !(called && remarksController.text.trim().isEmpty),
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop && called && remarksController.text.trim().isEmpty) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
                content: Text('Please enter remarks before leaving.'),
                backgroundColor: Colors.red),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          elevation: 0,
          title: const Text('Customer Details',
              style:
                  TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          backgroundColor: primaryColor,
          iconTheme: const IconThemeData(color: Colors.white),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Reload Call Status',
              onPressed: _reloadCallStatus,
            ),
            IconButton(
              icon: Icon(
                Icons.edit,
                color: (customer['pendingEditing'] == true ||
                        customer['pendingDeletion'] == true)
                    ? Colors.white38
                    : Colors.white,
              ),
              tooltip: (customer['pendingEditing'] == true ||
                      customer['pendingDeletion'] == true)
                  ? 'Approval pending'
                  : 'Edit Customer',
              onPressed: () {
                if (customer['pendingEditing'] == true ||
                    customer['pendingDeletion'] == true) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(
                      content: Text(
                          'This customer is already pending approval and cannot be edited.'),
                      backgroundColor: Colors.orange,
                    ),
                  );
                  return;
                }
                editCustomerDialog(
                  context: context,
                  customer: customer,
                  widgetCustomer: widget.customer,
                  docId: widget.docId,
                  onUpdated: (updatedFields) {
                    setState(() {
                      customer.addAll(updatedFields);
                    });
                  },
                );
              },
            ),
          ],
        ),
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CustomerHeaderCard(
                customerName: customerName,
                contact1: contact1,
                contact2: contact2,
                called: called,
                primaryColor: primaryColor,
                isCallDisabled: customer['pendingEditing'] == true ||
                    customer['pendingDeletion'] == true,
                onCallPressed: () {
                  if (customer['pendingEditing'] == true ||
                      customer['pendingDeletion'] == true) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text(
                            'Calling is disabled while customer is pending approval.'),
                        backgroundColor: Colors.orange,
                      ),
                    );
                    return;
                  }
                  makeCall(
                    context,
                    customer,
                    contact1 ?? '',
                    contact2,
                    (numberToCall, startTime) {
                      if (!mounted) return;
                      setState(() {
                        _pendingCallNumber = numberToCall;
                        _callStartTime = startTime;
                        customer['lastCalledNumber'] = numberToCall;
                      });
                    },
                  );
                },
              ),
              CustomerStatusIndicator(
                called: called,
                swappedColor: swappedColor,
              ),
              CustomerDetailsSection(
                fields: fields,
              ),
              CustomerLastRemarksSection(
                loadingLastRemarks: _loadingLastRemarks,
                pastRemarks: _pastRemarks,
              ),
              CustomerRemarksSection(
                remarksController: remarksController,
                called: called,
                remarksEntered: remarksEntered,
                primaryColor: primaryColor,
                isSaving: _isSavingRemarks,
                onSavePressed: (called && remarksEntered && !_isSavingRemarks)
                    ? () async {
                        final remarks = remarksController.text.trim();
                        if (customer.isNotEmpty) {
                          setState(() => _isSavingRemarks = true);
                          try {
                            customer['remarks'] = remarks;
                            widget.customer['remarks'] = remarks;
                            if (called) {
                              customer['callMade'] = true;
                              widget.customer['callMade'] = true;
                            }

                            // 1. Direct targeted Firestore update to guarantee remarks are written immediately
                            await updateRemarksInFirestore(
                              customer: customer,
                              remarks: remarks,
                              context: context,
                              mounted: mounted,
                              docId: widget.docId,
                            );

                            // 2. Notify parent listener (e.g. customer_list_target or customer_calling_remarks_pending)
                            if (widget.onStatusChanged != null) {
                              await widget.onStatusChanged!(remarks);
                            }
                            if (mounted) {
                              setState(() {
                                _remarksSaved = true;
                              });
                              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                const SnackBar(
                                    content: Text('Remarks saved.'),
                                    backgroundColor: Colors.green),
                              );
                            }
                          } finally {
                            if (mounted) {
                              setState(() => _isSavingRemarks = false);
                            }
                          }
                        }
                      }
                    : null,
              ),
              AddToLeadsButton(
                customer: customer,
                called: called,
                remarksEntered: remarksEntered,
                remarksSaved: _remarksSaved,
                primaryColor: primaryColor,
                onLeadAdded: () async {
                  if (widget.onStatusChanged != null) {
                    await widget.onStatusChanged!(remarksController.text.trim());
                  }
                },
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
