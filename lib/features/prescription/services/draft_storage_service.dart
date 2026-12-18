// M1-04 - Private Local Drafts
// AC3 - Offline capture -> restart ayina draft undali, same requestId tho
// AC4 - Signed-out / switched account ki old draft kanipinchakudadhu
// AC6 - Storage full / URI unreadable ayithe phantom draft vaddu

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/prescription_draft.dart';

class StorageException implements Exception {
  final String errorKey;
  const StorageException(this.errorKey);
}

class DraftStorageService {
  static const String _keyPrefix = 'm1_04_drafts_';

  // ✅ FIX - Provider tho ade key vadali, lekapothe bytes dorakavu
  static const String _webImagePrefix = 'web_image_';

  String _keyForUser(String userId) => '$_keyPrefix$userId';
  String _webImageKey(String requestId) => '$_webImagePrefix$requestId';

  // App-private folder - veru app chadavaladhu
  Future<Directory> _privateDir() async {
    final Directory appDir = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(appDir.path, 'prescriptions'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  // ✅ FIX Comment 2 - Web bytes persist cheyyali
  Future<void> saveWebImageBytes({
    required String requestId,
    required Uint8List bytes,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final bool ok =
        await prefs.setString(_webImageKey(requestId), base64Encode(bytes));
    if (!ok) {
      // AC6 - Save avvakapothe phantom draft create cheyyakudadhu
      throw const StorageException('storageFull');
    }
  }

  Future<Uint8List?> loadWebImageBytes(String requestId) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? encoded = prefs.getString(_webImageKey(requestId));
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return base64Decode(encoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteWebImageBytes(String requestId) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(_webImageKey(requestId));
  }

  // Picker nunchi vachina temp file ni private folder ki copy cheyyali
  // AC3 - Temp URI tarvatha delete ayina draft pothundhi kabatti
  Future<String> copyToPrivateStorage({
    required String sourcePath,
    required String requestId,
  }) async {
    if (requestId.isEmpty) {
      throw const StorageException('storageFailed');
    }

    // ✅ FIX Comment 2 - Web lo blob URL return cheyyakudadhu
    // Bytes teesi persist chesi, stable private key return cheyyali
    // Reload ayina ade requestId tho bytes recover avuthayi
    if (kIsWeb) {
      try {
        final Uint8List bytes = await XFile(sourcePath).readAsBytes();
        if (bytes.isEmpty) {
          throw const StorageException('fileUnreadable');
        }
        await saveWebImageBytes(requestId: requestId, bytes: bytes);
        return 'web-private://$requestId';
      } on StorageException {
        rethrow;
      } catch (_) {
        throw const StorageException('fileUnreadable');
      }
    }

    try {
      final File source = File(sourcePath);
      if (!await source.exists()) {
        throw const StorageException('fileUnreadable');
      }
      final Directory dir = await _privateDir();
      final String ext = p.extension(sourcePath).toLowerCase();

      // ✅ FIX - HEIC ni .jpg ani marchakudadhu
      // Backend only PNG / JPEG / WEBP, migilina vi ikkade reject
      if (ext != '.jpg' &&
          ext != '.jpeg' &&
          ext != '.png' &&
          ext != '.webp') {
        throw const StorageException('invalidFile');
      }

      final String destPath = p.join(dir.path, '$requestId$ext');
      final File dest = await source.copy(destPath);
      return dest.path;
    } on StorageException {
      rethrow;
    } on FileSystemException {
      // AC6 - Storage full ayithe ikkada padthundhi
      throw const StorageException('storageFull');
    } catch (_) {
      throw const StorageException('storageFailed');
    }
  }

  // Draft metadata ni local lo save cheyyali
  Future<void> saveDraft(PrescriptionDraft draft) async {
    // ✅ FIX Comment 3 - Empty userId tho local entry create cheyyakudadhu
    if (draft.userId.isEmpty || draft.patientId.isEmpty) {
      throw const StorageException('profileNotLoaded');
    }

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final List<PrescriptionDraft> all =
        await loadDraftsForUser(draft.userId);
    final int index =
        all.indexWhere((d) => d.requestId == draft.requestId);
    if (index >= 0) {
      all[index] = draft;
    } else {
      all.add(draft);
    }
    final String json = jsonEncode(all.map((d) => d.toJson()).toList());
    final bool ok = await prefs.setString(_keyForUser(draft.userId), json);
    if (!ok) {
      throw const StorageException('storageFull');
    }
  }

  // AC4 - Ee user vi matrame return cheyyali
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async {
    // ✅ FIX Comment 3 - Empty userId ayithe em load cheyyakudadhu
    if (userId.isEmpty) return [];

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? json = prefs.getString(_keyForUser(userId));
    if (json == null || json.isEmpty) return [];
    try {
      final List<dynamic> list = jsonDecode(json) as List<dynamic>;
      final List<PrescriptionDraft> drafts = list
          .map((e) => PrescriptionDraft.fromJson(e as Map<String, dynamic>))
          .toList();

      // AC6 - Image lekapothe phantom draft chupinchakudadhu
      final List<PrescriptionDraft> valid = [];
      for (final d in drafts) {
        if (d.userId != userId) continue;

        if (kIsWeb) {
          // ✅ FIX Comment 2 - Blob URL unna patha drafts valid kaavu
          // Persisted bytes unte matrame draft chupinchali
          final Uint8List? bytes = await loadWebImageBytes(d.requestId);
          if (bytes != null && bytes.isNotEmpty) {
            valid.add(d);
          }
        } else {
          if (await File(d.localPath).exists()) {
            valid.add(d);
          }
        }
      }
      return valid;
    } catch (_) {
      return [];
    }
  }

  Future<void> deleteDraft({
    required String userId,
    required String requestId,
  }) async {
    if (userId.isEmpty || requestId.isEmpty) return;

    final List<PrescriptionDraft> all = await loadDraftsForUser(userId);
    final int index = all.indexWhere((d) => d.requestId == requestId);

    // ✅ FIX - Metadata lekapoyina web bytes clean cheyyali
    if (kIsWeb) {
      await deleteWebImageBytes(requestId);
    }
    if (index < 0) return;

    final PrescriptionDraft draft = all[index];
    if (!kIsWeb) {
      try {
        final File f = File(draft.localPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    all.removeAt(index);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _keyForUser(userId),
      jsonEncode(all.map((d) => d.toJson()).toList()),
    );
  }

  // AC4 - SignOut ayithe ee user drafts ni memory nunchi clear cheyyali
  // File delete cheyyakudadhu - malli login ayithe resume avvali - AC3
  Future<void> clearCacheForUser(String userId) async {
    return;
  }
}