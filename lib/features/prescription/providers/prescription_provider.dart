// M1-04 - Provider - UI ki Services ni kaluputhundhi
// Flow: Pick -> Crop -> Private Copy -> Local Draft -> Backend Create
//       -> PUT Image -> GET Version -> Review -> Confirm
// AC7 - Retry ayina ade requestId vadali - kottha ID vaddu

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

  // ✅ FIX - Web blob path ki extension undadhu
  // Pick chesinappude picked.name nunchi mime save chesukovali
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

  // Backend only PNG / JPEG / WEBP accept chesthundhi
  String? _mimeForPath(String path) {
    final String lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    return null;
  }

  // ✅ FIX Comment 2 - Web bytes persist cheyyali, blob URL kaadhu
  // Reload ayina requestId tho bytes recover avuthayi - AC3
  String _webImageKey(String requestId) => 'web_image_$requestId';

  Future<void> _saveWebBytes(String requestId, Uint8List bytes) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_webImageKey(requestId), base64Encode(bytes));
  }

  Future<Uint8List?> _loadWebBytes(String requestId) async {
    final prefs = await SharedPreferences.getInstance();
    final String? encoded = prefs.getString(_webImageKey(requestId));
    if (encoded == null || encoded.isEmpty) return null;
    return base64Decode(encoded);
  }

  Future<void> _deleteWebBytes(String requestId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_webImageKey(requestId));
  }

  // AC3 + AC4 - App start / Login ayaka - ee user drafts matrame load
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
    } catch (_) {
      // Recovery fail ayina app crash avvakudadhu
    }
  }

  // AC4 - SignOut ayithe UI list clear
  void clearForSignOut() {
    drafts = [];
    pendingImagePath = null;
    pendingFileSize = 0;
    pendingBytes = null;
    pendingMimeType = null;
    lastErrorKey = null;
    notifyListeners();
  }

  // F04 - Camera / Gallery -> Crop -> Preview kosam path return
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

      // HEIC ni ikkade aapeyyi, .jpg ani marchakudadhu
      final String? mime =
          _mimeForPath(picked.name) ?? _mimeForPath(picked.path);
      if (mime == null) {
        _setError('invalidFile');
        return null;
      }
      pendingMimeType = mime;
      pendingFileSize = await picked.length();

      if (kIsWeb) {
        pendingBytes = await picked.readAsBytes();
        pendingImagePath = picked.path;
        notifyListeners();
        return pendingImagePath;
      }

      final String? cropped = await _cropper.cropImage(
        sourcePath: picked.path,
        context: context,
      );
      pendingImagePath = cropped ?? picked.path;
      // Crop tarvatha extension marithe mime kuda update cheyyi
      pendingMimeType = _mimeForPath(pendingImagePath!) ?? mime;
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

  // F04 Confirm - Private copy + Local draft create
  Future<PrescriptionDraft?> confirmPending({
    required String userId,
    required String patientId,
  }) async {
    clearError();

    // ✅ FIX Comment 3 - Empty IDs tho draft create cheyyakudadhu
    if (userId.isEmpty || patientId.isEmpty) {
      _setError('profileNotLoaded');
      return null;
    }

    final String? path = pendingImagePath;
    if (path == null) {
      _setError('noImageSelected');
      return null;
    }

    // ✅ FIX - Web blob path nunchi mime raadhu, pendingMimeType vadali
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
        // ✅ FIX Comment 2 - Blob URL save cheyyakudadhu
        // Bytes persist chesi stable private key matrame draft lo pettalli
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

  // ✅ FIX Comment 1 - Server status nunchi image already undha telusukovali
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

  // M1-03 Sync - Create -> PUT Image -> GET Version
  Future<bool> syncDraft(PrescriptionDraft draft) async {
    clearError();
    if (draft.status == DraftStatus.saved) return true;

    // ✅ FIX Comment 3 - Empty IDs tho API call cheyyakudadhu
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
        // ✅ FIX Comment 1 - draftId unte mundhu GET cheyyali
        // Retry / review fail / confirm fail appudu ikkade telusthundhi
        // image already server lo undhi ani, malli PUT cheyyakudadhu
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

      // Ikkadiki vacham ante image inka server lo ledhu, upload cheyyali
      if (kIsWeb) {
        // ✅ FIX Comment 2 - Reload tarvatha kuda persisted bytes vasthayi
        final Uint8List? bytes =
            pendingBytes ?? await _loadWebBytes(current.requestId);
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

      // ✅ FIX Comment 1 - imageAlreadyUploaded failure kaadhu
      // Image server lone undhi, draft ni failed cheyyakudadhu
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
      final Map<String, dynamic> data =
          await _api.getDraft(draftId: draftId);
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
      // ✅ FIX Comment 1 - Review fail ayina stage marchakudadhu
      // Failed chesthe retry malli upload ki velthundhi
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
      // ✅ FIX Comment 1 - Confirm fail ayina image malli upload cheyyakudadhu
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

  // ✅ FIX Comment 1 - Retry ante resume, re-upload kaadhu
  Future<bool> retryDraft(PrescriptionDraft draft) async {
    if (draft.status == DraftStatus.saved) return true;

    if (draft.userId.isEmpty || draft.patientId.isEmpty) {
      _setError('profileNotLoaded');
      return false;
    }

    // draftId unte queued ki reset cheyyakudadhu
    // syncDraft() GET chesi server stage nunchi resume chesthundhi
    // draftId lekapothe matrame queued - inka create avvaledhu kabatti
    final PrescriptionDraft toRetry = draft.copyWith(
      retryCount: draft.retryCount + 1,
      status: draft.draftId == null
          ? DraftStatus.queued
          : DraftStatus.uploading,
      updatedAt: DateTime.now(),
      clearError: true,
    );
    await _storage.saveDraft(toRetry);
    drafts = _replace(toRetry);
    notifyListeners();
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

  // ✅ FIX Comment 1 - Review / confirm error ki stage alane unchali
  // Error matrame save cheyyali, status failed cheyyakudadhu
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