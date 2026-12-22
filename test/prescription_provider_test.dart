import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arogya_care_file_system/features/prescription/models/prescription_draft.dart';
import 'package:arogya_care_file_system/features/prescription/providers/prescription_provider.dart';
import 'package:arogya_care_file_system/features/prescription/services/draft_api_service.dart';
import 'package:arogya_care_file_system/features/prescription/services/draft_storage_service.dart';
import 'package:arogya_care_file_system/features/prescription/services/picker_service.dart';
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
      expect(api.getCalls, 1);
      expect(api.uploadCalls, 1);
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
    });

    test('sign-out invalidates an in-flight request without persisting it',
        () async {
      SharedPreferences.setMockInitialValues({
        'web_image_request-1': base64Encode([1, 2, 3]),
      });
      final _MemoryStorage storage = _MemoryStorage([]);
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
      final _BlockingStorage storage =
          _BlockingStorage(oldAccount, newAccount);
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
      SharedPreferences.setMockInitialValues({
        'web_image_request-1': base64Encode([1, 2, 3]),
      });
      final PrescriptionDraft uploading = _draft(
        status: DraftStatus.uploading,
        draftId: 'server-draft',
      );
      final _MemoryStorage storage = _MemoryStorage([]);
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
  });
}

PrescriptionProvider _provider(
  _MemoryStorage storage,
  _FakeApi api, {
  bool? isWeb,
  _FakePicker? picker,
}) {
  return PrescriptionProvider(
    picker: picker ?? _FakePicker(),
    storage: storage,
    api: api,
    isWeb: isWeb,
  );
}

PrescriptionDraft _draft({
  String userId = 'user-1',
  DraftStatus status = DraftStatus.queued,
  String? draftId,
}) {
  final DateTime now = DateTime.now();
  return PrescriptionDraft(
    requestId: 'request-1',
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
  _MemoryStorage(this.items);

  List<PrescriptionDraft> items;
  int saveCalls = 0;

  @override
  Future<List<PrescriptionDraft>> loadDraftsForUser(String userId) async =>
      items.where((PrescriptionDraft d) => d.userId == userId).toList();

  @override
  Future<void> saveDraft(PrescriptionDraft draft) async {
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
  _FakePicker({this.pauseSecondRetrieve = false});

  final bool pauseSecondRetrieve;
  final Completer<void> secondRetrieveStarted = Completer<void>();
  final Completer<void> releaseSecondRetrieve = Completer<void>();
  int retrieveCalls = 0;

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

class _FakeApi extends DraftApiService {
  int createCalls = 0;
  int getCalls = 0;
  int uploadCalls = 0;
  List<int>? uploadedBytes;
  Completer<void>? createGate;
  Completer<void> createStarted = Completer<void>();
  DraftApiException? reviewError;

  @override
  Future<Map<String, dynamic>> createDraft({
    required String patientId,
    required String requestId,
  }) async {
    createCalls++;
    if (!createStarted.isCompleted) createStarted.complete();
    await createGate?.future;
    return {'draft_id': 'server-draft'};
  }

  @override
  Future<Map<String, dynamic>> getDraft({required String draftId}) async {
    getCalls++;
    return {'status': 'queued', 'version': 1};
  }

  @override
  Future<Map<String, dynamic>> uploadImage({
    required String draftId,
    required File file,
    required String mimeType,
  }) async {
    uploadCalls++;
    return {'status': 'scanning'};
  }

  @override
  Future<Map<String, dynamic>> uploadImageBytes({
    required String draftId,
    required List<int> bytes,
    required String mimeType,
  }) async {
    uploadCalls++;
    uploadedBytes = List<int>.of(bytes);
    return {'status': 'scanning'};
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
