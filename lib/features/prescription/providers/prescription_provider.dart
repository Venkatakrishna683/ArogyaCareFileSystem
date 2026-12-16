// M1-04 - Provider - UI ki Services ni kaluputhundhi
// Flow: Pick -> Crop -> Private Copy -> Local Draft -> Backend Create
//       -> PUT Image -> GET Version -> Review -> Confirm
// AC7 - Retry ayina ade requestId vadali - kottha ID vaddu

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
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

  void _setLoading(bool v) {
    isLoading = v;
    notifyListeners();
  }

  void _setError(String? key) {
    lastErrorKey = key;
    notifyListeners();
  }

  void clearError() => _setError(null);

  // AC3 + AC4 - App start / Login ayaka - ee user drafts matrame load
  Future<void> loadDrafts(String userId) async {
    drafts = await _storage.loadDraftsForUser(userId);
    notifyListeners();
  }

  // AC4 - SignOut ayithe UI list clear - file matram undali - malli login ayithe vasthundhi
  void clearForSignOut() {
    drafts = [];
    pendingImagePath = null;
    pendingFileSize = 0;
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

      // ✅ FIX - Web lo File(path).length() work avvadu
      // Pick ayina ventane size teesukovali - XFile.length() web lo kuda work avuthundhi
      pendingFileSize = await picked.length();

      // ✅ FIX - Web / Chrome lo crop support ledu - crop chesthe fail avuthundhi
      if (kIsWeb) {
        pendingImagePath = picked.path;
        notifyListeners();
        return pendingImagePath;
      }

      final String? cropped = await _cropper.cropImage(
        sourcePath: picked.path,
        context: context,
      );
      // Crop cancel cheste original photo ne preview lo chupinchu
      pendingImagePath = cropped ?? picked.path;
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
    notifyListeners();
  }

  // F04 Confirm - Private copy + Local draft create - Backend ki inka velladhu
  // AC3 - File ni private folder ki copy chesaka matrame draft create
  Future<PrescriptionDraft?> confirmPending({
    required String userId,
    required String patientId,
  }) async {
    clearError();
    final String? path = pendingImagePath;
    if (path == null) {
      _setError('noImageSelected');
      return null;
    }
    try {
      _setLoading(true);
      final String requestId = _uuid.v4();
      final String privatePath = await _storage.copyToPrivateStorage(
        sourcePath: path,
        requestId: requestId,
      );
      // ✅ FIX - Web lo File(privatePath).length() work avvadu - blob URL kabatti
      // Pick time lo save chesina pendingFileSize ne vadali
      final int size =
          kIsWeb ? pendingFileSize : await File(privatePath).length();
      final String mime = privatePath.toLowerCase().endsWith('.png')
          ? 'image/png'
          : 'image/jpeg';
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

  // M1-03 Sync - Create -> PUT Image -> GET Version
  // DraftId unte create malli cheyyakudadhu - AC7
  Future<bool> syncDraft(PrescriptionDraft draft) async {
    clearError();
    try {
      _setLoading(true);
      PrescriptionDraft current = draft;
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
      }

      // Image already upload ayithe malli upload cheyyakudadhu - 409 vasthundhi
      // Status uploading / queued unte matrame upload
      // ✅ FIX - Web lo File(localPath) work avvadu - blob kabatti upload skip
      // Web test lo draft queued/uploading lo ne undali - backend upload mobile lo test cheyyali
      if (!kIsWeb &&
          (current.status == DraftStatus.queued ||
              current.status == DraftStatus.uploading)) {
        await _api.uploadImage(
          draftId: draftId,
          file: File(current.localPath),
          mimeType: current.mimeType,
        );
        current = current.copyWith(
          status: DraftStatus.scanning,
          updatedAt: DateTime.now(),
          clearError: true,
        );
        await _storage.saveDraft(current);
        drafts = _replace(current);
        notifyListeners();
      }

      _setLoading(false);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false);
      await _markFailed(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      await _markFailed(draft, 'uploadFailed');
      _setError('uploadFailed');
      return false;
    }
  }

  // F05 - Status refresh - Backend nunchi version + status teesuko
  Future<int?> fetchVersion(PrescriptionDraft draft) async {
    final String? draftId = draft.draftId;
    if (draftId == null) return null;
    try {
      final Map<String, dynamic> data =
          await _api.getDraft(draftId: draftId);
      final dynamic v = data['version'];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return null;
    } catch (_) {
      return null;
    }
  }

  // F06 - Step 1 - Review matrame - Confirm cheyyadhu
  // Backend: POST /v1/drafts/{draftId}/review {version}
  Future<bool> reviewDraft(PrescriptionDraft draft) async {
    clearError();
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
      await _markFailed(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      _setError('reviewFailed');
      return false;
    }
  }

  // F06 - Step 2 - Confirm matrame - Review ayyaka matrame call cheyyali
  // Backend: POST /v1/drafts/{draftId}/confirm {version + Idempotency-Key = requestId}
  // Review lekunda Confirm chesthe Backend 409 isthundhi
  Future<bool> confirmDraft(PrescriptionDraft draft) async {
    clearError();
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
      final dynamic status = confirmed['status'];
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
      await _markFailed(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      _setError('confirmFailed');
      return false;
    }
  }

  // Review -> Confirm - Backend rule: Review lekunda Confirm chesthe 409
  Future<bool> reviewAndConfirm(PrescriptionDraft draft) async {
    clearError();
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
      // Review tarvatha version marochu - malli GET cheyyali
      final int? reviewedVersion = await fetchVersion(draft);
      final int confirmVersion = reviewedVersion ?? version;
      final Map<String, dynamic> confirmed = await _api.confirmDraft(
        draftId: draftId,
        version: confirmVersion,
        requestId: draft.requestId,
      );
      final dynamic status = confirmed['status'];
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
      await _markFailed(draft, e.errorKey);
      _setError(e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false);
      _setError('confirmFailed');
      return false;
    }
  }

  // AC7 - Retry - Ade requestId tho - kottha draft create cheyyakudadhu
  Future<bool> retryDraft(PrescriptionDraft draft) async {
    final PrescriptionDraft toRetry = draft.copyWith(
      retryCount: draft.retryCount + 1,
      status: DraftStatus.queued,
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
    final PrescriptionDraft failed = draft.copyWith(
      status: DraftStatus.failed,
      updatedAt: DateTime.now(),
      errorKey: errorKey,
    );
    await _storage.saveDraft(failed);
    drafts = _replace(failed);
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
      // Backend konni sarlu nested data lo isthundhi
      final dynamic nested = data['data'];
      if (nested is Map<String, dynamic>) {
        final dynamic nv = nested[key];
        if (nv is String && nv.isNotEmpty) return nv;
      }
    }
    return null;
  }
}