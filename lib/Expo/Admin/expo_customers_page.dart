import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../expo_service.dart';
import '../expo_states_districts_service.dart';

class ExpoCustomersPage extends StatefulWidget {
  const ExpoCustomersPage({super.key});

  @override
  State<ExpoCustomersPage> createState() => _ExpoCustomersPageState();
}

class _ExpoCustomerGroup {
  final String customerKey;
  final String phone;
  final String customerName;
  final String shopName;
  final String place;
  final String district;
  final String state;
  final List<ExpoOrder> orders;

  const _ExpoCustomerGroup({
    required this.customerKey,
    required this.phone,
    required this.customerName,
    required this.shopName,
    required this.place,
    required this.district,
    required this.state,
    required this.orders,
  });
}

class _ExpoCustomersPageState extends State<ExpoCustomersPage> {
  static const Color _primaryBlue = Color(0xFF005BAC);
  static const Color _primaryGreen = Color(0xFF00897B);

  final ExpoService _expoService = ExpoService.instance;
  final TextEditingController _searchController = TextEditingController();

  String? _selectedExhibitionId;
  String _searchQuery = '';
  bool _isLoading = false;
  bool _isDropdownOpen = false;
  String? _error;
  List<ExpoOrder> _orders = [];

  @override
  void initState() {
    super.initState();
    ExpoStatesDistrictsService.instance.init();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _customerKeyForOrder(ExpoOrder order) {
    final cleanPhone = ExpoService.normalizeCustomerPhone(order.phone);
    if (cleanPhone.isNotEmpty) return cleanPhone;
    return 'name:${order.customerName.trim().toLowerCase()}|${order.shopName.trim().toLowerCase()}';
  }

  Future<void> _loadOrders(String exhibitionId) async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final orders = await _expoService.fetchOrdersForExhibition(exhibitionId);
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  List<_ExpoCustomerGroup> _buildCustomerGroups() {
    final Map<String, List<ExpoOrder>> grouped = {};
    for (final order in _orders) {
      final key = _customerKeyForOrder(order);
      grouped.putIfAbsent(key, () => []).add(order);
    }

    final List<_ExpoCustomerGroup> result = [];
    for (final entry in grouped.entries) {
      final orders = entry.value;
      orders.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final latest = orders.first;

      result.add(_ExpoCustomerGroup(
        customerKey: entry.key,
        phone: latest.phone,
        customerName: latest.customerName,
        shopName: latest.shopName,
        place: latest.place,
        district: latest.district,
        state: latest.state,
        orders: orders,
      ));
    }

    result.sort((a, b) =>
        a.customerName.toLowerCase().compareTo(b.customerName.toLowerCase()));

    if (_searchQuery.trim().isEmpty) return result;
    final q = _searchQuery.trim().toLowerCase();
    final qDigits = q.replaceAll(RegExp(r'\D'), '');

    return result.where((g) {
      if (g.customerName.toLowerCase().contains(q)) return true;
      if (g.shopName.toLowerCase().contains(q)) return true;
      if (g.phone.toLowerCase().contains(q)) return true;
      if (qDigits.isNotEmpty &&
          g.phone.replaceAll(RegExp(r'\D'), '').contains(qDigits)) {
        return true;
      }
      if (g.place.toLowerCase().contains(q)) return true;
      return false;
    }).toList();
  }

  Future<void> _openEditCustomerSheet(_ExpoCustomerGroup group) async {
    final formKey = GlobalKey<FormState>();
    final phoneCtrl = TextEditingController(text: group.phone);
    final shopCtrl = TextEditingController(text: group.shopName);
    final nameCtrl = TextEditingController(text: group.customerName);
    final placeCtrl = TextEditingController(text: group.place);

    final statesList = ExpoStatesDistrictsService.instance.states;
    String selectedState = statesList.contains(group.state.trim())
        ? group.state.trim()
        : (statesList
                .where((s) =>
                    s.toLowerCase() == group.state.trim().toLowerCase())
                .firstOrNull ??
            '');
    List<String> districtsList = selectedState.isNotEmpty
        ? ExpoStatesDistrictsService.instance
            .getDistrictsForState(selectedState)
        : <String>[];
    String selectedDistrict = districtsList.contains(group.district.trim())
        ? group.district.trim()
        : (districtsList
                .where((d) =>
                    d.toLowerCase() == group.district.trim().toLowerCase())
                .firstOrNull ??
            '');
    bool isStateDropdownOpen = false;
    bool isDistrictDropdownOpen = false;
    bool isBranchDropdownOpen = false;
    bool isSalesmanDropdownOpen = false;
    bool isSaving = false;

    final firstOrder = group.orders.isNotEmpty ? group.orders.first : null;
    String selectedBranch =
        (firstOrder?.preferredBranch ?? '').trim() == 'N/A'
            ? ''
            : (firstOrder?.preferredBranch ?? '').trim();
    String selectedSalesman =
        (firstOrder?.preferredSalesman ?? '').trim() == 'N/A'
            ? ''
            : (firstOrder?.preferredSalesman ?? '').trim();

    final usersByBranch = await _expoService.getUsersByBranch();
    final branchesList = usersByBranch.keys.toList()..sort();
    List<String> salesmenForBranch = selectedBranch.isNotEmpty
        ? (usersByBranch[selectedBranch] ?? const [])
            .map((u) => (u['username'] ?? '').toString().trim())
            .where((u) => u.isNotEmpty)
            .toList()
        : <String>[];
    if (!mounted) return;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                child: SingleChildScrollView(
                  child: Form(
                    key: formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.grey.shade300,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: _primaryBlue.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.person_outline_rounded,
                                color: _primaryBlue,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Edit Customer Details',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF1A1A2E),
                                    ),
                                  ),
                                  Text(
                                    'Updates ${group.orders.length} order${group.orders.length > 1 ? 's' : ''} in this exhibition',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _buildField(
                          controller: phoneCtrl,
                          label: 'Phone Number',
                          icon: Icons.phone_rounded,
                          keyboardType: TextInputType.phone,
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9+\-\s]')),
                          ],
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Phone number is required';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildField(
                          controller: shopCtrl,
                          label: 'Shop Name',
                          icon: Icons.storefront_rounded,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Shop name is required';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildField(
                          controller: nameCtrl,
                          label: 'Customer Name',
                          icon: Icons.person_rounded,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Customer name is required';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        _buildField(
                          controller: placeCtrl,
                          label: 'Place',
                          icon: Icons.location_on_outlined,
                        ),
                        const SizedBox(height: 12),
                        _buildAnimatedDropdown(
                          label: 'State',
                          value: selectedState,
                          items: statesList,
                          icon: Icons.map_outlined,
                          isOpen: isStateDropdownOpen,
                          onToggle: () => setSheetState(() {
                            isStateDropdownOpen = !isStateDropdownOpen;
                            if (isStateDropdownOpen) {
                              isDistrictDropdownOpen = false;
                            }
                          }),
                          onSelected: (val) => setSheetState(() {
                            selectedState = val;
                            districtsList = ExpoStatesDistrictsService.instance
                                .getDistrictsForState(val);
                            if (!districtsList.contains(selectedDistrict)) {
                              selectedDistrict = '';
                            }
                            isStateDropdownOpen = false;
                          }),
                        ),
                        const SizedBox(height: 12),
                        _buildAnimatedDropdown(
                          label: 'District',
                          value: selectedDistrict,
                          items: districtsList,
                          icon: Icons.location_city_rounded,
                          isOpen: isDistrictDropdownOpen,
                          enabled: selectedState.isNotEmpty,
                          emptyHint: selectedState.isEmpty
                              ? 'Select State first'
                              : 'No districts available',
                          onToggle: () => setSheetState(() {
                            isDistrictDropdownOpen = !isDistrictDropdownOpen;
                            if (isDistrictDropdownOpen) {
                              isStateDropdownOpen = false;
                            }
                          }),
                          onSelected: (val) => setSheetState(() {
                            selectedDistrict = val;
                            isDistrictDropdownOpen = false;
                          }),
                        ),
                        const SizedBox(height: 12),
                        _buildAnimatedDropdown(
                          label: 'Preferred Branch',
                          value: selectedBranch,
                          icon: Icons.store_rounded,
                          items: branchesList,
                          isOpen: isBranchDropdownOpen,
                          onToggle: () => setSheetState(() {
                            isBranchDropdownOpen = !isBranchDropdownOpen;
                            if (isBranchDropdownOpen) {
                              isStateDropdownOpen = false;
                              isDistrictDropdownOpen = false;
                              isSalesmanDropdownOpen = false;
                            }
                          }),
                          onSelected: (val) => setSheetState(() {
                            selectedBranch = val;
                            isBranchDropdownOpen = false;
                            salesmenForBranch = (usersByBranch[val] ?? const [])
                                .map((u) =>
                                    (u['username'] ?? '').toString().trim())
                                .where((u) => u.isNotEmpty)
                                .toList();
                            if (!salesmenForBranch.contains(selectedSalesman)) {
                              selectedSalesman = '';
                            }
                          }),
                        ),
                        const SizedBox(height: 12),
                        _buildAnimatedDropdown(
                          label: 'Preferred Salesman',
                          value: selectedSalesman,
                          enabled: selectedBranch.isNotEmpty,
                          emptyHint: 'Select Branch first',
                          icon: Icons.person_pin_rounded,
                          items: salesmenForBranch,
                          isOpen: isSalesmanDropdownOpen,
                          onToggle: () => setSheetState(() {
                            isSalesmanDropdownOpen = !isSalesmanDropdownOpen;
                            if (isSalesmanDropdownOpen) {
                              isStateDropdownOpen = false;
                              isDistrictDropdownOpen = false;
                              isBranchDropdownOpen = false;
                            }
                          }),
                          onSelected: (val) => setSheetState(() {
                            selectedSalesman = val;
                            isSalesmanDropdownOpen = false;
                          }),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: ElevatedButton.icon(
                            onPressed: isSaving
                                ? null
                                : () async {
                                    if (!formKey.currentState!.validate()) {
                                      return;
                                    }
                                    setSheetState(() => isSaving = true);
                                    try {
                                      await _expoService
                                          .updateCustomerDetailsForOrders(
                                        group.orders.map((o) => o.id).toList(),
                                        phone: phoneCtrl.text,
                                        shopName: shopCtrl.text,
                                        customerName: nameCtrl.text,
                                        place: placeCtrl.text,
                                        district: selectedDistrict,
                                        state: selectedState,
                                        preferredBranch: selectedBranch,
                                        preferredSalesman: selectedSalesman,
                                        exhibitionId: _selectedExhibitionId,
                                        oldPhone: group.phone,
                                      );
                                      if (ctx.mounted) {
                                        Navigator.of(ctx).pop(true);
                                      }
                                    } catch (e) {
                                      setSheetState(() => isSaving = false);
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text('Failed to update: $e'),
                                            backgroundColor: Colors.redAccent,
                                          ),
                                        );
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _primaryGreen,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.save_rounded),
                            label: Text(
                              isSaving ? 'Saving...' : 'Save Changes',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    phoneCtrl.dispose();
    shopCtrl.dispose();
    nameCtrl.dispose();
    placeCtrl.dispose();

    if (saved == true && _selectedExhibitionId != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Customer details updated'),
            backgroundColor: _primaryGreen,
          ),
        );
      }
      await _loadOrders(_selectedExhibitionId!);
    }
  }

  Widget _buildAnimatedDropdown({
    required String label,
    required String value,
    required List<String> items,
    required IconData icon,
    required bool isOpen,
    required VoidCallback onToggle,
    required ValueChanged<String> onSelected,
    bool enabled = true,
    String? emptyHint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: enabled ? onToggle : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: enabled ? const Color(0xFFF5F8FC) : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isOpen ? _primaryBlue : Colors.grey.shade300,
                width: isOpen ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(icon,
                    color: enabled ? _primaryBlue : Colors.grey.shade400,
                    size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    value.isNotEmpty
                        ? value
                        : (emptyHint ?? 'Select $label'),
                    style: TextStyle(
                      fontSize: 15,
                      color: value.isNotEmpty
                          ? const Color(0xFF1A1A2E)
                          : Colors.grey.shade600,
                      fontWeight:
                          value.isNotEmpty ? FontWeight.w500 : FontWeight.w400,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                AnimatedRotation(
                  turns: isOpen ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: enabled ? _primaryBlue : Colors.grey.shade400,
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedCrossFade(
          firstChild: const SizedBox.shrink(),
          secondChild: Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 200),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: items.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      emptyHint ?? 'No $label options',
                      style: TextStyle(color: Colors.grey.shade600),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: items.length,
                    itemBuilder: (context, idx) {
                      final item = items[idx];
                      final isSelected = item == value;
                      return ListTile(
                        dense: true,
                        title: Text(
                          item,
                          style: TextStyle(
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w500,
                            color: isSelected
                                ? _primaryBlue
                                : const Color(0xFF1A1A2E),
                          ),
                        ),
                        trailing: isSelected
                            ? const Icon(Icons.check_rounded,
                                color: _primaryGreen, size: 18)
                            : null,
                        onTap: () => onSelected(item),
                      );
                    },
                  ),
          ),
          crossFadeState:
              isOpen ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          duration: const Duration(milliseconds: 200),
        ),
      ],
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, color: _primaryBlue, size: 20),
        filled: true,
        fillColor: const Color(0xFFF5F8FC),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _primaryBlue, width: 1.5),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = _buildCustomerGroups();

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
      appBar: AppBar(
        title: const Text(
          'Expo Customers',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: _primaryBlue,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          _buildExhibitionSelector(),
          if (_selectedExhibitionId != null) _buildSearchBar(),
          Expanded(
            child: _selectedExhibitionId == null
                ? Center(
                    child: Text(
                      'Select an exhibition to view customers',
                      style: TextStyle(
                        fontSize: 15,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  )
                : _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(color: _primaryBlue),
                      )
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Text(
                                'Error: $_error',
                                style: const TextStyle(color: Colors.redAccent),
                              ),
                            ),
                          )
                        : groups.isEmpty
                            ? Center(
                                child: Text(
                                  _searchQuery.isEmpty
                                      ? 'No customers found in this exhibition'
                                      : 'No customers match "$_searchQuery"',
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                              )
                            : RefreshIndicator(
                                color: _primaryBlue,
                                onRefresh: () =>
                                    _loadOrders(_selectedExhibitionId!),
                                child: ListView.separated(
                                  padding: const EdgeInsets.fromLTRB(
                                      16, 8, 16, 24),
                                  itemCount: groups.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (context, index) =>
                                      _buildCustomerCard(groups[index]),
                                ),
                              ),
          ),
        ],
      ),
    );
  }

  Widget _buildExhibitionSelector() {
    return StreamBuilder<List<Exhibition>>(
      stream: _expoService.streamExhibitions(),
      builder: (context, snapshot) {
        final exhibitions = snapshot.data ?? [];

        final selected = exhibitions
            .where((e) => e.id == _selectedExhibitionId)
            .firstOrNull;

        return Container(
          color: _primaryBlue,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Column(
            children: [
              InkWell(
                onTap: () =>
                    setState(() => _isDropdownOpen = !_isDropdownOpen),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.event_rounded,
                          color: _primaryBlue, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          selected?.name ?? 'Select Exhibition',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1A1A2E),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      AnimatedRotation(
                        turns: _isDropdownOpen ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: const Icon(Icons.keyboard_arrow_down_rounded,
                            color: _primaryBlue),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedCrossFade(
                firstChild: const SizedBox.shrink(),
                secondChild: Container(
                  margin: const EdgeInsets.only(top: 6),
                  constraints: const BoxConstraints(maxHeight: 220),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: exhibitions.length,
                    itemBuilder: (context, idx) {
                      final ex = exhibitions[idx];
                      final isSelected = ex.id == _selectedExhibitionId;
                      return ListTile(
                        dense: true,
                        title: Text(
                          ex.name,
                          style: TextStyle(
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w500,
                            color: isSelected
                                ? _primaryBlue
                                : const Color(0xFF1A1A2E),
                          ),
                        ),
                        trailing: isSelected
                            ? const Icon(Icons.check_rounded,
                                color: _primaryGreen, size: 18)
                            : null,
                        onTap: () {
                          setState(() {
                            _selectedExhibitionId = ex.id;
                            _isDropdownOpen = false;
                          });
                          _loadOrders(ex.id);
                        },
                      );
                    },
                  ),
                ),
                crossFadeState: _isDropdownOpen
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                duration: const Duration(milliseconds: 200),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: TextField(
        controller: _searchController,
        onChanged: (val) => setState(() => _searchQuery = val),
        decoration: InputDecoration(
          hintText: 'Search by phone number, name, or shop...',
          prefixIcon: const Icon(Icons.search_rounded, color: _primaryBlue),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _primaryBlue, width: 1.5),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildCustomerCard(_ExpoCustomerGroup group) {
    final locationParts = [group.place, group.district, group.state]
        .where((s) => s.trim().isNotEmpty)
        .join(', ');

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _primaryBlue.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.person_rounded,
              color: _primaryBlue,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.customerName.isNotEmpty
                      ? group.customerName
                      : 'Unnamed Customer',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1A1A2E),
                  ),
                ),
                if (group.shopName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    group.shopName,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade800,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.phone_rounded,
                        size: 14, color: _primaryGreen),
                    const SizedBox(width: 4),
                    Text(
                      group.phone.isNotEmpty ? group.phone : 'No phone',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: _primaryGreen,
                      ),
                    ),
                  ],
                ),
                if (locationParts.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.location_on_outlined,
                          size: 14, color: Colors.grey.shade600),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          locationParts,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () => _openEditCustomerSheet(group),
            style: OutlinedButton.styleFrom(
              foregroundColor: _primaryBlue,
              side: const BorderSide(color: _primaryBlue),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.edit_rounded, size: 15),
            label: const Text(
              'Edit',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
