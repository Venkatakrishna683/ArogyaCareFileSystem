import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/prescription_draft.dart';
import '../services/crop_service.dart';
import '../services/draft_api_service.dart';
import '../services/draft_storage_service.dart';
import '../services/picker_service.dart';

class PrescriptionProvider extends ChangeNotifier {
  final PrescriptionPickerService _picker = PrescriptionPickerService();
  final PrescriptionCropService _cropper = PrescriptionCropService();
  final DraftStorageService _storage = DraftStorageService();
  final DraftApiService _api = DraftApiService();
  final Uuid _uuid = const Uuid();

  List<PrescriptionDraft> drafts = [];
  bool isLoading = false;
  String? lastErrorKey;
  String? pendingImagePath;
  int pendingFileSize = 0;
  Uint8List? pendingBytes;
  String? pendingMimeType;

  void _setLoading(bool v) {
    isLoading = v;
    notifyListeners();
  }

  void _setError(String? key) {
    lastErrorKey = key;
    notifyListeners();
  }

  void clearError() => _setError(null);

  String? _mimeForPath(String path) {
    final String lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    return null;
  }

  String _webImageKey(String requestId) => 'web_image_$requestId';

  Future<void> _saveWebBytes(String requestId, Uint8List bytes) async {
    final prefs = await SharedPreferences.getInstance();
    final bool ok =
        await prefs.setString(_webImageKey(requestId), base64Encode(bytes));
    if (!ok) {
      throw const StorageException('storageFull');
    }
  }

  Future<Uint8List?> loadWebImageBytes(String requestId) async {
    final prefs = await SharedPreferences.getInstance();
    final String? encoded = prefs.getString(_webImageKey(requestId));
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return base64Decode(encoded);
    } catch (_) {
      return null;
    }
  }

  Future<void> _deleteWebBytes(String requestId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_webImageKey(requestId));
  }

  Future<void> loadDrafts(String userId) async {
    if (userId.isEmpty) {
      drafts = [];
      notifyListeners();
      return;
    }
    drafts = await _storage.loadDraftsForUser(userId);
    notifyListeners();
    await _recoverLostPickerData();
  }

  Future<void> _recoverLostPickerData() async {
    if (kIsWeb) return;
    try {
      final XFile? lost = await _picker.retrieveLostData();
      if (lost == null) return;
      final String? mime = _mimeForPath(lost.path) ?? _mimeForPath(lost.name);
      if (mime == null) {
        _setError('invalidFile');
        return;
      }
      pendingMimeType = mime;
      pendingFileSize = await lost.length();
      pendingImagePath = lost.path;
      notifyListeners();
    } catch (_) {}
  }

  void clearForSignOut() {
    drafts = [];
    pendingImagePath = null;
    pendingFileSize = 0;
    pendingBytes = null;
    pendingMimeType = null;
    lastErrorKey = null;
    notifyListeners();
  }

  Future<String?> pickAndCrop({
    required bool fromCamera,
    required dynamic context,
  }) async {
    clearError();
    try {
      final XFile? picked = fromCamera
          ? await _picker.pickFromCamera()
          : await _picker.pickFromGallery();
      if (picked == null) return null;
      final String? mime =
          _mimeForPath(picked.name) ?? _mimeForPath(picked.path);
      if (mime == null) {
        _setError('invalidFile');
        return null;
      }
      pendingMimeType = mime;
      final String? cropped = await _cropper.cropImage(
        sourcePath: picked.path,
        context: context,
      );
      pendingImagePath = cropped ?? picked.path;
      pendingMimeType = _mimeForPath(pendingImagePath!) ?? mime;
      if (kIsWeb) {
        pendingBytes = await XFile(pendingImagePath!).readAsBytes();
        pendingFileSize = pendingBytes!.length;
        if (pendingBytes!.isEmpty) {
          _setError('invalidFile');
          return null;
        }
        if (pendingFileSize > PrescriptionPickerService.maxFileSize) {
          _setError('fileTooLarge');
          return null;
        }
      } else {
        pendingFileSize = await XFile(pendingImagePath!).length();
      }
      notifyListeners();
      return pendingImagePath;
    } on PickerException catch (e) {
      _setError(e.errorKey);
      return null;
    } on CropException catch (e) {
      _setError(e.errorKey);
      return null;
    } catch (_) {
      _setError('pickerFailed');
      return null;
    }
  }

  void discardPending() {
    pendingImagePath = null;
    pendingFileSize = 0;
    pendingBytes = null;
    pendingMimeType = null;
    notifyListeners();
  }

  Future<PrescriptionDraft?> confirmPending({
    required String userId,
    required String patientId,
  }) async {
    clearError();
    if (userId.isEmpty || patientId.isEmpty) {
      _setError('profileNotLoaded');
      return null;
    }
    final String? path = pendingImagePath;
    if (path == null) {
      _setError('noImageSelected');
      return null;
    }
    final String? mime = pendingMimeType ?? _mimeForPath(path);
    if (mime == null) {
      _setError('invalidFile');
      return null;
    }
    try {
      _setLoading(true);
      final String requestId = _uuid.v4();
      final String privatePath;
      final int size;
      if (kIsWeb) {
        final Uint8List? bytes = pendingBytes;
        if (bytes == null || bytes.isEmpty) {
          _setLoading(false);
          _setError('noImageSelected');
          return null;
        }
        await _saveWebBytes(requestId, bytes);
        privatePath = 'web-private://$requestId';
        size = bytes.length;
      } else {
        privatePath = await _storage.copyToPrivateStorage(
          sourcePath: path,
          requestId: requestId,
        );
        size = await File(privatePath).length();
      }
      final DateTime now = DateTime.now();
      final PrescriptionDraft draft = PrescriptionDraft(
        requestId: requestId,
        userId: userId,
        patientId: patientId,
        localPath: privatePath,
        mimeType: mime,
        fileSize: size,
        status: DraftStatus.queued,
        createdAt: now,
        updatedAt: now,
      );
      await _storage.saveDraft(draft);
      drafts = [...drafts, draft];
      pendingImagePath = null;
      pendingFileSize = 0;
      pendingBytes = null;
      pendingMimeType = null;
      _setLoading(false);
      return draft;
    } on StorageException catch (e) {
      _setLoading(false);
      _setError(e.errorKey);
      return null;
    } catch (_) {
      _setLoading(false);
      _setError('draftCreateFailed');
      return null;
    }
  }

  String? _extractStatus(Map<String, dynamic> data) {
    final dynamic direct = data['status'];
    if (direct is String && direct.isNotEmpty) return direct;
    final dynamic nested = data['data'];
    if (nested is Map<String, dynamic>) {
      final dynamic v = nested['status'];
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  bool _imageAlreadyOnServer(String? serverStatus) {
    return serverStatus == 'scanning' ||
        serverStatus == 'reading' ||
        serverStatus == 'review_required' ||
        serverStatus == 'reviewRequired' ||
        serverStatus == 'confirmed' ||
        serverStatus == 'saved';
  }

  DraftStatus _mapServerStatus(String? serverStatus, DraftStatus fallback) {
    switch (serverStatus) {
      case 'confirmed':
      case 'saved':
        return DraftStatus.saved;
      case 'review_required':
      case 'reviewRequired':
        return DraftStatus.reviewRequired;
      case 'scanning':
      case 'reading':
        return DraftStatus.scanning;
      case 'uploading':
        return DraftStatus.uploading;
      case 'queued':
      case 'created':
      case 'draft':
        return DraftStatus.queued;
      default:
        return fallback;
    }
  }

  Future<bool> syncDraft(PrescriptionDraft draft) async {
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    if (draft.userId.isEmpty || draft.patientId.isEmpty) {
      _setError('profileNotLoaded');
      return false;
    }
    PrescriptionDraft current = draft;
    try {
      _setLoading(true);
      String? draftId = current.draftId;
      if (draftId == null) {
        final Map<String, dynamic> created = await _api.createDraft(
          patientId: current.patientId,
          requestId: current.requestId,
        );
        draftId = _extractDraftId(created);
        if (draftId == null || draftId.isEmpty) {
          throw const DraftApiException('draftCreateFailed');
        }
        current = current.copyWith(
          draftId: draftId,
          status: DraftStatus.uploading,
          updatedAt: DateTime.now(),
          clearError: true,
        );
        await _storage.saveDraft(current);
        drafts = _replace(current);
        notifyListeners();
      } else {
        final Map<String, dynamic> server =
            await _api.getDraft(draftId: draftId);
        final String? serverStatus = _extractStatus(server);
        if (_imageAlreadyOnServer(serverStatus)) {
          current = current.copyWith(
            status: _mapServerStatus(serverStatus, DraftStatus.scanning),
            updatedAt: DateTime.now(),
            clearError: true,
          );
          await _storage.saveDraft(current);
          drafts = _replace(current);
          notifyListeners();
          _setLoading(false);
          return true;
        }
      }
      if (kIsWeb) {
        final Uint8List? bytes =
            pendingBytes ?? await loadWebImageBytes(current.requestId);
        if (bytes == null || bytes.isEmpty) {
          throw const DraftApiException('imageNotFound');
        }
        await _api.uploadImageBytes(
          draftId: draftId,
          bytes: bytes,
          mimeType: current.mimeType,
        );
        pendingBytes = null;
      } else {
        await _api.uploadImage(
          draftId: draftId,
          file: File(current.localPath),
          mimeType: current.mimeType,
        );
      }
      current = current.copyWith(
        status: DraftStatus.scanning,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(current);
      drafts = _replace(current);
      notifyListeners();
      _setLoading(false);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false);
      if (e.errorKey == 'imageAlreadyUploaded') {
        final PrescriptionDraft resumed = current.copyWith(
          status: DraftStatus.scanning,
          updatedAt: DateTime.now(),
          clearError: true,
        );
        await _storage.saveDraft(resumed);
        drafts = _replace(resumed);
        notifyListeners();
        return true;
      }
      await _markFailed(current, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      await _markFailed(current, 'uploadFailed');
      _setError('uploadFailed');
      return false;
    }
  }

  Future<int?> fetchVersion(PrescriptionDraft draft) async {
    final String? draftId = draft.draftId;
    if (draftId == null) return null;
    try {
      final Map<String, dynamic> data = await _api.getDraft(draftId: draftId);
      final dynamic v = data['version'];
      if (v is int) return v;
      if (v is num) return v.toInt();
      final dynamic nested = data['data'];
      if (nested is Map<String, dynamic>) {
        final dynamic nv = nested['version'];
        if (nv is int) return nv;
        if (nv is num) return nv.toInt();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> reviewDraft(PrescriptionDraft draft) async {
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    final String? draftId = draft.draftId;
    if (draftId == null) {
      _setError('draftNotFound');
      return false;
    }
    try {
      _setLoading(true);
      final int? version = await fetchVersion(draft);
      if (version == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      await _api.reviewDraft(draftId: draftId, version: version);
      final PrescriptionDraft updated = draft.copyWith(
        status: DraftStatus.reviewRequired,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(updated);
      drafts = _replace(updated);
      _setLoading(false);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false);
      await _keepStageWithError(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      await _keepStageWithError(draft, 'reviewFailed');
      _setError('reviewFailed');
      return false;
    }
  }

  Future<bool> confirmDraft(PrescriptionDraft draft) async {
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    final String? draftId = draft.draftId;
    if (draftId == null) {
      _setError('draftNotFound');
      return false;
    }
    try {
      _setLoading(true);
      final int? version = await fetchVersion(draft);
      if (version == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      final Map<String, dynamic> confirmed = await _api.confirmDraft(
        draftId: draftId,
        version: version,
        requestId: draft.requestId,
      );
      final String? status = _extractStatus(confirmed);
      final PrescriptionDraft updated = draft.copyWith(
        status: status == 'confirmed' || status == 'saved'
            ? DraftStatus.saved
            : DraftStatus.reviewRequired,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(updated);
      drafts = _replace(updated);
      _setLoading(false);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false);
      await _keepStageWithError(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      await _keepStageWithError(draft, 'confirmFailed');
      _setError('confirmFailed');
      return false;
    }
  }

  Future<bool> reviewAndConfirm(PrescriptionDraft draft) async {
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    final String? draftId = draft.draftId;
    if (draftId == null) {
      _setError('draftNotFound');
      return false;
    }
    try {
      _setLoading(true);
      final int? version = await fetchVersion(draft);
      if (version == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      await _api.reviewDraft(draftId: draftId, version: version);
      final int? reviewedVersion = await fetchVersion(draft);
      final int confirmVersion = reviewedVersion ?? version;
      final Map<String, dynamic> confirmed = await _api.confirmDraft(
        draftId: draftId,
        version: confirmVersion,
        requestId: draft.requestId,
      );
      final String? status = _extractStatus(confirmed);
      final PrescriptionDraft updated = draft.copyWith(
        status: status == 'confirmed' || status == 'saved'
            ? DraftStatus.saved
            : DraftStatus.reviewRequired,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(updated);
      drafts = _replace(updated);
      _setLoading(false);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false);
      await _keepStageWithError(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      await _keepStageWithError(draft, 'confirmFailed');
      _setError('confirmFailed');
      return false;
    }
  }

  Future<bool> retryDraft(PrescriptionDraft draft) async {
    if (draft.status == DraftStatus.saved) return true;
    if (draft.userId.isEmpty || draft.patientId.isEmpty) {
      _setError('profileNotLoaded');
      return false;
    }
    final PrescriptionDraft toRetry = draft.copyWith(
      retryCount: draft.retryCount + 1,
      status: draft.draftId == null
          ? DraftStatus.queued
          : draft.status == DraftStatus.failed
              ? DraftStatus.uploading
              : draft.status,
      updatedAt: DateTime.now(),
      clearError: true,
    );
    await _storage.saveDraft(toRetry);
    drafts = _replace(toRetry);
    notifyListeners();
    if (draft.draftId != null && draft.errorKey == 'reviewFailed') {
      return reviewDraft(toRetry);
    }
    if (draft.draftId != null && draft.errorKey == 'confirmFailed') {
      return confirmDraft(toRetry);
    }
    if (draft.draftId != null && draft.errorKey == 'reviewRequiredFirst') {
      return reviewAndConfirm(toRetry);
    }
    return syncDraft(toRetry);
  }

  Future<void> deleteDraft(PrescriptionDraft draft) async {
    await _storage.deleteDraft(
      userId: draft.userId,
      requestId: draft.requestId,
    );
    if (kIsWeb) await _deleteWebBytes(draft.requestId);
    drafts = drafts.where((d) => d.requestId != draft.requestId).toList();
    notifyListeners();
  }

  List<PrescriptionDraft> _replace(PrescriptionDraft updated) {
    return drafts
        .map((d) => d.requestId == updated.requestId ? updated : d)
        .toList();
  }

  Future<void> _markFailed(
    PrescriptionDraft draft,
    String errorKey,
  ) async {
    if (draft.status == DraftStatus.saved) return;
    final PrescriptionDraft failed = draft.copyWith(
      status: DraftStatus.failed,
      updatedAt: DateTime.now(),
      errorKey: errorKey,
    );
    await _storage.saveDraft(failed);
    drafts = _replace(failed);
    notifyListeners();
  }

  Future<void> _keepStageWithError(
    PrescriptionDraft draft,
    String errorKey,
  ) async {
    if (draft.status == DraftStatus.saved) return;
    final PrescriptionDraft kept = draft.copyWith(
      status: draft.status == DraftStatus.failed
          ? DraftStatus.reviewRequired
          : draft.status,
      updatedAt: DateTime.now(),
      errorKey: errorKey,
    );
    await _storage.saveDraft(kept);
    drafts = _replace(kept);
    notifyListeners();
  }

  String? _extractDraftId(Map<String, dynamic> data) {
    for (final String key in [
      'draft_id',
      'draftId',
      'id',
      'prescription_draft_id',
    ]) {
      final dynamic v = data[key];
      if (v is String && v.isNotEmpty) return v;
      final dynamic nested = data['data'];
      if (nested is Map<String, dynamic>) {
        final dynamic nv = nested[key];
        if (nv is String && nv.isNotEmpty) return nv;
      }
    }
    return null;
  }
}