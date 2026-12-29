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
  DraftStorageService({
    bool? isWeb,
    Future<bool> Function(String key, String value)? writeString,
  })  : _isWeb = isWeb ?? kIsWeb,
        _writeString = writeString;

  static const String _keyPrefix = 'm1_04_drafts_';

  static const String _webImagePrefix = 'web_image_';

  final bool _isWeb;
  final Future<bool> Function(String key, String value)? _writeString;

  String _keyForUser(String userId) => '$_keyPrefix$userId';
  String _webImageKey(String requestId, String? userId) => userId == null
      ? '$_webImagePrefix$requestId'
      : '$_webImagePrefix${userId}_$requestId';

  Future<bool> _setString(String key, String value) async {
    final Future<bool> Function(String key, String value)? write = _writeString;
    if (write != null) return write(key, value);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.setString(key, value);
  }

  Future<void> _saveString(String key, String value) async {
    try {
      if (!await _setString(key, value)) {
        throw const StorageException('storageFull');
      }
    } on StorageException {
      rethrow;
    } catch (_) {
      throw const StorageException('storageFailed');
    }
  }

  // App-private folder - veru app chadavaladhu
  Future<Directory> _privateDir() async {
    final Directory appDir = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(appDir.path, 'prescriptions'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> saveWebImageBytes({
    required String requestId,
    required Uint8List bytes,
    String? userId,
  }) async {
    await _saveString(_webImageKey(requestId, userId), base64Encode(bytes));
  }

  Future<Uint8List?> loadWebImageBytes(
    String requestId, {
    String? userId,
  }) async {
    late final String? encoded;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      encoded = prefs.getString(_webImageKey(requestId, userId)) ??
          (userId == null
              ? null
              : prefs.getString(_webImageKey(requestId, null)));
    } catch (_) {
      throw const StorageException('storageFailed');
    }
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return base64Decode(encoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteWebImageBytes(
    String requestId, {
    String? userId,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(_webImageKey(requestId, userId));
    if (userId != null) {
      await prefs.remove(_webImageKey(requestId, null));
    }
  }

  // Picker nunchi vachina temp file ni private folder ki copy cheyyali
  // AC3 - Temp URI tarvatha delete ayina draft pothundhi kabatti
  Future<String> copyToPrivateStorage({
    required String sourcePath,
    required String requestId,
    String? mimeType,
    String? userId,
  }) async {
    if (requestId.isEmpty) {
      throw const StorageException('storageFailed');
    }

    if (_isWeb) {
      try {
        final Uint8List bytes = await XFile(sourcePath).readAsBytes();
        if (bytes.isEmpty) {
          throw const StorageException('fileUnreadable');
        }
        await saveWebImageBytes(
          requestId: requestId,
          bytes: bytes,
          userId: userId,
        );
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
      final String ext = mimeType == null
          ? p.extension(sourcePath).toLowerCase()
          : extensionForMimeType(mimeType);

      if (ext != '.jpg' && ext != '.jpeg' && ext != '.png' && ext != '.webp') {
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

  @visibleForTesting
  static String extensionForMimeType(String mimeType) {
    switch (mimeType.toLowerCase()) {
      case 'image/jpeg':
        return '.jpg';
      case 'image/png':
        return '.png';
      case 'image/webp':
        return '.webp';
      default:
        throw const StorageException('invalidFile');
    }
  }

  // Draft metadata ni local lo save cheyyali
  Future<void> saveDraft(PrescriptionDraft draft) async {
    if (draft.userId.isEmpty || draft.patientId.isEmpty) {
      throw const StorageException('profileNotLoaded');
    }

    final List<PrescriptionDraft> all = await loadDraftsForUser(draft.userId);
    final int index = all.indexWhere((d) => d.requestId == draft.requestId);
    if (index >= 0) {
      all[index] = draft;
    } else {
      all.add(draft);
    }
    final String json = jsonEncode(all.map((d) => d.toJson()).toList());
    await _saveString(_keyForUser(draft.userId), json);
  }

  // AC4 - Ee user vi matrame return cheyyali
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async {
    if (userId.isEmpty) return [];

    late final SharedPreferences prefs;
    late final String? json;
    try {
      prefs = await SharedPreferences.getInstance();
      json = prefs.getString(_keyForUser(userId));
    } catch (_) {
      throw const StorageException('storageFailed');
    }
    if (json == null || json.isEmpty) return [];
    late final List<dynamic> entries;
    try {
      final dynamic decoded = jsonDecode(json);
      if (decoded is! List<dynamic>) {
        throw const FormatException('Draft metadata is not a list');
      }
      entries = decoded;
    } catch (_) {
      throw const StorageException('storageFailed');
    }

    // AC6 - Preserve web metadata when image bytes are missing so the draft
    // remains visible and can be explicitly deleted instead of disappearing.
    final List<PrescriptionDraft> valid = [];
    for (final dynamic entry in entries) {
      late final PrescriptionDraft draft;
      try {
        if (entry is! Map) continue;
        draft = PrescriptionDraft.fromJson(Map<String, dynamic>.from(entry));
      } catch (_) {
        continue;
      }
      if (draft.userId != userId) continue;
      if (_isWeb) {
        final Uint8List? bytes = await loadWebImageBytes(
          draft.requestId,
          userId: userId,
        );
        if (bytes != null && bytes.isNotEmpty) {
          valid.add(draft);
        } else {
          valid.add(
            draft.copyWith(
              status: DraftStatus.failed,
              errorKey: 'imageNotFound',
            ),
          );
        }
      } else {
        try {
          final File file = File(draft.localPath);
          if (await file.exists() && await file.length() > 0) {
            valid.add(draft);
          } else {
            valid.add(
              draft.copyWith(
                status: DraftStatus.failed,
                errorKey: 'imageNotFound',
              ),
            );
          }
        } catch (_) {
          valid.add(
            draft.copyWith(
              status: DraftStatus.failed,
              errorKey: 'imageNotFound',
            ),
          );
        }
      }
    }
    return valid;
  }

  Future<void> deleteDraft({
    required String userId,
    required String requestId,
  }) async {
    if (userId.isEmpty || requestId.isEmpty) return;

    final List<PrescriptionDraft> all = await loadDraftsForUser(userId);
    final int index = all.indexWhere((d) => d.requestId == requestId);

    if (index >= 0) {
      final PrescriptionDraft draft = all.removeAt(index);
      await _saveString(
        _keyForUser(userId),
        jsonEncode(all.map((d) => d.toJson()).toList()),
      );
      if (!_isWeb) {
        final File file = File(draft.localPath);
        try {
          if (await file.exists()) await file.delete();
        } catch (e) {
          debugPrint('Could not remove deleted prescription file: $e');
        }
      }
    }
    if (_isWeb) {
      try {
        await deleteWebImageBytes(requestId, userId: userId);
      } catch (e) {
        debugPrint('Could not remove deleted prescription image: $e');
      }
    }
  }
}
