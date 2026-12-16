// M1-04 - Private Local Drafts
// AC3 - Offline capture -> restart ayina draft undali, same requestId tho
// AC4 - Signed-out / switched account ki old draft kanipinchakudadhu
// AC6 - Storage full / URI unreadable ayithe phantom draft vaddu

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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

  String _keyForUser(String userId) => '$_keyPrefix$userId';

  // App-private folder - veru app chadavaladhu
  Future<Directory> _privateDir() async {
    final Directory appDir = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(appDir.path, 'prescriptions'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  // Picker nunchi vachina temp file ni private folder ki copy cheyyali
  // AC3 - Temp URI tarvatha delete ayina draft pothundhi kabatti
  Future<String> copyToPrivateStorage({
    required String sourcePath,
    required String requestId,
  }) async {
    // ✅ FIX - Web lo File(blob) work avvadu - blob URL ne return cheyyali
    // Web lo private copy - browser memory lo ne untundhi - test kosam ok
    if (kIsWeb) {
      return sourcePath;
    }
    try {
      final File source = File(sourcePath);
      if (!await source.exists()) {
        throw const StorageException('fileUnreadable');
      }
      final Directory dir = await _privateDir();
      final String ext = p.extension(sourcePath).toLowerCase();
      final String safeExt =
          (ext == '.jpg' || ext == '.jpeg' || ext == '.png' || ext == '.webp')
              ? ext
              : '.jpg';
      final String destPath = p.join(dir.path, '$requestId$safeExt');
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
    final String json =
        jsonEncode(all.map((d) => d.toJson()).toList());
    await prefs.setString(_keyForUser(draft.userId), json);
  }

  // AC4 - Ee user vi matrame return cheyyali
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? json = prefs.getString(_keyForUser(userId));
    if (json == null || json.isEmpty) return [];
    try {
      final List<dynamic> list = jsonDecode(json) as List<dynamic>;
      final List<PrescriptionDraft> drafts = list
          .map((e) =>
              PrescriptionDraft.fromJson(e as Map<String, dynamic>))
          .toList();
      // ✅ FIX - Web lo File.exists() check cheyyakudadhu - blob ki fail avuthundhi
      if (kIsWeb) return drafts;
      // AC3 - File lekapothe phantom draft chupinchakudadhu - AC6
      final List<PrescriptionDraft> valid = [];
      for (final d in drafts) {
        if (await File(d.localPath).exists()) {
          valid.add(d);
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
    final List<PrescriptionDraft> all =
        await loadDraftsForUser(userId);
    final int index =
        all.indexWhere((d) => d.requestId == requestId);
    if (index < 0) return;
    final PrescriptionDraft draft = all[index];
    // ✅ FIX - Web lo File delete cheyyakudadhu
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
    // SharedPreferences lo ne untundhi - UI list matrame clear avthundhi
    // Provider lo list clear chestham - ikkada em cheyyakudadhu
    return;
  }
}