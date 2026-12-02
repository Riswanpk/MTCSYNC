import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:path_provider/path_provider.dart';

const String _contactsCacheFileName = 'contacts_cache.json';

List<Contact> _decodeContacts(String rawJson) {
  final List<dynamic> decoded = jsonDecode(rawJson) as List<dynamic>;
  return decoded
      .map((e) => Contact.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();
}

String _encodeContacts(List<Map<String, dynamic>> rawList) {
  return jsonEncode(rawList);
}

Future<File> _getCacheFile() async {
  final dir = await getApplicationSupportDirectory();
  return File('${dir.path}/$_contactsCacheFileName');
}

/// Loads cached contacts from a local file in a background isolate.
Future<List<Contact>> loadCachedContacts() async {
  try {
    final file = await _getCacheFile();
    if (!await file.exists()) return [];
    final raw = await file.readAsString();
    if (raw.isEmpty) return [];
    return await compute(_decodeContacts, raw);
  } catch (e) {
    debugPrint('Failed to load cached contacts: $e');
    return [];
  }
}

/// Saves contacts to a local file in a background isolate.
Future<void> saveCachedContacts(List<Contact> contacts) async {
  try {
    final file = await _getCacheFile();
    final rawList = contacts.map((c) => c.toJson()).toList();
    final encoded = await compute(_encodeContacts, rawList);
    await file.writeAsString(encoded);
  } catch (e) {
    debugPrint('Failed to save cached contacts: $e');
  }
}
