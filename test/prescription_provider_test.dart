import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arogya_care_file_system/features/prescription/models/prescription_draft.dart';
import 'package:arogya_care_file_system/features/prescription/providers/prescription_provider.dart';
import 'package:arogya_care_file_system/features/prescription/services/crop_service.dart';
import 'package:arogya_care_file_system/features/prescription/services/draft_api_service.dart';
import 'package:arogya_care_file_system/features/prescription/services/draft_storage_service.dart';
import 'package:arogya_care_file_system/features/prescription/services/picker_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PrescriptionProvider recovery and session safety', () {
    test('loadDrafts resumes queued drafts after restart', () async {
      final PrescriptionDraft queued = _draft();
      final _MemoryStorage storage = _MemoryStorage([queued]);
      final _FakeApi api = _FakeApi();
      final PrescriptionProvider provider = _provider(storage, api);

      await provider.loadDrafts('user-1');

      expect(api.createCalls, 1);
      expect(api.uploadCalls, 1);
      expect(provider.drafts.single.status, DraftStatus.scanning);
      expect(storage.items.single.status, DraftStatus.scanning);
    });

    test('failed drafts wait for a manual retry after reconnect', () async {
      final PrescriptionDraft failed = _draft().copyWith(
        status: DraftStatus.failed,
        errorKey: 'uploadFailed',
      );
      final _MemoryStorage storage = _MemoryStorage([failed]);
      final _FakeApi api = _FakeApi();
      final PrescriptionProvider provider = _provider(storage, api);

      await provider.loadDrafts('user-1');

      expect(api.createCalls, 0);
      expect(api.uploadCalls, 0);
      expect(provider.drafts.single.status, DraftStatus.failed);

      expect(await provider.retryDraft(provider.drafts.single), isTrue);
      expect(api.createCalls, 1);
      expect(api.uploadCalls, 1);
      expect(api.ocrStartCalls, 1);
      expect(provider.drafts.single.status, DraftStatus.scanning);
    });

    test('loadDrafts resumes persisted uploading drafts after restart',
        () async {
      final PrescriptionDraft uploading = _draft(
        status: DraftStatus.uploading,
        draftId: 'server-draft',
      );
      final _MemoryStorage storage = _MemoryStorage([uploading]);
      final _FakeApi api = _FakeApi();
      final PrescriptionProvider provider = _provider(storage, api);

      await provider.loadDrafts('user-1');

      expect(api.createCalls, 0);
      expect(api.getCalls, 3);
      expect(api.uploadCalls, 1);
      expect(api.ocrStartCalls, 1);
      expect(provider.drafts.single.status, DraftStatus.scanning);
    });

    test('loadDrafts maps completed server OCR to review required', () async {
      final PrescriptionDraft scanning = _draft(
        status: DraftStatus.scanning,
        draftId: 'server-draft',
      ).copyWith(
          updatedAt: DateTime.now().subtract(const Duration(minutes: 2)));
      final _MemoryStorage storage = _MemoryStorage([scanning]);
      final _FakeApi api = _FakeApi()
        ..hasUploadedImage = true
        ..ocrStatus = 'draft_ready';
      final PrescriptionProvider provider = _provider(storage, api);

      await provider.loadDrafts('user-1');

      expect(api.uploadCalls, 0);
      expect(api.ocrStartCalls, 0);
      expect(provider.drafts.single.status, DraftStatus.reviewRequired);
    });

    test('recent scanning drafts do not poll again on every resume', () async {
      final PrescriptionDraft scanning = _draft(
        status: DraftStatus.scanning,
        draftId: 'server-draft',
      );
      final _FakeApi api = _FakeApi()..hasUploadedImage = true;
      final PrescriptionProvider provider =
          _provider(_MemoryStorage([scanning]), api);

      await provider.loadDrafts('user-1');

      expect(api.getCalls, 0);
      expect(api.ocrStartCalls, 0);
    });

    test('scanning recovery polls status without restarting queued OCR',
        () async {
      final PrescriptionDraft scanning = _draft(
        status: DraftStatus.scanning,
        draftId: 'server-draft',
      ).copyWith(
          updatedAt: DateTime.now().subtract(const Duration(minutes: 2)));
      final _FakeApi api = _FakeApi()
        ..hasUploadedImage = true
        ..ocrStatus = 'processing';
      final PrescriptionProvider provider =
          _provider(_MemoryStorage([scanning]), api);

      await provider.loadDrafts('user-1');

      expect(api.getCalls, 1);
      expect(api.uploadCalls, 0);
      expect(api.ocrStartCalls, 0);
      expect(provider.drafts.single.status, DraftStatus.scanning);
    });

    test('concurrent reload does not duplicate a resumed upload', () async {
      final PrescriptionDraft queued = _draft();
      final _MemoryStorage storage = _MemoryStorage([queued]);
      final _FakeApi api = _FakeApi()..createGate = Completer<void>();
      final _FakePicker picker = _FakePicker(pauseSecondRetrieve: true);
      final PrescriptionProvider provider =
          _provider(storage, api, picker: picker);

      final Future<void> firstLoad = provider.loadDrafts('user-1');
      await api.createStarted.future;
      final Future<void> secondLoad = provider.loadDrafts('user-1');
      await picker.secondRetrieveStarted.future;
      api.createGate!.complete();
      await firstLoad;
      picker.releaseSecondRetrieve.complete();
      await secondLoad;

      expect(api.createCalls, 1);
      expect(api.uploadCalls, 1);
    });

    test('stale storage snapshot cannot revert a completed upload', () async {
      final _SnapshotBlockingStorage storage = _SnapshotBlockingStorage([]);
      final _FakeApi api = _FakeApi()..createGate = Completer<void>();
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');
      final PrescriptionDraft queued = _draft();
      storage.items = [queued];
      provider.drafts = [queued];

      final Future<bool> sync = provider.syncDraft(queued);
      await api.createStarted.future;
      storage.blockNextLoad = true;
      final Future<void> load = provider.loadDrafts('user-1');
      await storage.blockedLoadStarted.future;

      api.createGate!.complete();
      expect(await sync, isTrue);
      storage.releaseBlockedLoad.complete();
      await load;

      expect(provider.drafts.single.status, DraftStatus.scanning);
      expect(storage.items.single.status, DraftStatus.scanning);
      expect(api.createCalls, 1);
      expect(api.uploadCalls, 1);
    });

    test('stale review failure cannot replace a saved draft', () async {
      final PrescriptionDraft review = _draft(
        status: DraftStatus.reviewRequired,
        draftId: 'server-draft',
      );
      final _MemoryStorage storage = _MemoryStorage([review]);
      final _FakeApi api = _FakeApi()
        ..reviewError = const DraftApiException('reviewFailed');
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');
      final PrescriptionDraft saved = review.copyWith(
        status: DraftStatus.saved,
        updatedAt: DateTime.now().add(const Duration(seconds: 1)),
      );
      provider.drafts = [saved];
      storage.items = [saved];
      storage.saveCalls = 0;

      expect(await provider.reviewDraft(review), isFalse);

      expect(provider.drafts.single.status, DraftStatus.saved);
      expect(storage.items.single.status, DraftStatus.saved);
      expect(storage.saveCalls, 0);
      expect(provider.lastErrorKey, isNull);
    });

    test('sign-out invalidates an in-flight request without persisting it',
        () async {
      final _MemoryStorage storage = _MemoryStorage([]);
      storage.webImages['request-1'] = Uint8List.fromList([1, 2, 3]);
      final _FakeApi api = _FakeApi()..createGate = Completer<void>();
      final PrescriptionProvider provider =
          _provider(storage, api, isWeb: true);
      await provider.loadDrafts('user-1');
      final PrescriptionDraft queued = _draft();
      storage.items = [queued];
      provider.drafts = [queued];

      final Future<bool> sync = provider.syncDraft(queued);
      await api.createStarted.future;
      await provider.clearForSignOut();
      api.createGate!.complete();

      expect(await sync, isFalse);
      expect(provider.drafts, isEmpty);
      expect(storage.items.single.requestId, queued.requestId);
      expect(storage.items.single.status, DraftStatus.queued);
      expect(
        (await provider.loadWebImageBytes(queued.requestId))?.toList(),
        [1, 2, 3],
      );
    });

    test('account switch invalidates an old account upload', () async {
      final PrescriptionDraft queued = _draft();
      final PrescriptionDraft otherAccount =
          _draft(userId: 'user-2', status: DraftStatus.saved);
      final _MemoryStorage storage = _MemoryStorage([]);
      final _FakeApi api = _FakeApi()..createGate = Completer<void>();
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');
      storage.items = [queued, otherAccount];
      provider.drafts = [queued];

      final Future<bool> sync = provider.syncDraft(queued);
      await api.createStarted.future;
      await provider.loadDrafts('user-2');
      api.createGate!.complete();

      expect(await sync, isFalse);
      expect(provider.drafts.single.userId, 'user-2');
      expect(storage.items.first.status, DraftStatus.queued);
      expect(api.uploadCalls, 0);
    });

    test('late load from a previous account cannot replace the new account',
        () async {
      final PrescriptionDraft oldAccount =
          _draft(userId: 'user-1', status: DraftStatus.saved);
      final PrescriptionDraft newAccount =
          _draft(userId: 'user-2', status: DraftStatus.saved);
      final _BlockingStorage storage = _BlockingStorage(oldAccount, newAccount);
      final PrescriptionProvider provider = _provider(storage, _FakeApi());

      final Future<void> oldLoad = provider.loadDrafts('user-1');
      await storage.oldLoadStarted.future;
      await provider.loadDrafts('user-2');
      storage.releaseOldLoad.complete();
      await oldLoad;

      expect(provider.drafts.single.userId, 'user-2');
      expect(provider.drafts.single.requestId, newAccount.requestId);
    });

    test('same-account reload does not invalidate an in-flight upload',
        () async {
      final _MemoryStorage storage = _MemoryStorage([]);
      final _FakeApi api = _FakeApi()..createGate = Completer<void>();
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');
      final PrescriptionDraft queued = _draft();
      storage.items = [queued];
      provider.drafts = [queued];

      final Future<bool> sync = provider.syncDraft(queued);
      await api.createStarted.future;
      await provider.loadDrafts('user-1');
      api.createGate!.complete();

      expect(await sync, isTrue);
      expect(provider.drafts.single.status, DraftStatus.scanning);
    });

    test('web retry uploads bytes for its draft, not pending capture bytes',
        () async {
      final PrescriptionDraft uploading = _draft(
        status: DraftStatus.uploading,
        draftId: 'server-draft',
      );
      final _MemoryStorage storage = _MemoryStorage([]);
      storage.webImages['request-1'] = Uint8List.fromList([1, 2, 3]);
      final _FakeApi api = _FakeApi();
      final PrescriptionProvider provider =
          _provider(storage, api, isWeb: true);
      await provider.loadDrafts('user-1');
      storage.items = [uploading];
      provider.drafts = [uploading];
      provider.pendingBytes = Uint8List.fromList([9, 9]);

      expect(await provider.retryDraft(uploading), isTrue);

      expect(api.uploadedBytes, [1, 2, 3]);
      expect(provider.pendingBytes?.toList(), [9, 9]);
    });

    test('retry resumes a failed upload with the same server draft', () async {
      final PrescriptionDraft queued = _draft();
      final _MemoryStorage storage = _MemoryStorage([queued]);
      final _FakeApi api = _FakeApi()
        ..uploadError = const DraftApiException('uploadFailed');
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');

      expect(provider.drafts.single.status, DraftStatus.failed);
      final String? draftId = provider.drafts.single.draftId;
      api.uploadError = null;

      expect(await provider.retryDraft(provider.drafts.single), isTrue);

      expect(api.createCalls, 1);
      expect(api.uploadCalls, 2);
      expect(provider.drafts.single.draftId, draftId);
      expect(provider.drafts.single.status, DraftStatus.scanning);
    });

    test('manual create retry keeps the draft requestId', () async {
      final PrescriptionDraft queued = _draft();
      final _MemoryStorage storage = _MemoryStorage([queued]);
      final _FakeApi api = _FakeApi()
        ..createError = const DraftApiException('networkError');
      final PrescriptionProvider provider = _provider(storage, api);

      await provider.loadDrafts('user-1');
      expect(provider.drafts.single.status, DraftStatus.failed);

      api.createError = null;
      expect(await provider.retryDraft(provider.drafts.single), isTrue);

      expect(api.createRequestIds, [queued.requestId, queued.requestId]);
      expect(provider.drafts.single.status, DraftStatus.scanning);
    });

    test('confirmation advances a reviewed draft to saved', () async {
      final PrescriptionDraft reviewed = _draft(
        status: DraftStatus.reviewRequired,
        draftId: 'server-draft',
      );
      final _MemoryStorage storage = _MemoryStorage([reviewed]);
      final _FakeApi api = _FakeApi();
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');

      expect(await provider.confirmDraft(reviewed), isTrue);

      expect(api.confirmCalls, 1);
      expect(provider.drafts.single.status, DraftStatus.saved);
    });

    test('web image write failure does not save metadata', () async {
      final _MemoryStorage storage = _MemoryStorage([])
        ..failWebImageSave = true;
      final PrescriptionProvider provider =
          _provider(storage, _FakeApi(), isWeb: true);
      await provider.loadDrafts('user-1');
      _setPendingWebImage(provider);

      expect(
        await provider.confirmPending(
          userId: 'user-1',
          patientId: 'patient-1',
        ),
        isNull,
      );

      expect(provider.lastErrorKey, 'storageFull');
      expect(storage.saveCalls, 0);
      expect(storage.webImages, isEmpty);
    });

    test('metadata write failure removes the just-stored web image', () async {
      final _MemoryStorage storage = _MemoryStorage([])
        ..failMetadataSave = true;
      final PrescriptionProvider provider =
          _provider(storage, _FakeApi(), isWeb: true);
      await provider.loadDrafts('user-1');
      _setPendingWebImage(provider);

      expect(
        await provider.confirmPending(
          userId: 'user-1',
          patientId: 'patient-1',
        ),
        isNull,
      );

      expect(storage.webImages, isEmpty);
      expect(storage.items, isEmpty);
    });

    test('metadata failure removes the copied mobile image', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File copiedFile = File('${tempDir.path}/copied.jpg');
      await copiedFile.writeAsBytes([1, 2, 3]);
      final _MemoryStorage storage = _MemoryStorage([])
        ..failMetadataSave = true
        ..copiedFilePath = copiedFile.path;
      final PrescriptionProvider provider =
          _provider(storage, _FakeApi(), isWeb: false);
      await provider.loadDrafts('user-1');
      provider.pendingImagePath = '${tempDir.path}/picked.jpg';
      provider.pendingMimeType = 'image/jpeg';

      expect(
        await provider.confirmPending(
          userId: 'user-1',
          patientId: 'patient-1',
        ),
        isNull,
      );

      expect(await copiedFile.exists(), isFalse);
      expect(storage.items, isEmpty);
      await tempDir.delete(recursive: true);
    });

    test('upload error remains retryable when saving failed state fails',
        () async {
      final PrescriptionDraft queued = _draft();
      final _MemoryStorage storage = _MemoryStorage([queued])
        ..failMetadataSaveOnCall = 2;
      final _FakeApi api = _FakeApi()
        ..uploadError = const DraftApiException('uploadFailed');
      final PrescriptionProvider provider = _provider(storage, api);

      await expectLater(provider.loadDrafts('user-1'), completes);

      expect(api.uploadCalls, 1);
      expect(provider.drafts.single.status, DraftStatus.uploading);
      expect(provider.lastErrorKey, 'storageFull');
    });

    test('already-uploaded recovery handles failed status persistence',
        () async {
      final PrescriptionDraft queued = _draft();
      final _MemoryStorage storage = _MemoryStorage([queued])
        ..failMetadataSaveOnCall = 2;
      final _FakeApi api = _FakeApi()
        ..uploadError = const DraftApiException('imageAlreadyUploaded');
      final PrescriptionProvider provider = _provider(storage, api);

      await expectLater(provider.loadDrafts('user-1'), completes);

      expect(api.uploadCalls, 1);
      expect(provider.drafts.single.status, DraftStatus.uploading);
      expect(provider.lastErrorKey, 'storageFull');
    });

    test('review failure reports storage error when error state cannot persist',
        () async {
      final PrescriptionDraft review = _draft(
        status: DraftStatus.reviewRequired,
        draftId: 'server-draft',
      );
      final _MemoryStorage storage = _MemoryStorage([review])
        ..failMetadataSave = true;
      final _FakeApi api = _FakeApi()
        ..reviewError = const DraftApiException('reviewFailed');
      final PrescriptionProvider provider = _provider(storage, api);
      await provider.loadDrafts('user-1');

      expect(await provider.reviewDraft(review), isFalse);

      expect(provider.drafts.single.status, DraftStatus.reviewRequired);
      expect(provider.lastErrorKey, 'storageFull');
    });

    test('deleting a web draft removes its bytes only once', () async {
      final PrescriptionDraft draft = _draft();
      final _MemoryStorage storage = _MemoryStorage([draft])
        ..webImages[draft.requestId] = Uint8List.fromList([1, 2, 3]);
      final PrescriptionProvider provider =
          _provider(storage, _FakeApi(), isWeb: true);
      await provider.loadDrafts('user-1');

      await provider.deleteDraft(draft);

      expect(storage.deleteWebImageCalls, 1);
      expect(storage.webImages, isEmpty);
      expect(provider.drafts, isEmpty);
    });

    test('web draft metadata and image bytes survive reload', () async {
      SharedPreferences.setMockInitialValues({});
      final DraftStorageService firstStorage = DraftStorageService(isWeb: true);
      final PrescriptionDraft draft = _draft();
      await firstStorage.saveWebImageBytes(
        requestId: draft.requestId,
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      await firstStorage.saveDraft(draft);

      final DraftStorageService afterReload = DraftStorageService(isWeb: true);
      final List<PrescriptionDraft> loaded =
          await afterReload.loadDraftsForUser(draft.userId);

      expect(loaded.single.requestId, draft.requestId);
      expect(
        (await afterReload.loadWebImageBytes(draft.requestId))?.toList(),
        [1, 2, 3],
      );
    });

    test('missing and corrupt web bytes keep drafts visible as failed',
        () async {
      final PrescriptionDraft missing = _draft();
      final PrescriptionDraft corrupt = _draft(
        requestId: 'request-corrupt',
      );
      SharedPreferences.setMockInitialValues({
        'm1_04_drafts_user-1': jsonEncode([
          missing.toJson(),
          corrupt.toJson(),
        ]),
        'web_image_request-corrupt': '%%%invalid-base64%%%',
      });
      final DraftStorageService storage = DraftStorageService(isWeb: true);

      final List<PrescriptionDraft> loaded =
          await storage.loadDraftsForUser('user-1');

      expect(loaded, hasLength(2));
      expect(loaded.every((d) => d.status == DraftStatus.failed), isTrue);
      expect(loaded.every((d) => d.errorKey == 'imageNotFound'), isTrue);
    });

    test('missing mobile image keeps its draft visible with recovery state',
        () async {
      SharedPreferences.setMockInitialValues({});
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File image = File('${tempDir.path}/prescription.jpg');
      await image.writeAsBytes([1, 2, 3]);
      final DraftStorageService storage = DraftStorageService(isWeb: false);
      final PrescriptionDraft saved = _draft().copyWith(localPath: image.path);
      await storage.saveDraft(saved);
      await image.delete();

      final List<PrescriptionDraft> loaded =
          await storage.loadDraftsForUser('user-1');

      expect(loaded, hasLength(1));
      expect(loaded.single.status, DraftStatus.failed);
      expect(loaded.single.errorKey, 'imageNotFound');
      await tempDir.delete(recursive: true);
    });

    test('gallery cancellation is surfaced as a retryable picker error',
        () async {
      final _FakePicker picker = _FakePicker(
        galleryError: const PickerException('galleryCancelled'),
      );
      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        picker: picker,
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(provider.lastErrorKey, 'galleryCancelled');
    });

    test('camera permission denial is surfaced as a retryable picker error',
        () async {
      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        picker: _FakePicker(
          cameraError: const PickerException('cameraDenied'),
        ),
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: true,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(provider.lastErrorKey, 'cameraDenied');
    });

    test('web image quota failure is surfaced as storage full', () async {
      final DraftStorageService storage = DraftStorageService(
        isWeb: true,
        writeString: (key, value) async => false,
      );

      await expectLater(
        storage.saveWebImageBytes(
          requestId: 'request-1',
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
        throwsA(
          isA<StorageException>().having(
            (StorageException error) => error.errorKey,
            'errorKey',
            'storageFull',
          ),
        ),
      );
    });

    test('metadata quota failure is surfaced without reporting a saved draft',
        () async {
      SharedPreferences.setMockInitialValues({});
      final DraftStorageService storage = DraftStorageService(
        isWeb: true,
        writeString: (key, value) async => false,
      );

      await expectLater(
        storage.saveDraft(_draft()),
        throwsA(
          isA<StorageException>().having(
            (StorageException error) => error.errorKey,
            'errorKey',
            'storageFull',
          ),
        ),
      );
    });

    test('corrupt persisted metadata is not silently overwritten', () async {
      SharedPreferences.setMockInitialValues({
        'm1_04_drafts_user-1': '{not valid json',
      });
      final DraftStorageService storage = DraftStorageService(isWeb: true);

      await expectLater(
        storage.saveDraft(_draft()),
        throwsA(
          isA<StorageException>().having(
            (StorageException error) => error.errorKey,
            'errorKey',
            'storageFailed',
          ),
        ),
      );
    });

    test('one corrupt draft entry does not hide valid saved drafts', () async {
      final PrescriptionDraft valid = _draft(requestId: 'valid');
      SharedPreferences.setMockInitialValues({
        'm1_04_drafts_user-1': jsonEncode([
          {'requestId': 'corrupt'},
          valid.toJson(),
        ]),
      });
      final DraftStorageService storage = DraftStorageService(isWeb: true);
      await storage.saveWebImageBytes(
        requestId: valid.requestId,
        userId: valid.userId,
        bytes: Uint8List.fromList([1, 2]),
      );

      final List<PrescriptionDraft> loaded =
          await storage.loadDraftsForUser('user-1');

      expect(
          loaded.map((PrescriptionDraft draft) => draft.requestId), ['valid']);
    });

    test('web image bytes are scoped by user with a legacy key fallback',
        () async {
      SharedPreferences.setMockInitialValues({});
      final DraftStorageService storage = DraftStorageService(isWeb: true);
      final Uint8List image = Uint8List.fromList([7, 8, 9]);
      await storage.saveWebImageBytes(
        requestId: 'request-1',
        userId: 'user-1',
        bytes: image,
      );
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      expect(prefs.getString('web_image_user-1_request-1'), isNotNull);
      expect(
        await storage.loadWebImageBytes('request-1', userId: 'user-2'),
        isNull,
      );

      await prefs.setString('web_image_legacy', base64Encode(image));
      expect(
        (await storage.loadWebImageBytes('legacy', userId: 'user-1'))?.toList(),
        image,
      );
    });

    test('cropped JPEG MIME maps to a matching private file extension', () {
      expect(DraftStorageService.extensionForMimeType('image/jpeg'), '.jpg');
      expect(DraftStorageService.extensionForMimeType('image/png'), '.png');
    });

    test('web picker flow invokes cropping and uses the cropped image',
        () async {
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File picked = File('${tempDir.path}/picked.jpg');
      final File cropped = File('${tempDir.path}/cropped.jpg');
      await picked.writeAsBytes([1, 2, 3]);
      await cropped.writeAsBytes([4, 5, 6, 7]);
      final _FakeCropper cropper = _FakeCropper(result: cropped.path);
      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        isWeb: true,
        picker: _FakePicker(pickedFile: XFile(picked.path)),
        cropper: cropper,
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(cropper.cropCalls, 1);
      expect(cropper.lastSourcePath, picked.path);
      expect(provider.pendingBytes?.toList(), [4, 5, 6, 7]);
      await tempDir.delete(recursive: true);
    });

    test('successful crop uses configured JPEG MIME instead of source MIME',
        () async {
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File picked = File('${tempDir.path}/picked.png');
      final File cropped = File('${tempDir.path}/cropped.png');
      await picked.writeAsBytes([1, 2, 3]);
      await cropped.writeAsBytes([4, 5, 6, 7]);
      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        isWeb: true,
        picker: _FakePicker(pickedFile: XFile(picked.path)),
        cropper: _FakeCropper(result: cropped.path),
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(provider.pendingMimeType, 'image/jpeg');
      await tempDir.delete(recursive: true);
    });

    test('crop cancellation keeps the picked image and crop errors surface',
        () async {
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File picked = File('${tempDir.path}/picked.jpg');
      await picked.writeAsBytes([1, 2, 3]);
      final _FakePicker picker = _FakePicker(pickedFile: XFile(picked.path));
      final _FakeCropper cropper = _FakeCropper();
      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        isWeb: true,
        picker: picker,
        cropper: cropper,
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );
      expect(provider.pendingBytes?.toList(), [1, 2, 3]);

      cropper.error = const CropException('cropFailed');
      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(provider.lastErrorKey, 'cropFailed');
      expect(provider.pendingBytes?.toList(), [1, 2, 3]);
      await tempDir.delete(recursive: true);
    });

    test('mobile picker continues to use the cropped file', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File picked = File('${tempDir.path}/picked.jpg');
      final File cropped = File('${tempDir.path}/cropped.jpg');
      await picked.writeAsBytes([1, 2]);
      await cropped.writeAsBytes([4, 5, 6]);
      final _FakeCropper cropper = _FakeCropper(result: cropped.path);
      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        isWeb: false,
        picker: _FakePicker(pickedFile: XFile(picked.path)),
        cropper: cropper,
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(cropper.cropCalls, 1);
      expect(provider.pendingImagePath, cropped.path);
      expect(provider.pendingFileSize, 3);
      await tempDir.delete(recursive: true);
    });

    test('mobile picker rejects a cropped image over the size limit', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp();
      final File picked = File('${tempDir.path}/picked.jpg');
      final File cropped = File('${tempDir.path}/cropped.jpg');
      await picked.writeAsBytes([1, 2]);
      final RandomAccessFile largeOutput =
          await cropped.open(mode: FileMode.write);
      await largeOutput.truncate(5 * 1024 * 1024 + 1);
      await largeOutput.close();

      final PrescriptionProvider provider = _provider(
        _MemoryStorage([]),
        _FakeApi(),
        isWeb: false,
        picker: _FakePicker(pickedFile: XFile(picked.path)),
        cropper: _FakeCropper(result: cropped.path),
      );
      await provider.loadDrafts('user-1');

      await provider.pickAndCrop(
        fromCamera: false,
        cropTitle: 'Crop',
        context: _FakeBuildContext(),
      );

      expect(provider.lastErrorKey, 'fileTooLarge');
      expect(provider.pendingImagePath, isNull);
      expect(provider.pendingFileSize, 0);
      await tempDir.delete(recursive: true);
    });
  });
}

void _setPendingWebImage(PrescriptionProvider provider) {
  provider.pendingImagePath = 'blob://pending-image';
  provider.pendingBytes = Uint8List.fromList([1, 2, 3]);
  provider.pendingFileSize = 3;
  provider.pendingMimeType = 'image/jpeg';
}

PrescriptionProvider _provider(
  _MemoryStorage storage,
  _FakeApi api, {
  bool? isWeb,
  _FakePicker? picker,
  PrescriptionCropService? cropper,
}) {
  return PrescriptionProvider(
    picker: picker ?? _FakePicker(),
    cropper: cropper,
    storage: storage,
    api: api,
    isWeb: isWeb,
  );
}

PrescriptionDraft _draft({
  String requestId = 'request-1',
  String userId = 'user-1',
  DraftStatus status = DraftStatus.queued,
  String? draftId,
}) {
  final DateTime now = DateTime.now();
  return PrescriptionDraft(
    requestId: requestId,
    draftId: draftId,
    userId: userId,
    patientId: 'patient-1',
    localPath: '/tmp/prescription.jpg',
    mimeType: 'image/jpeg',
    fileSize: 1,
    status: status,
    createdAt: now,
    updatedAt: now,
  );
}

class _MemoryStorage extends DraftStorageService {
  _MemoryStorage(this.items) : super(isWeb: true);

  List<PrescriptionDraft> items;
  int saveCalls = 0;
  bool failWebImageSave = false;
  bool failMetadataSave = false;
  int? failMetadataSaveOnCall;
  String? copiedFilePath;
  int deleteWebImageCalls = 0;
  final Map<String, Uint8List> webImages = <String, Uint8List>{};

  @override
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async =>
      items.where((PrescriptionDraft d) => d.userId == userId).toList();

  @override
  Future<void> saveDraft(PrescriptionDraft draft) async {
    if (failMetadataSave || saveCalls + 1 == failMetadataSaveOnCall) {
      throw const StorageException('storageFull');
    }
    saveCalls++;
    final int index = items.indexWhere(
      (PrescriptionDraft d) =>
          d.userId == draft.userId && d.requestId == draft.requestId,
    );
    if (index == -1) {
      items.add(draft);
    } else {
      items[index] = draft;
    }
  }

  @override
  Future<String> copyToPrivateStorage({
    required String sourcePath,
    required String requestId,
    String? mimeType,
    String? userId,
  }) async =>
      copiedFilePath ?? sourcePath;

  @override
  Future<void> saveWebImageBytes({
    required String requestId,
    required Uint8List bytes,
    String? userId,
  }) async {
    if (failWebImageSave) throw const StorageException('storageFull');
    webImages[requestId] = bytes;
  }

  @override
  Future<Uint8List?> loadWebImageBytes(
    String requestId, {
    String? userId,
  }) async =>
      webImages[requestId];

  @override
  Future<void> deleteWebImageBytes(
    String requestId, {
    String? userId,
  }) async {
    deleteWebImageCalls++;
    webImages.remove(requestId);
  }

  @override
  Future<void> deleteDraft({
    required String userId,
    required String requestId,
  }) async {
    items.removeWhere(
      (PrescriptionDraft draft) =>
          draft.userId == userId && draft.requestId == requestId,
    );
    await deleteWebImageBytes(requestId, userId: userId);
  }
}

class _BlockingStorage extends _MemoryStorage {
  _BlockingStorage(PrescriptionDraft oldDraft, PrescriptionDraft newDraft)
      : super([oldDraft, newDraft]);

  final Completer<void> oldLoadStarted = Completer<void>();
  final Completer<void> releaseOldLoad = Completer<void>();

  @override
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async {
    if (userId == 'user-1') {
      oldLoadStarted.complete();
      await releaseOldLoad.future;
    }
    return super.loadDraftsForUser(userId);
  }
}

class _SnapshotBlockingStorage extends _MemoryStorage {
  _SnapshotBlockingStorage(super.items);

  bool blockNextLoad = false;
  final Completer<void> blockedLoadStarted = Completer<void>();
  final Completer<void> releaseBlockedLoad = Completer<void>();

  @override
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async {
    final List<PrescriptionDraft> snapshot =
        await super.loadDraftsForUser(userId);
    if (blockNextLoad) {
      blockNextLoad = false;
      blockedLoadStarted.complete();
      await releaseBlockedLoad.future;
    }
    return snapshot;
  }
}

class _FakePicker extends PrescriptionPickerService {
  _FakePicker({
    this.pauseSecondRetrieve = false,
    this.pickedFile,
    this.galleryError,
    this.cameraError,
  });

  final bool pauseSecondRetrieve;
  final XFile? pickedFile;
  final PickerException? galleryError;
  final PickerException? cameraError;
  final Completer<void> secondRetrieveStarted = Completer<void>();
  final Completer<void> releaseSecondRetrieve = Completer<void>();
  int retrieveCalls = 0;

  @override
  Future<XFile?> pickFromGallery() async {
    final PickerException? error = galleryError;
    if (error != null) throw error;
    return pickedFile;
  }

  @override
  Future<XFile?> pickFromCamera() async {
    final PickerException? error = cameraError;
    if (error != null) throw error;
    return pickedFile;
  }

  @override
  Future<XFile?> retrieveLostData() async {
    retrieveCalls++;
    if (pauseSecondRetrieve && retrieveCalls == 2) {
      secondRetrieveStarted.complete();
      await releaseSecondRetrieve.future;
    }
    return null;
  }
}

class _FakeCropper extends PrescriptionCropService {
  _FakeCropper({this.result});

  String? result;
  Object? error;
  int cropCalls = 0;
  String? lastSourcePath;

  @override
  Future<String?> cropImage({
    required String sourcePath,
    required BuildContext context,
    required String title,
  }) async {
    cropCalls++;
    lastSourcePath = sourcePath;
    final Object? failure = error;
    if (failure != null) throw failure;
    return result;
  }
}

class _FakeBuildContext implements BuildContext {
  @override
  bool get mounted => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeApi extends DraftApiService {
  int createCalls = 0;
  int getCalls = 0;
  int uploadCalls = 0;
  int ocrStartCalls = 0;
  int confirmCalls = 0;
  List<int>? uploadedBytes;
  bool hasUploadedImage = false;
  String ocrStatus = 'not_started';
  Completer<void>? createGate;
  Completer<void> createStarted = Completer<void>();
  DraftApiException? reviewError;
  DraftApiException? uploadError;
  DraftApiException? createError;
  final List<String> createRequestIds = <String>[];

  @override
  Future<Map<String, dynamic>> createDraft({
    required String patientId,
    required String requestId,
  }) async {
    createCalls++;
    createRequestIds.add(requestId);
    if (!createStarted.isCompleted) createStarted.complete();
    await createGate?.future;
    final DraftApiException? error = createError;
    if (error != null) throw error;
    return {'draft_id': 'server-draft'};
  }

  @override
  Future<Map<String, dynamic>> getDraft({
    required String draftId,
    bool includeOcr = false,
  }) async {
    getCalls++;
    return {
      'status': 'draft',
      'version': 1,
      if (hasUploadedImage) 'image_path': 'user-1/server-draft',
      if (includeOcr)
        'ocr': {'status': hasUploadedImage ? ocrStatus : 'not_started'},
    };
  }

  @override
  Future<Map<String, dynamic>> startOcr({
    required String draftId,
    required int version,
    required String requestId,
  }) async {
    ocrStartCalls++;
    hasUploadedImage = true;
    ocrStatus = 'queued';
    return {'jobId': 'ocr-job'};
  }

  @override
  Future<Map<String, dynamic>> uploadImage({
    required String draftId,
    required File file,
    required String mimeType,
  }) async {
    uploadCalls++;
    final DraftApiException? error = uploadError;
    if (error != null) throw error;
    hasUploadedImage = true;
    ocrStatus = 'not_started';
    return {'status': 'scanning'};
  }

  @override
  Future<Map<String, dynamic>> uploadImageBytes({
    required String draftId,
    required List<int> bytes,
    required String mimeType,
  }) async {
    uploadCalls++;
    final DraftApiException? error = uploadError;
    if (error != null) throw error;
    uploadedBytes = List<int>.of(bytes);
    hasUploadedImage = true;
    ocrStatus = 'not_started';
    return {'status': 'scanning'};
  }

  @override
  Future<Map<String, dynamic>> confirmDraft({
    required String draftId,
    required int version,
    required String requestId,
  }) async {
    confirmCalls++;
    return {'status': 'saved'};
  }

  @override
  Future<Map<String, dynamic>> reviewDraft({
    required String draftId,
    required int version,
  }) async {
    final DraftApiException? error = reviewError;
    if (error != null) throw error;
    return {'status': 'review_required'};
  }
}
