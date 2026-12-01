import 'dart:convert';
import 'dart:io';

import 'package:excel/excel.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;

import '../expo_service.dart';

const Color _primaryBlue = Color(0xFF005BAC);
const Color _primaryGreen = Color(0xFF2E7D32);
const Color _accentGreen = Color(0xFF8CC63F);

class _ParsedItemsPayload {
  final String detectedFormat;
  final List<Map<String, dynamic>> items;
  final int skippedRows;
  final int duplicateCodes;

  const _ParsedItemsPayload({
    required this.detectedFormat,
    required this.items,
    required this.skippedRows,
    required this.duplicateCodes,
  });
}

String _normalizeHeader(String raw) {
  return raw
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_\-\.]+'), '')
      .trim();
}

String _excelCellToString(CellValue? value) {
  if (value == null) return '';
  if (value is DoubleCellValue) {
    return value.value % 1 == 0
        ? value.value.toInt().toString()
        : value.value.toString();
  }
  if (value is BoolCellValue) {
    return value.value ? '1' : '0';
  }
  return value.toString().trim();
}

List<List<String>> _parseCsvRows(String input) {
  final List<List<String>> rows = [];
  List<String> currentRow = [];
  final StringBuffer field = StringBuffer();
  bool inQuotes = false;

  for (int i = 0; i < input.length; i++) {
    final String ch = input[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < input.length && input[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
    } else {
      if (ch == '"') {
        inQuotes = true;
      } else if (ch == ',') {
        currentRow.add(field.toString());
        field.clear();
      } else if (ch == '\r') {
        if (i + 1 < input.length && input[i + 1] == '\n') i++;
        currentRow.add(field.toString());
        field.clear();
        rows.add(currentRow);
        currentRow = [];
      } else if (ch == '\n') {
        currentRow.add(field.toString());
        field.clear();
        rows.add(currentRow);
        currentRow = [];
      } else {
        field.write(ch);
      }
    }
  }

  if (field.isNotEmpty || currentRow.isNotEmpty) {
    currentRow.add(field.toString());
    rows.add(currentRow);
  }
  return rows;
}

int? _findColumn(Map<String, int> headers, List<String> candidates) {
  for (final c in candidates) {
    if (headers.containsKey(c)) return headers[c];
  }
  return null;
}

int _parseGstType(String raw) {
  final clean = raw.trim().toLowerCase();
  if (clean == '1' ||
      clean == '1.0' ||
      clean == 'include' ||
      clean == 'included' ||
      clean == 'inc' ||
      clean == 'true') {
    return 1;
  }
  final asDouble = double.tryParse(clean);
  if (asDouble != null && asDouble.round() == 1) return 1;
  return 0;
}

bool _isSchedule7(String rawSchedule) {
  final trimmed = rawSchedule.trim().toUpperCase();
  if (trimmed.isEmpty) return false;
  final asNum = double.tryParse(trimmed);
  if (asNum != null && asNum.round() == 7) return true;
  return trimmed.contains('SCHEDULE - II') ||
      trimmed.contains('SCHEDULE II') ||
      trimmed.contains('READYMADE');
}

/// Top-level isolate worker to parse and convert `.xlsx` or `.csv` catalog files
/// into the `expo.items` table structure without blocking the UI thread.
_ParsedItemsPayload _parseCatalogFileInIsolate(Map<String, dynamic> args) {
  final Uint8List bytes = args['bytes'] as Uint8List;
  final String ext = (args['ext'] as String).toLowerCase();

  final List<List<String>> rawTable = [];
  if (ext == 'csv') {
    final content = utf8.decode(bytes, allowMalformed: true);
    rawTable.addAll(_parseCsvRows(content));
  } else {
    final excel = Excel.decodeBytes(bytes);
    if (excel.tables.isEmpty) {
      throw Exception('No worksheets found in the selected Excel file.');
    }
    Sheet? targetSheet;
    for (final s in excel.tables.values) {
      if (s.maxRows > 1) {
        targetSheet = s;
        break;
      }
    }
    targetSheet ??= excel.tables.values.first;
    for (final row in targetSheet.rows) {
      rawTable.add(row.map((c) => _excelCellToString(c?.value)).toList());
    }
  }

  if (rawTable.length < 2) {
    throw Exception('The uploaded file does not contain any item rows.');
  }

  // Locate header row (handles leading blank rows if any)
  int headerRowIdx = -1;
  final Map<String, int> headerMap = {};
  for (int r = 0; r < rawTable.length && r < 10; r++) {
    final row = rawTable[r];
    final candidateMap = <String, int>{};
    for (int c = 0; c < row.length; c++) {
      final norm = _normalizeHeader(row[c]);
      if (norm.isNotEmpty) {
        candidateMap.putIfAbsent(norm, () => c);
      }
    }
    final hasCode = _findColumn(candidateMap, const [
          'itemcode',
          'mtccode',
          'code',
          'itemcd',
        ]) !=
        null;
    final hasName = _findColumn(candidateMap, const [
          'itemname',
          'name',
          'description',
          'itemdesc',
        ]) !=
        null;
    if (hasCode && hasName) {
      headerRowIdx = r;
      headerMap.addAll(candidateMap);
      break;
    }
  }

  if (headerRowIdx < 0) {
    throw Exception(
      'Required columns not found. Expected ITEMCODE & ITEMNAME (or mtc_code & item_name).',
    );
  }

  final int codeCol = _findColumn(headerMap, const [
    'itemcode',
    'mtccode',
    'code',
    'itemcd',
  ])!;
  final int nameCol = _findColumn(headerMap, const [
    'itemname',
    'name',
    'description',
    'itemdesc',
  ])!;
  final int? gstCol = _findColumn(headerMap, const [
    'igst',
    'gst',
    'gstpercent',
    'gstpercentage',
    'tax',
  ]);
  final int? gstTypeCol = _findColumn(headerMap, const [
    'gsttype',
    'taxtype',
  ]);
  final int? scheduleCol = _findColumn(headerMap, const [
    'gstschedule',
    'schedule',
  ]);
  final int? aboveThreshCol = _findColumn(headerMap, const [
    'gstabovethreshold',
  ]);
  final int? threshCol = _findColumn(headerMap, const [
    'gstthreshold',
  ]);

  final bool isErpScheduleFormat =
      scheduleCol != null && aboveThreshCol == null && threshCol == null;

  final String detectedFormat = isErpScheduleFormat
      ? 'ERP Stock Excel (ITEMCODE / ITEMNAME / IGST / GSTTYPE / GSTSCHEDULE)'
      : 'Expo Items Table Format';

  String readCell(List<String> row, int? col) {
    if (col == null || col >= row.length) return '';
    return row[col].trim();
  }

  final Map<String, Map<String, dynamic>> deduplicated = {};
  int skippedRows = 0;
  int duplicateCodes = 0;

  for (int r = headerRowIdx + 1; r < rawTable.length; r++) {
    final row = rawTable[r];
    if (row.every((cell) => cell.trim().isEmpty)) continue;

    final String code = readCell(row, codeCol).toUpperCase();
    final String name = readCell(row, nameCol);
    if (code.isEmpty || name.isEmpty) {
      skippedRows++;
      continue;
    }

    final String gstRaw = readCell(row, gstCol);
    final double gst =
        gstRaw.isEmpty ? 18.0 : (double.tryParse(gstRaw) ?? 18.0);
    final int gstType =
        gstTypeCol != null ? _parseGstType(readCell(row, gstTypeCol)) : 0;

    double gstAboveThreshold = 0.0;
    double gstThreshold = 0.0;
    if (aboveThreshCol != null || threshCol != null) {
      gstAboveThreshold =
          double.tryParse(readCell(row, aboveThreshCol)) ?? 0.0;
      gstThreshold = double.tryParse(readCell(row, threshCol)) ?? 0.0;
    } else if (scheduleCol != null) {
      final schedRaw = readCell(row, scheduleCol);
      if (_isSchedule7(schedRaw)) {
        gstAboveThreshold = 18.0;
        gstThreshold = 2500.0;
      }
    }

    if (deduplicated.containsKey(code)) {
      duplicateCodes++;
    }

    deduplicated[code] = {
      'mtc_code': code,
      'item_name': name,
      'gst': gst,
      'gst_type': gstType,
      'gst_above_threshold': gstAboveThreshold,
      'gst_threshold': gstThreshold,
    };
  }

  if (deduplicated.isEmpty) {
    throw Exception('No valid items with MTC Code and Item Name were found.');
  }

  return _ParsedItemsPayload(
    detectedFormat: detectedFormat,
    items: deduplicated.values.toList(growable: false),
    skippedRows: skippedRows,
    duplicateCodes: duplicateCodes,
  );
}

enum _ChangeFilter { all, edited, added }

class ExpoItemsExcelUpdatePage extends StatefulWidget {
  const ExpoItemsExcelUpdatePage({super.key});

  @override
  State<ExpoItemsExcelUpdatePage> createState() =>
      _ExpoItemsExcelUpdatePageState();
}

class _ExpoItemsExcelUpdatePageState extends State<ExpoItemsExcelUpdatePage> {
  final TextEditingController _searchController = TextEditingController();

  int? _catalogCount;
  bool _loadingMeta = true;
  bool _isProcessing = false;
  String _statusMessage = '';
  double? _progressValue;
  bool _showMappingRules = false;
  bool _showHistory = false;
  bool _isExportingReport = false;

  String? _errorMessage;
  ExpoItemsSyncResult? _activeResult;
  List<ExpoItemsSyncResult> _recentLogs = const [];
  _ChangeFilter _filter = _ChangeFilter.all;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _loadingMeta = true);
    try {
      final results = await Future.wait([
        ExpoService.instance.fetchExpoItemsCount(),
        ExpoService.instance.fetchRecentItemUploadLogs(limit: 8),
      ]);
      if (!mounted) return;
      setState(() {
        _catalogCount = results[0] as int;
        _recentLogs = results[1] as List<ExpoItemsSyncResult>;
      });
    } catch (e) {
      debugPrint('Failed loading items metadata: $e');
    } finally {
      if (mounted) {
        setState(() => _loadingMeta = false);
      }
    }
  }

  Future<void> _pickAndUploadExcel() async {
    setState(() {
      _errorMessage = null;
    });

    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'csv'],
        withData: true,
      );

      if (picked == null || picked.files.isEmpty) return;

      final platformFile = picked.files.single;
      final fileName = platformFile.name;
      final ext = fileName.contains('.')
          ? fileName.split('.').last.toLowerCase()
          : 'xlsx';

      setState(() {
        _isProcessing = true;
        _progressValue = null;
        _statusMessage = 'Reading "$fileName" and converting rows...';
      });

      Uint8List? bytes = platformFile.bytes;
      if (bytes == null && platformFile.path != null) {
        bytes = await File(platformFile.path!).readAsBytes();
      }
      if (bytes == null || bytes.isEmpty) {
        throw Exception('Unable to read bytes from "$fileName".');
      }

      final parsed = await compute(_parseCatalogFileInIsolate, {
        'bytes': bytes,
        'ext': ext,
      });

      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _statusMessage = '';
      });

      final confirmed = await _showConfirmSyncDialog(fileName, parsed);
      if (confirmed != true || !mounted) return;

      setState(() {
        _isProcessing = true;
        _progressValue = 0.0;
        _statusMessage =
            'Comparing & syncing 0 / ${NumberFormat('#,###').format(parsed.items.length)} items...';
      });

      final syncResult = await ExpoService.instance.syncItemsCatalog(
        parsed.items,
        fileName: fileName,
        skippedRows: parsed.skippedRows,
        duplicateCodes: parsed.duplicateCodes,
        onProgress: (processed, total) {
          if (!mounted) return;
          setState(() {
            _progressValue = total > 0 ? processed / total : 1.0;
            _statusMessage =
                'Comparing & syncing ${NumberFormat('#,###').format(processed)} / ${NumberFormat('#,###').format(total)} items...';
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _activeResult = syncResult;
        _filter = syncResult.editedCount > 0 && syncResult.addedCount == 0
            ? _ChangeFilter.edited
            : (syncResult.addedCount > 0 && syncResult.editedCount == 0
                ? _ChangeFilter.added
                : _ChangeFilter.all);
        _searchController.clear();
        _searchQuery = '';
      });

      await _loadInitialData();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Sync complete: ${syncResult.editedCount} edited, ${syncResult.addedCount} added, ${syncResult.unchangedCount} unchanged.',
            ),
            backgroundColor: _primaryGreen,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      final msg = _friendlyError(e);
      setState(() {
        _errorMessage = msg;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.redAccent,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _progressValue = null;
          _statusMessage = '';
        });
      }
    }
  }

  String _friendlyError(Object e) {
    final s = e.toString();
    if (s.contains('sync_items_batch') || s.contains('PGRST202')) {
      return 'Database sync function (expo.sync_items_batch) was not found. Please run the updated supabase/expo_schema.sql snippet in Supabase SQL Editor first.';
    }
    return s.replaceFirst('Exception: ', '');
  }

  Future<bool?> _showConfirmSyncDialog(
    String fileName,
    _ParsedItemsPayload parsed,
  ) {
    final samples = parsed.items.take(3).toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        backgroundColor: isDark ? const Color(0xFF0F243E) : Colors.white,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _primaryBlue.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.fact_check_rounded, color: _primaryBlue),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Confirm Catalog Sync',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _infoLine('File', fileName),
              const SizedBox(height: 6),
              _infoLine('Detected Format', parsed.detectedFormat),
              const SizedBox(height: 6),
              _infoLine(
                'Valid Items',
                NumberFormat('#,###').format(parsed.items.length),
              ),
              if (parsed.duplicateCodes > 0) ...[
                const SizedBox(height: 6),
                _infoLine(
                  'Duplicate Codes Merged',
                  parsed.duplicateCodes.toString(),
                ),
              ],
              if (parsed.skippedRows > 0) ...[
                const SizedBox(height: 6),
                _infoLine('Skipped Blank Rows', parsed.skippedRows.toString()),
              ],
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _primaryGreen.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _primaryGreen.withValues(alpha: 0.3),
                  ),
                ),
                child: const Text(
                  'Only items with differences will be updated and missing items will be added. Identical and unlisted rows remain untouched.',
                  style: TextStyle(fontSize: 12.5, height: 1.35),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Sample Converted Rows:',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
              const SizedBox(height: 6),
              ...samples.map((row) {
                final gstTypeLabel =
                    row['gst_type'] == 1 ? 'INCLUDE (1)' : 'EXCLUDE (0)';
                final thresh = (row['gst_threshold'] as num).toDouble();
                final above = (row['gst_above_threshold'] as num).toDouble();
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.05)
                        : const Color(0xFFF3F6FA),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${row['mtc_code']} • ${row['item_name']}\nGST: ${_fmtNum((row['gst'] as num).toDouble())}% | $gstTypeLabel${thresh > 0 ? ' | > ₹${_fmtNum(thresh)} → ${_fmtNum(above)}%' : ''}',
                    style: const TextStyle(fontSize: 11.5, height: 1.35),
                  ),
                );
              }),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.sync_rounded, size: 18),
            label: const Text('Sync Now'),
            style: ElevatedButton.styleFrom(
              backgroundColor: _primaryGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoLine(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            '$label:',
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 12.5,
              color: Colors.grey,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
        ),
      ],
    );
  }

  Future<void> _exportChangesExcel(ExpoItemsSyncResult result) async {
    if (result.editedItems.isEmpty && result.addedItems.isEmpty) return;

    setState(() => _isExportingReport = true);
    try {
      final xlsio.Workbook workbook = xlsio.Workbook();

      final editedSheet = workbook.worksheets[0];
      editedSheet.name = 'Edited Items';
      const editedHeaders = [
        'MTC Code',
        'Changed Fields',
        'Old Item Name',
        'New Item Name',
        'Old GST %',
        'New GST %',
        'Old GST Type',
        'New GST Type',
        'Old Threshold',
        'New Threshold',
        'Old Above Threshold GST',
        'New Above Threshold GST',
      ];
      _writeSheetHeaders(editedSheet, editedHeaders, '#005BAC');
      for (int i = 0; i < result.editedItems.length; i++) {
        final item = result.editedItems[i];
        final r = i + 2;
        editedSheet.getRangeByIndex(r, 1).setText(item.mtcCode);
        editedSheet
            .getRangeByIndex(r, 2)
            .setText(item.changedFields.join(', '));
        editedSheet.getRangeByIndex(r, 3).setText(item.oldItemName ?? '');
        editedSheet.getRangeByIndex(r, 4).setText(item.itemName);
        editedSheet.getRangeByIndex(r, 5).setNumber(item.oldGst ?? 0);
        editedSheet.getRangeByIndex(r, 6).setNumber(item.gst);
        editedSheet
            .getRangeByIndex(r, 7)
            .setText((item.oldGstType ?? 0) == 1 ? 'INCLUDE' : 'EXCLUDE');
        editedSheet
            .getRangeByIndex(r, 8)
            .setText(item.gstType == 1 ? 'INCLUDE' : 'EXCLUDE');
        editedSheet.getRangeByIndex(r, 9).setNumber(item.oldGstThreshold ?? 0);
        editedSheet.getRangeByIndex(r, 10).setNumber(item.gstThreshold);
        editedSheet
            .getRangeByIndex(r, 11)
            .setNumber(item.oldGstAboveThreshold ?? 0);
        editedSheet.getRangeByIndex(r, 12).setNumber(item.gstAboveThreshold);
      }
      for (int c = 1; c <= editedHeaders.length; c++) {
        editedSheet.autoFitColumn(c);
      }

      final addedSheet = workbook.worksheets.addWithName('Added Items');
      const addedHeaders = [
        'mtc_code',
        'item_name',
        'gst',
        'gst_type',
        'gst_above_threshold',
        'gst_threshold',
      ];
      _writeSheetHeaders(addedSheet, addedHeaders, '#2E7D32');
      for (int i = 0; i < result.addedItems.length; i++) {
        final item = result.addedItems[i];
        final r = i + 2;
        addedSheet.getRangeByIndex(r, 1).setText(item.mtcCode);
        addedSheet.getRangeByIndex(r, 2).setText(item.itemName);
        addedSheet.getRangeByIndex(r, 3).setNumber(item.gst);
        addedSheet.getRangeByIndex(r, 4).setNumber(item.gstType.toDouble());
        addedSheet.getRangeByIndex(r, 5).setNumber(item.gstAboveThreshold);
        addedSheet.getRangeByIndex(r, 6).setNumber(item.gstThreshold);
      }
      for (int c = 1; c <= addedHeaders.length; c++) {
        addedSheet.autoFitColumn(c);
      }

      final List<int> bytes = workbook.saveAsStream();
      workbook.dispose();

      final dir = await getTemporaryDirectory();
      final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final filePath = '${dir.path}/Expo_Items_Sync_Report_$ts.xlsx';
      await File(filePath).writeAsBytes(bytes, flush: true);

      await Share.shareXFiles(
        [XFile(filePath)],
        text:
            'Expo Items Sync Report (${result.editedCount} edited, ${result.addedCount} added)',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to export report: $e'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExportingReport = false);
      }
    }
  }

  void _writeSheetHeaders(
    xlsio.Worksheet sheet,
    List<String> headers,
    String hexColor,
  ) {
    for (int i = 0; i < headers.length; i++) {
      final cell = sheet.getRangeByIndex(1, i + 1);
      cell.setText(headers[i]);
      cell.cellStyle.bold = true;
      cell.cellStyle.backColor = hexColor;
      cell.cellStyle.fontColor = '#FFFFFF';
    }
  }

  List<ExpoItemSyncChange> _filteredChanges(ExpoItemsSyncResult result) {
    final List<ExpoItemSyncChange> source;
    switch (_filter) {
      case _ChangeFilter.edited:
        source = result.editedItems;
      case _ChangeFilter.added:
        source = result.addedItems;
      case _ChangeFilter.all:
        source = [...result.editedItems, ...result.addedItems];
    }

    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source
        .where(
          (item) =>
              item.mtcCode.toLowerCase().contains(q) ||
              item.itemName.toLowerCase().contains(q) ||
              (item.oldItemName?.toLowerCase().contains(q) ?? false),
        )
        .toList(growable: false);
  }

  static String _fmtNum(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  static String _gstTypeText(int type) =>
      type == 1 ? 'INCLUDE (1)' : 'EXCLUDE (0)';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final result = _activeResult;
    final filteredList =
        result != null ? _filteredChanges(result) : const <ExpoItemSyncChange>[];

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF0A1628) : const Color(0xFFF5F8FC),
      appBar: AppBar(
        title: const Text(
          'Items Update Excel',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        backgroundColor: _primaryBlue,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (result != null &&
              (result.editedItems.isNotEmpty || result.addedItems.isNotEmpty))
            IconButton(
              tooltip: 'Export Changes Excel',
              onPressed:
                  _isExportingReport ? null : () => _exportChangesExcel(result),
              icon: _isExportingReport
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_rounded),
            ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _buildCatalogHeaderCard(isDark),
                const SizedBox(height: 14),
                _buildUploadCard(isDark),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  _buildErrorBanner(_errorMessage!),
                ],
                if (result != null) ...[
                  const SizedBox(height: 16),
                  _buildSummarySection(result, isDark),
                  const SizedBox(height: 14),
                  _buildFilterAndSearchBar(result, isDark),
                  const SizedBox(height: 10),
                ],
                if (_recentLogs.isNotEmpty) ...[
                  if (result == null) const SizedBox(height: 14),
                  _buildRecentHistorySection(isDark),
                  const SizedBox(height: 10),
                ],
              ]),
            ),
          ),
          if (result != null)
            filteredList.isEmpty
                ? SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 28),
                      child: Center(
                        child: Text(
                          result.editedCount == 0 && result.addedCount == 0
                              ? 'All items already match the catalog. No edits or additions needed.'
                              : 'No matching items found for the current filter.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: isDark ? Colors.white60 : Colors.black54,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ),
                  )
                : SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) =>
                            _buildChangeItemCard(filteredList[index], isDark),
                        childCount: filteredList.length,
                      ),
                    ),
                  ),
        ],
      ),
    );
  }

  Widget _buildCatalogHeaderCard(bool isDark) {
    final countText = _loadingMeta
        ? 'Loading...'
        : NumberFormat('#,###').format(_catalogCount ?? 0);

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [_primaryBlue, Color(0xFF0077B6), _primaryGreen],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _primaryBlue.withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.inventory_2_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Expo Items Catalog',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$countText Items in Table',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh count',
                  onPressed: _isProcessing ? null : _loadInitialData,
                  icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                ),
              ],
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () =>
                  setState(() => _showMappingRules = !_showMappingRules),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.transform_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Excel Conversion & Diff Rules',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _showMappingRules ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      child: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedCrossFade(
              duration: const Duration(milliseconds: 240),
              crossFadeState: _showMappingRules
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox.shrink(),
              secondChild: Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  '• ITEMCODE → mtc_code  |  ITEMNAME → item_name\n'
                  '• IGST → gst  |  GSTTYPE (0/1) → gst_type (Exclude/Include)\n'
                  '• GSTSCHEDULE = 7 → gst_above_threshold = 18%, gst_threshold = ₹2500\n'
                  '• Other schedules → threshold fields set to 0\n'
                  '• Diff-only sync: identical & unlisted items remain untouched.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11.8,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUploadCard(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F243E) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _primaryBlue.withValues(alpha: isDark ? 0.28 : 0.14),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.upload_file_rounded,
                  color: _primaryBlue, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Upload ERP Stock Excel (.xlsx / .csv)',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Upload STK_.xlsx or table CSV. Rows are automatically mapped to expo.items and only changed or new items are written.',
            style: TextStyle(
              fontSize: 12.5,
              color: isDark ? Colors.white70 : Colors.black54,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          if (_isProcessing) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: _progressValue,
                minHeight: 8,
                backgroundColor: _primaryBlue.withValues(alpha: 0.14),
                valueColor:
                    const AlwaysStoppedAnimation<Color>(_primaryGreen),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _statusMessage,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : _primaryBlue,
              ),
            ),
          ] else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _pickAndUploadExcel,
                icon: const Icon(Icons.file_upload_outlined, size: 20),
                label: const Text(
                  'Select & Upload Excel File',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primaryGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded,
              color: Colors.redAccent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: Colors.redAccent,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummarySection(ExpoItemsSyncResult result, bool isDark) {
    final numFmt = NumberFormat('#,###');
    final dateStr = result.createdAt != null
        ? DateFormat('dd MMM yyyy, hh:mm a').format(result.createdAt!.toLocal())
        : '';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F243E) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _primaryGreen.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.analytics_rounded,
                  color: _primaryGreen, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.fileName.isNotEmpty
                          ? 'Sync Result: ${result.fileName}'
                          : 'Sync Result',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14.5,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    if (dateStr.isNotEmpty)
                      Text(
                        dateStr,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _statTile(
                  label: 'Edited',
                  value: numFmt.format(result.editedCount),
                  color: const Color(0xFFE65100),
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statTile(
                  label: 'Added',
                  value: numFmt.format(result.addedCount),
                  color: _primaryGreen,
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statTile(
                  label: 'Unchanged',
                  value: numFmt.format(result.unchangedCount),
                  color: Colors.blueGrey,
                  isDark: isDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statTile(
                  label: 'Total Excel',
                  value: numFmt.format(result.totalRows),
                  color: _primaryBlue,
                  isDark: isDark,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statTile({
    required String label,
    required String value,
    required Color color,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.16 : 0.09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 17,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterAndSearchBar(ExpoItemsSyncResult result, bool isDark) {
    final totalChanges = result.editedItems.length + result.addedItems.length;

    return Column(
      children: [
        Row(
          children: [
            _animatedFilterPill(
              label: 'All ($totalChanges)',
              selected: _filter == _ChangeFilter.all,
              color: _primaryBlue,
              isDark: isDark,
              onTap: () => setState(() => _filter = _ChangeFilter.all),
            ),
            const SizedBox(width: 8),
            _animatedFilterPill(
              label: 'Edited (${result.editedItems.length})',
              selected: _filter == _ChangeFilter.edited,
              color: const Color(0xFFE65100),
              isDark: isDark,
              onTap: () => setState(() => _filter = _ChangeFilter.edited),
            ),
            const SizedBox(width: 8),
            _animatedFilterPill(
              label: 'Added (${result.addedItems.length})',
              selected: _filter == _ChangeFilter.added,
              color: _primaryGreen,
              isDark: isDark,
              onTap: () => setState(() => _filter = _ChangeFilter.added),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _searchController,
          onChanged: (v) => setState(() => _searchQuery = v),
          decoration: InputDecoration(
            hintText: 'Search changed or added by MTC code or item name',
            prefixIcon: const Icon(Icons.search_rounded, color: _primaryBlue),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
            filled: true,
            fillColor: isDark ? const Color(0xFF0F243E) : Colors.white,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: _primaryBlue.withValues(alpha: 0.25),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: _primaryBlue.withValues(alpha: 0.2),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _animatedFilterPill({
    required String label,
    required bool selected,
    required Color color,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: selected
                ? color
                : (isDark ? const Color(0xFF0F243E) : Colors.white),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? color
                  : color.withValues(alpha: isDark ? 0.35 : 0.25),
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.25),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    )
                  ]
                : null,
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12.5,
                  color: selected
                      ? Colors.white
                      : (isDark ? Colors.white70 : color),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChangeItemCard(ExpoItemSyncChange item, bool isDark) {
    final bool isAdded = item.isAdded;
    final Color accent = isAdded ? _primaryGreen : const Color(0xFFE65100);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: accent.withValues(alpha: 0.28)),
      ),
      color: isDark ? const Color(0xFF0F243E) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _primaryBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    item.mtcCode,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12.5,
                      color: _primaryBlue,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    isAdded ? 'ADDED' : 'EDITED',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 10.5,
                      color: accent,
                    ),
                  ),
                ),
                const Spacer(),
                if (!isAdded && item.changedFields.isNotEmpty)
                  Text(
                    item.changedFields.join(' • '),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (isAdded) ...[
              Text(
                item.itemName,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  _miniPill('GST: ${_fmtNum(item.gst)}%', _primaryBlue),
                  _miniPill(
                    _gstTypeText(item.gstType),
                    item.gstType == 1 ? _accentGreen : _primaryBlue,
                  ),
                  if (item.gstThreshold > 0 && item.gstAboveThreshold > 0)
                    _miniPill(
                      '> ₹${_fmtNum(item.gstThreshold)} → ${_fmtNum(item.gstAboveThreshold)}%',
                      _primaryGreen,
                    ),
                ],
              ),
            ] else ...[
              if (item.oldItemName != null &&
                  item.oldItemName != item.itemName) ...[
                _diffRow(
                  'Name',
                  item.oldItemName!,
                  item.itemName,
                  isDark,
                ),
              ] else ...[
                Text(
                  item.itemName,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (item.oldGst != null && item.oldGst != item.gst)
                _diffRow(
                  'GST %',
                  '${_fmtNum(item.oldGst!)}%',
                  '${_fmtNum(item.gst)}%',
                  isDark,
                ),
              if (item.oldGstType != null && item.oldGstType != item.gstType)
                _diffRow(
                  'GST Type',
                  _gstTypeText(item.oldGstType!),
                  _gstTypeText(item.gstType),
                  isDark,
                ),
              if ((item.oldGstThreshold ?? 0.0) != item.gstThreshold ||
                  (item.oldGstAboveThreshold ?? 0.0) != item.gstAboveThreshold)
                _diffRow(
                  'Schedule',
                  (item.oldGstThreshold ?? 0.0) > 0
                      ? '> ₹${_fmtNum(item.oldGstThreshold!)} → ${_fmtNum(item.oldGstAboveThreshold ?? 0)}%'
                      : 'Standard (0)',
                  item.gstThreshold > 0
                      ? '> ₹${_fmtNum(item.gstThreshold)} → ${_fmtNum(item.gstAboveThreshold)}%'
                      : 'Standard (0)',
                  isDark,
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _diffRow(String field, String oldVal, String newVal, bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              '$field:',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white54 : Colors.black54,
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 2,
              children: [
                Text(
                  oldVal,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? Colors.redAccent.shade100
                        : Colors.red.shade600,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 13,
                  color: isDark ? Colors.white54 : Colors.black45,
                ),
                Text(
                  newVal,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _primaryGreen,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildRecentHistorySection(bool isDark) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F243E) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _primaryBlue.withValues(alpha: isDark ? 0.25 : 0.12),
        ),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _showHistory = !_showHistory),
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.history_rounded,
                      color: _primaryBlue, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Recent Upload History (${_recentLogs.length})',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _showHistory ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 220),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 240),
            crossFadeState: _showHistory
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Column(
              children: [
                const Divider(height: 1),
                ..._recentLogs.map((log) {
                  final dt = log.createdAt != null
                      ? DateFormat('dd MMM, hh:mm a')
                          .format(log.createdAt!.toLocal())
                      : '';
                  return ListTile(
                    dense: true,
                    onTap: () => setState(() {
                      _activeResult = log;
                      _filter = _ChangeFilter.all;
                      _searchController.clear();
                      _searchQuery = '';
                    }),
                    leading: const Icon(Icons.table_chart_outlined,
                        color: _primaryGreen, size: 20),
                    title: Text(
                      log.fileName.isNotEmpty ? log.fileName : 'Items Upload',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    subtitle: Text(
                      '${log.editedCount} edited • ${log.addedCount} added • ${log.unchangedCount} unchanged',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    trailing: Text(
                      dt,
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
