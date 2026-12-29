import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../models/prescription_draft.dart';
import '../services/crop_service.dart';
import '../services/draft_api_service.dart';
import '../services/draft_storage_service.dart';
import '../services/picker_service.dart';

class PrescriptionProvider extends ChangeNotifier {
  PrescriptionProvider({
    PrescriptionPickerService? picker,
    PrescriptionCropService? cropper,
    DraftStorageService? storage,
    DraftApiService? api,
    Uuid? uuid,
    bool? isWeb,
  })  : _picker = picker ?? PrescriptionPickerService(),
        _cropper = cropper ?? PrescriptionCropService(),
        _storage = storage ?? DraftStorageService(),
        _api = api ?? DraftApiService(),
        _uuid = uuid ?? const Uuid(),
        _isWeb = isWeb ?? kIsWeb;

  final PrescriptionPickerService _picker;
  final PrescriptionCropService _cropper;
  final DraftStorageService _storage;
  final DraftApiService _api;
  final Uuid _uuid;
  final bool _isWeb;
  final Set<String> _inFlightRequestIds = <String>{};
  int _generation = 0;
  int _loadGeneration = 0;
  int _draftsRevision = 0;
  String? _activeUserId;

  List<PrescriptionDraft> drafts = [];
  bool isLoading = false;
  String? lastErrorKey;
  String? pendingImagePath;
  int pendingFileSize = 0;
  Uint8List? pendingBytes;
  String? pendingMimeType;

  bool _isCurrent(int generation, [String? userId]) =>
      generation == _generation && (userId == null || _activeUserId == userId);

  void _setLoading(bool v, {int? generation}) {
    if (generation != null && !_isCurrent(generation)) return;
    isLoading = v;
    notifyListeners();
  }

  void _setError(String? key) {
    lastErrorKey = key;
    notifyListeners();
  }

  void clearError() => _setError(null);

  String _operationKey(String userId, String requestId) => '$userId:$requestId';

  bool _beginOperation(String userId, String requestId) {
    final String key = _operationKey(userId, requestId);
    if (_inFlightRequestIds.contains(key)) return false;
    _inFlightRequestIds.add(key);
    return true;
  }

  void _endOperation(String userId, String requestId) {
    _inFlightRequestIds.remove(_operationKey(userId, requestId));
  }

  bool isOperationInFlight(String userId, String requestId) =>
      _inFlightRequestIds.contains(_operationKey(userId, requestId));

  void _setDrafts(List<PrescriptionDraft> value) {
    drafts = value;
    _draftsRevision++;
  }

  bool _shouldSyncOnLoad(PrescriptionDraft draft) {
    if (draft.status == DraftStatus.queued ||
        draft.status == DraftStatus.uploading) {
      return true;
    }
    return draft.status == DraftStatus.scanning &&
        DateTime.now().difference(draft.updatedAt) >=
            const Duration(minutes: 1);
  }

  String? _mimeForPath(String path) {
    final String lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    return null;
  }

  Future<Uint8List?> loadWebImageBytes(String requestId) =>
      _storage.loadWebImageBytes(requestId, userId: _activeUserId);

  Future<void> _deleteWebBytes(String requestId, String userId) =>
      _storage.deleteWebImageBytes(requestId, userId: userId);

  Future<void> loadDrafts(String userId) async {
    final String? requestedUserId = userId.isEmpty ? null : userId;
    final bool accountChanged = _activeUserId != requestedUserId;
    if (accountChanged) {
      _generation++;
      _activeUserId = requestedUserId;
      pendingImagePath = null;
      pendingFileSize = 0;
      pendingBytes = null;
      pendingMimeType = null;
      lastErrorKey = null;
      isLoading = false;
      _setDrafts([]);
      notifyListeners();
    }
    final int generation = _generation;
    final int loadGeneration = ++_loadGeneration;
    if (userId.isEmpty) {
      _setDrafts([]);
      notifyListeners();
      return;
    }
    final int draftsRevision = _draftsRevision;
    late final List<PrescriptionDraft> loaded;
    try {
      loaded = await _storage.loadDraftsForUser(userId);
    } on StorageException catch (e) {
      if (_isCurrent(generation, userId) && loadGeneration == _loadGeneration) {
        _setError(e.errorKey);
      }
      return;
    } catch (_) {
      if (_isCurrent(generation, userId) && loadGeneration == _loadGeneration) {
        _setError('storageFailed');
      }
      return;
    }
    if (!_isCurrent(generation, userId) ||
        loadGeneration != _loadGeneration ||
        draftsRevision != _draftsRevision) {
      return;
    }
    _setDrafts(loaded);
    notifyListeners();
    await _recoverLostPickerData(generation);
    if (!_isCurrent(generation, userId) || loadGeneration != _loadGeneration) {
      return;
    }
    for (final PrescriptionDraft loadedDraft in loaded) {
      if (!_isCurrent(generation, userId)) return;
      final int currentIndex = drafts.indexWhere(
        (PrescriptionDraft draft) =>
            draft.userId == userId && draft.requestId == loadedDraft.requestId,
      );
      if (currentIndex < 0) continue;
      final PrescriptionDraft current = drafts[currentIndex];
      if (_shouldSyncOnLoad(current)) {
        await syncDraft(current);
      }
    }
  }

  Future<void> _recoverLostPickerData(int generation) async {
    if (_isWeb) return;
    try {
      final XFile? lost = await _picker.retrieveLostData();
      if (!_isCurrent(generation)) return;
      if (lost == null) return;
      final String? mime = _mimeForPath(lost.path) ?? _mimeForPath(lost.name);
      if (mime == null) {
        _setError('invalidFile');
        return;
      }
      pendingMimeType = mime;
      pendingFileSize = await lost.length();
      if (!_isCurrent(generation)) return;
      pendingImagePath = lost.path;
      notifyListeners();
    } on PickerException catch (e) {
      if (_isCurrent(generation)) _setError(e.errorKey);
    } catch (_) {
      if (_isCurrent(generation)) _setError('pickerFailed');
    }
  }

  Future<void> clearForSignOut() async {
    // Invalidate work before clearing memory. Any network/storage continuation
    // from the previous account must not publish state into the new session.
    _generation++;
    _activeUserId = null;
    _setDrafts([]);
    pendingImagePath = null;
    pendingFileSize = 0;
    pendingBytes = null;
    pendingMimeType = null;
    lastErrorKey = null;
    isLoading = false;
    _loadGeneration++;
    notifyListeners();
    // Keep persisted draft metadata and image bytes so the same account can
    // resume its offline work after signing in again.
  }

  Future<String?> pickAndCrop({
    required bool fromCamera,
    required BuildContext context,
    required String cropTitle,
  }) async {
    if (_activeUserId == null) return null;
    final int generation = _generation;
    clearError();
    try {
      final XFile? picked = fromCamera
          ? await _picker.pickFromCamera()
          : await _picker.pickFromGallery();
      if (!_isCurrent(generation)) return null;
      if (picked == null) return null;
      final String? mime =
          _mimeForPath(picked.name) ?? _mimeForPath(picked.path);
      if (mime == null) {
        _setError('invalidFile');
        return null;
      }
      pendingMimeType = mime;
      if (!context.mounted) return null;
      final String? cropped = await _cropper.cropImage(
        sourcePath: picked.path,
        context: context,
        title: cropTitle,
      );
      if (!_isCurrent(generation)) return null;
      pendingImagePath = cropped ?? picked.path;
      pendingMimeType = cropped == null ? mime : 'image/jpeg';
      if (_isWeb) {
        pendingBytes = await XFile(pendingImagePath!).readAsBytes();
        if (!_isCurrent(generation)) return null;
        pendingFileSize = pendingBytes!.length;
        if (pendingBytes!.isEmpty) {
          _clearPendingSelection();
          _setError('invalidFile');
          return null;
        }
        if (pendingFileSize > PrescriptionPickerService.maxFileSize) {
          _clearPendingSelection();
          _setError('fileTooLarge');
          return null;
        }
      } else {
        pendingFileSize = await XFile(pendingImagePath!).length();
        if (!_isCurrent(generation)) return null;
        if (pendingFileSize > PrescriptionPickerService.maxFileSize) {
          _clearPendingSelection();
          _setError('fileTooLarge');
          return null;
        }
      }
      notifyListeners();
      return pendingImagePath;
    } on PickerException catch (e) {
      if (_isCurrent(generation)) _setError(e.errorKey);
      return null;
    } on CropException catch (e) {
      if (_isCurrent(generation)) _setError(e.errorKey);
      return null;
    } catch (_) {
      if (_isCurrent(generation)) _setError('pickerFailed');
      return null;
    }
  }

  void discardPending() {
    _clearPendingSelection();
    notifyListeners();
  }

  void _clearPendingSelection() {
    pendingImagePath = null;
    pendingFileSize = 0;
    pendingBytes = null;
    pendingMimeType = null;
  }

  Future<PrescriptionDraft?> confirmPending({
    required String userId,
    required String patientId,
  }) async {
    final int generation = _generation;
    if (_activeUserId != userId) {
      _setError('profileNotLoaded');
      return null;
    }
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
    final String requestId = _uuid.v4();
    bool webImageMayExist = false;
    bool metadataSaved = false;
    String? copiedFilePath;
    try {
      _setLoading(true, generation: generation);
      final String privatePath;
      final int size;
      if (_isWeb) {
        final Uint8List? bytes = pendingBytes;
        if (bytes == null || bytes.isEmpty) {
          _setLoading(false);
          _setError('noImageSelected');
          return null;
        }
        webImageMayExist = true;
        await _storage.saveWebImageBytes(
          requestId: requestId,
          bytes: bytes,
          userId: userId,
        );
        if (!_isCurrent(generation, userId)) return null;
        privatePath = 'web-private://$requestId';
        size = bytes.length;
      } else {
        privatePath = await _storage.copyToPrivateStorage(
          sourcePath: path,
          requestId: requestId,
          mimeType: mime,
          userId: userId,
        );
        copiedFilePath = privatePath;
        if (!_isCurrent(generation, userId)) return null;
        size = await File(privatePath).length();
        if (!_isCurrent(generation, userId)) return null;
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
      metadataSaved = true;
      if (!_isCurrent(generation, userId)) return null;
      _setDrafts([...drafts, draft]);
      pendingImagePath = null;
      pendingFileSize = 0;
      pendingBytes = null;
      pendingMimeType = null;
      _setLoading(false, generation: generation);
      return draft;
    } on StorageException catch (e) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, userId)) return null;
      _setError(e.errorKey);
      return null;
    } catch (_) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, userId)) return null;
      _setError('draftCreateFailed');
      return null;
    } finally {
      if (webImageMayExist && !metadataSaved) {
        try {
          await _deleteWebBytes(requestId, userId);
        } catch (e) {
          debugPrint('Could not remove uncommitted prescription image: $e');
        }
      }
      if (copiedFilePath != null && !metadataSaved) {
        try {
          final File copiedFile = File(copiedFilePath);
          if (await copiedFile.exists()) await copiedFile.delete();
        } catch (e) {
          debugPrint('Could not remove uncommitted prescription file: $e');
        }
      }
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

  String? _extractOcrStatus(Map<String, dynamic> data) {
    final dynamic ocr = data['ocr'];
    if (ocr is Map<String, dynamic> && ocr['status'] is String) {
      return ocr['status'] as String;
    }
    final dynamic nested = data['data'];
    if (nested is Map<String, dynamic>) return _extractOcrStatus(nested);
    return null;
  }

  String? _extractImagePath(Map<String, dynamic> data) {
    final dynamic direct = data['image_path'];
    if (direct is String && direct.isNotEmpty) return direct;
    final dynamic nested = data['data'];
    if (nested is Map<String, dynamic>) return _extractImagePath(nested);
    return null;
  }

  int? _extractVersion(Map<String, dynamic> data) {
    final dynamic version = data['version'];
    if (version is int) return version;
    if (version is num) return version.toInt();
    final dynamic nested = data['data'];
    if (nested is Map<String, dynamic>) return _extractVersion(nested);
    return null;
  }

  DraftStatus? _mapOcrStatus(String? status) {
    switch (status) {
      case 'queued':
      case 'processing':
        return DraftStatus.scanning;
      case 'draft_ready':
      case 'manual_entry_required':
      case 'superseded':
        return DraftStatus.reviewRequired;
      default:
        return null;
    }
  }

  bool _isSavedServerStatus(String? serverStatus) {
    return serverStatus == 'active' ||
        serverStatus == 'confirmed' ||
        serverStatus == 'saved';
  }

  Future<bool> syncDraft(PrescriptionDraft draft) async {
    final int generation = _generation;
    if (!_isCurrent(generation, draft.userId)) return false;
    if (!_beginOperation(draft.userId, draft.requestId)) return false;
    try {
      // A load can resume after an earlier sync has already advanced this
      // request. Always reconcile against the latest in-memory draft so a
      // stale queued snapshot cannot create or upload it a second time.
      final int currentIndex = drafts.indexWhere(
        (PrescriptionDraft current) =>
            current.userId == draft.userId &&
            current.requestId == draft.requestId,
      );
      final PrescriptionDraft current =
          currentIndex < 0 ? draft : drafts[currentIndex];
      return await _syncDraft(current, generation);
    } finally {
      _endOperation(draft.userId, draft.requestId);
    }
  }

  Future<bool> _syncDraft(PrescriptionDraft draft, int generation) async {
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    if (draft.userId.isEmpty || draft.patientId.isEmpty) {
      _setError('profileNotLoaded');
      return false;
    }
    PrescriptionDraft current = draft;
    try {
      _setLoading(true, generation: generation);
      String? draftId = current.draftId;
      if (draftId == null) {
        final Map<String, dynamic> created = await _api.createDraft(
          patientId: current.patientId,
          requestId: current.requestId,
        );
        if (!_isCurrent(generation, current.userId)) return false;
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
        if (!_isCurrent(generation, current.userId)) return false;
        _setDrafts(_replace(current));
        notifyListeners();
      } else {
        final Map<String, dynamic> server = await _api.getDraft(
          draftId: draftId,
          includeOcr: true,
        );
        if (!_isCurrent(generation, current.userId)) return false;
        final String? serverStatus = _extractStatus(server);
        if (_isSavedServerStatus(serverStatus)) {
          current = current.copyWith(
            status: DraftStatus.saved,
            updatedAt: DateTime.now(),
            clearError: true,
          );
          await _storage.saveDraft(current);
          if (!_isCurrent(generation, current.userId)) return false;
          _setDrafts(_replace(current));
          notifyListeners();
          _setLoading(false);
          return true;
        }
        final String? serverOcrStatus = _extractOcrStatus(server);
        final DraftStatus? ocrStatus = _mapOcrStatus(serverOcrStatus);
        if (ocrStatus != null) {
          return await _persistStage(current, ocrStatus, generation);
        }
        if (_extractImagePath(server) != null) {
          if (serverOcrStatus == 'not_started') {
            return await _startAndPersistOcr(
              current,
              current.draftId,
              generation,
            );
          }
          return await _persistStage(current, DraftStatus.scanning, generation);
        }
        if (current.status == DraftStatus.scanning) {
          return await _persistStage(current, DraftStatus.scanning, generation);
        }
      }
      if (_isWeb) {
        final Uint8List? bytes = await loadWebImageBytes(current.requestId);
        if (!_isCurrent(generation, current.userId)) return false;
        if (bytes == null || bytes.isEmpty) {
          throw const DraftApiException('imageNotFound');
        }
        await _api.uploadImageBytes(
          draftId: draftId,
          bytes: bytes,
          mimeType: current.mimeType,
        );
        if (!_isCurrent(generation, current.userId)) return false;
      } else {
        await _api.uploadImage(
          draftId: draftId,
          file: File(current.localPath),
          mimeType: current.mimeType,
        );
        if (!_isCurrent(generation, current.userId)) return false;
      }
      return await _startAndPersistOcr(current, draftId, generation);
    } on StorageException catch (e) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, current.userId)) return false;
      _setError(e.errorKey);
      return false;
    } on DraftApiException catch (e) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, current.userId)) return false;
      if (e.errorKey == 'imageAlreadyUploaded') {
        if (_isStaleFailure(current)) return false;
        try {
          return await _reconcileUploadedDraft(current, generation);
        } on StorageException catch (storageError) {
          if (_isCurrent(generation, current.userId)) {
            _setError(storageError.errorKey);
          }
          return false;
        } on DraftApiException catch (ocrError) {
          final String? storageError =
              await _markFailed(current, ocrError.errorKey, generation);
          if (_isCurrent(generation, current.userId)) {
            _setError(storageError ?? ocrError.errorKey);
          }
          return false;
        } catch (_) {
          final String? storageError =
              await _markFailed(current, 'uploadFailed', generation);
          if (_isCurrent(generation, current.userId)) {
            _setError(storageError ?? 'uploadFailed');
          }
          return false;
        }
      }
      if (_isStaleFailure(current)) return false;
      final String? storageError =
          await _markFailed(current, e.errorKey, generation);
      if (!_isCurrent(generation, current.userId)) return false;
      _setError(storageError ?? e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, current.userId)) return false;
      if (_isStaleFailure(current)) return false;
      final String? storageError =
          await _markFailed(current, 'uploadFailed', generation);
      if (!_isCurrent(generation, current.userId)) return false;
      _setError(storageError ?? 'uploadFailed');
      return false;
    }
  }

  Future<bool> _startAndPersistOcr(
    PrescriptionDraft draft,
    String? draftId,
    int generation,
  ) async {
    if (draftId == null || !_isCurrent(generation, draft.userId)) return false;
    final Map<String, dynamic> server = await _api.getDraft(
      draftId: draftId,
      includeOcr: true,
    );
    if (!_isCurrent(generation, draft.userId)) return false;
    final String? ocrStatus = _extractOcrStatus(server);
    final DraftStatus? currentStage = _mapOcrStatus(ocrStatus);
    if (currentStage != null) {
      return _persistStage(draft, currentStage, generation);
    }
    if (ocrStatus != 'not_started') {
      return _persistStage(draft, DraftStatus.scanning, generation);
    }
    final int? version = _extractVersion(server);
    if (version == null) {
      throw const DraftApiException('draftFetchFailed');
    }
    await _api.startOcr(
      draftId: draftId,
      version: version,
      requestId: draft.requestId,
    );
    if (!_isCurrent(generation, draft.userId)) return false;
    final Map<String, dynamic> projection = await _api.getDraft(
      draftId: draftId,
      includeOcr: true,
    );
    if (!_isCurrent(generation, draft.userId)) return false;
    final DraftStatus status =
        _mapOcrStatus(_extractOcrStatus(projection)) ?? DraftStatus.scanning;
    return _persistStage(draft, status, generation);
  }

  Future<bool> _reconcileUploadedDraft(
    PrescriptionDraft draft,
    int generation,
  ) async {
    final String? draftId = draft.draftId;
    if (draftId == null || !_isCurrent(generation, draft.userId)) return false;
    final Map<String, dynamic> server = await _api.getDraft(
      draftId: draftId,
      includeOcr: true,
    );
    if (!_isCurrent(generation, draft.userId)) return false;
    if (_isSavedServerStatus(_extractStatus(server))) {
      return _persistStage(draft, DraftStatus.saved, generation);
    }
    final String? ocrStatus = _extractOcrStatus(server);
    final DraftStatus? stage = _mapOcrStatus(ocrStatus);
    if (stage != null) return _persistStage(draft, stage, generation);
    if (_extractImagePath(server) != null && ocrStatus == 'not_started') {
      return _startAndPersistOcr(draft, draftId, generation);
    }
    return _persistStage(draft, DraftStatus.scanning, generation);
  }

  Future<bool> _persistStage(
    PrescriptionDraft draft,
    DraftStatus status,
    int generation,
  ) async {
    if (!_isCurrent(generation, draft.userId)) return false;
    final PrescriptionDraft updated = draft.copyWith(
      status: status,
      updatedAt: DateTime.now(),
      clearError: true,
    );
    await _storage.saveDraft(updated);
    if (!_isCurrent(generation, draft.userId)) return false;
    _setDrafts(_replace(updated));
    notifyListeners();
    _setLoading(false, generation: generation);
    return true;
  }

  Future<int?> fetchVersion(PrescriptionDraft draft) async {
    final int generation = _generation;
    if (!_isCurrent(generation, draft.userId)) return null;
    final String? draftId = draft.draftId;
    if (draftId == null) return null;
    try {
      final Map<String, dynamic> data = await _api.getDraft(draftId: draftId);
      if (!_isCurrent(generation, draft.userId)) return null;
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
    if (!_isCurrent(_generation, draft.userId)) return false;
    if (!_beginOperation(draft.userId, draft.requestId)) return false;
    try {
      return await _reviewDraft(draft);
    } finally {
      _endOperation(draft.userId, draft.requestId);
    }
  }

  Future<bool> _reviewDraft(PrescriptionDraft draft) async {
    final int generation = _generation;
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    final String? draftId = draft.draftId;
    if (draftId == null) {
      _setError('draftNotFound');
      return false;
    }
    try {
      _setLoading(true, generation: generation);
      final int? version = await fetchVersion(draft);
      if (version == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      await _api.reviewDraft(draftId: draftId, version: version);
      if (!_isCurrent(generation, draft.userId)) return false;
      final PrescriptionDraft updated = draft.copyWith(
        status: DraftStatus.reviewRequired,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(updated);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setDrafts(_replace(updated));
      _setLoading(false, generation: generation);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (_isStaleFailure(draft)) return false;
      final String? storageError =
          await _keepStageWithError(draft, e.errorKey, generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setError(storageError ?? e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (_isStaleFailure(draft)) return false;
      final String? storageError =
          await _keepStageWithError(draft, 'reviewFailed', generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setError(storageError ?? 'reviewFailed');
      return false;
    }
  }

  Future<bool> confirmDraft(PrescriptionDraft draft) async {
    if (!_isCurrent(_generation, draft.userId)) return false;
    if (!_beginOperation(draft.userId, draft.requestId)) return false;
    try {
      return await _confirmDraft(draft);
    } finally {
      _endOperation(draft.userId, draft.requestId);
    }
  }

  Future<bool> _confirmDraft(PrescriptionDraft draft) async {
    final int generation = _generation;
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    final String? draftId = draft.draftId;
    if (draftId == null) {
      _setError('draftNotFound');
      return false;
    }
    try {
      _setLoading(true, generation: generation);
      final int? version = await fetchVersion(draft);
      if (version == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      await _api.confirmDraft(
        draftId: draftId,
        version: version,
        requestId: draft.requestId,
      );
      if (!_isCurrent(generation, draft.userId)) return false;
      final PrescriptionDraft updated = draft.copyWith(
        status: DraftStatus.saved,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(updated);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setDrafts(_replace(updated));
      _setLoading(false, generation: generation);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (_isStaleFailure(draft)) return false;
      final String? storageError =
          await _keepStageWithError(draft, e.errorKey, generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setError(storageError ?? e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (_isStaleFailure(draft)) return false;
      final String? storageError =
          await _keepStageWithError(draft, 'confirmFailed', generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setError(storageError ?? 'confirmFailed');
      return false;
    }
  }

  Future<bool> reviewAndConfirm(PrescriptionDraft draft) async {
    if (!_isCurrent(_generation, draft.userId)) return false;
    if (!_beginOperation(draft.userId, draft.requestId)) return false;
    try {
      return await _reviewAndConfirm(draft);
    } finally {
      _endOperation(draft.userId, draft.requestId);
    }
  }

  Future<bool> _reviewAndConfirm(PrescriptionDraft draft) async {
    final int generation = _generation;
    clearError();
    if (draft.status == DraftStatus.saved) return true;
    final String? draftId = draft.draftId;
    if (draftId == null) {
      _setError('draftNotFound');
      return false;
    }
    try {
      _setLoading(true, generation: generation);
      final int? version = await fetchVersion(draft);
      if (version == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      await _api.reviewDraft(draftId: draftId, version: version);
      if (!_isCurrent(generation, draft.userId)) return false;
      final int? reviewedVersion = await fetchVersion(draft);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (reviewedVersion == null) {
        throw const DraftApiException('draftFetchFailed');
      }
      await _api.confirmDraft(
        draftId: draftId,
        version: reviewedVersion,
        requestId: draft.requestId,
      );
      if (!_isCurrent(generation, draft.userId)) return false;
      final PrescriptionDraft updated = draft.copyWith(
        status: DraftStatus.saved,
        updatedAt: DateTime.now(),
        clearError: true,
      );
      await _storage.saveDraft(updated);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setDrafts(_replace(updated));
      _setLoading(false, generation: generation);
      return true;
    } on DraftApiException catch (e) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (_isStaleFailure(draft)) return false;
      final String? storageError =
          await _keepStageWithError(draft, e.errorKey, generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setError(storageError ?? e.errorKey);
      return false;
    } catch (_) {
      _setLoading(false, generation: generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      if (_isStaleFailure(draft)) return false;
      final String? storageError =
          await _keepStageWithError(draft, 'confirmFailed', generation);
      if (!_isCurrent(generation, draft.userId)) return false;
      _setError(storageError ?? 'confirmFailed');
      return false;
    }
  }

  Future<bool> retryDraft(PrescriptionDraft draft) async {
    final int generation = _generation;
    if (!_isCurrent(generation, draft.userId)) return false;
    if (!_beginOperation(draft.userId, draft.requestId)) return false;
    try {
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
      try {
        await _storage.saveDraft(toRetry);
      } on StorageException catch (e) {
        if (_isCurrent(generation, draft.userId)) _setError(e.errorKey);
        return false;
      } catch (_) {
        if (_isCurrent(generation, draft.userId)) _setError('storageFailed');
        return false;
      }
      if (!_isCurrent(generation, draft.userId)) return false;
      _setDrafts(_replace(toRetry));
      notifyListeners();
      if (draft.draftId != null && draft.errorKey == 'reviewFailed') {
        return await _reviewDraft(toRetry);
      }
      if (draft.draftId != null && draft.errorKey == 'confirmFailed') {
        return await _confirmDraft(toRetry);
      }
      if (draft.draftId != null && draft.errorKey == 'reviewRequiredFirst') {
        return await _reviewAndConfirm(toRetry);
      }
      return await _syncDraft(toRetry, generation);
    } finally {
      _endOperation(draft.userId, draft.requestId);
    }
  }

  Future<void> deleteDraft(PrescriptionDraft draft) async {
    final int generation = _generation;
    if (!_isCurrent(generation, draft.userId)) return;
    await _storage.deleteDraft(
      userId: draft.userId,
      requestId: draft.requestId,
    );
    if (!_isCurrent(generation, draft.userId)) return;
    _setDrafts(drafts
        .where(
          (PrescriptionDraft d) =>
              d.userId != draft.userId || d.requestId != draft.requestId,
        )
        .toList());
    notifyListeners();
  }

  List<PrescriptionDraft> _replace(PrescriptionDraft updated) {
    return drafts
        .map(
          (PrescriptionDraft d) =>
              d.userId == updated.userId && d.requestId == updated.requestId
                  ? updated
                  : d,
        )
        .toList();
  }

  bool _isStaleFailure(PrescriptionDraft draft) {
    for (final PrescriptionDraft current in drafts) {
      if (current.userId != draft.userId ||
          current.requestId != draft.requestId) {
        continue;
      }
      final bool isLaterStage = current.status == DraftStatus.saved ||
          current.status == DraftStatus.scanning ||
          current.status == DraftStatus.reviewRequired;
      if (!isLaterStage) return false;
      return current.status != draft.status ||
          current.updatedAt.isAfter(draft.updatedAt);
    }
    return false;
  }

  Future<String?> _markFailed(
    PrescriptionDraft draft,
    String errorKey,
    int generation,
  ) async {
    if (!_isCurrent(generation, draft.userId)) return null;
    if (draft.status == DraftStatus.saved) return null;
    if (_isStaleFailure(draft)) return null;
    final PrescriptionDraft failed = draft.copyWith(
      status: DraftStatus.failed,
      updatedAt: DateTime.now(),
      errorKey: errorKey,
    );
    try {
      await _storage.saveDraft(failed);
    } on StorageException catch (e) {
      return e.errorKey;
    } catch (_) {
      return 'storageFailed';
    }
    if (!_isCurrent(generation, draft.userId)) return null;
    _setDrafts(_replace(failed));
    notifyListeners();
    return null;
  }

  Future<String?> _keepStageWithError(
    PrescriptionDraft draft,
    String errorKey,
    int generation,
  ) async {
    if (!_isCurrent(generation, draft.userId)) return null;
    if (draft.status == DraftStatus.saved) return null;
    if (_isStaleFailure(draft)) return null;
    final PrescriptionDraft kept = draft.copyWith(
      status: draft.status == DraftStatus.failed
          ? DraftStatus.reviewRequired
          : draft.status,
      updatedAt: DateTime.now(),
      errorKey: errorKey,
    );
    try {
      await _storage.saveDraft(kept);
    } on StorageException catch (e) {
      return e.errorKey;
    } catch (_) {
      return 'storageFailed';
    }
    if (!_isCurrent(generation, draft.userId)) return null;
    _setDrafts(_replace(kept));
    notifyListeners();
    return null;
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
