// M1-04 - Draft Model
// AC3 - Restart ayina draft undali
// AC4 - Veru account ki draft kanipinchakudadhu - userId tho filter
// AC7 - Same requestId tho retry cheste duplicate kakudadhu

enum DraftStatus {
  queued,
  uploading,
  scanning,
  reviewRequired,
  saved,
  failed,
}

extension DraftStatusX on DraftStatus {
  String get localizationKey {
    switch (this) {
      case DraftStatus.queued:
        return 'queued_for_upload';
      case DraftStatus.uploading:
        return 'uploading';
      case DraftStatus.scanning:
        return 'scanning_prescription';
      case DraftStatus.reviewRequired:
        return 'review_required';
      case DraftStatus.saved:
        return 'saved_status';
      case DraftStatus.failed:
        return 'upload_failed';
    }
  }

  String get value {
    switch (this) {
      case DraftStatus.queued:
        return 'queued';
      case DraftStatus.uploading:
        return 'uploading';
      case DraftStatus.scanning:
        return 'scanning';
      case DraftStatus.reviewRequired:
        return 'reviewRequired';
      case DraftStatus.saved:
        return 'saved';
      case DraftStatus.failed:
        return 'failed';
    }
  }

  static DraftStatus fromString(String? v) {
    switch (v) {
      case 'uploading':
        return DraftStatus.uploading;
      case 'scanning':
        return DraftStatus.scanning;
      case 'reviewRequired':
        return DraftStatus.reviewRequired;
      case 'saved':
        return DraftStatus.saved;
      case 'failed':
        return DraftStatus.failed;
      case 'queued':
      default:
        return DraftStatus.queued;
    }
  }
}

class PrescriptionDraft {
  // AC7 - Stable client request ID - Idempotency-Key ga vadali
  final String requestId;

  // Local requestId is stable across retries and remains the primary key.
  String get id => requestId;

  // M1-03 Backend nunchi vache draftId - null ante backend ki inka create avvaledu
  final String? draftId;

  // AC4 - Ee draft evaridho teliyadaniki
  final String userId;
  final String patientId;

  // AC3 - Private storage lo unna file path
  final String localPath;

  // M1-03 validation kosam
  final String mimeType;
  final int fileSize;

  final DraftStatus status;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int retryCount;

  // AC2 / AC6 - Error vaste user ki chupinchadaniki - ARB key matrame
  final String? errorKey;

  const PrescriptionDraft({
    required this.requestId,
    this.draftId,
    required this.userId,
    required this.patientId,
    required this.localPath,
    required this.mimeType,
    required this.fileSize,
    this.status = DraftStatus.queued,
    required this.createdAt,
    required this.updatedAt,
    this.retryCount = 0,
    this.errorKey,
  });

  PrescriptionDraft copyWith({
    String? requestId,
    String? draftId,
    String? userId,
    String? patientId,
    String? localPath,
    String? mimeType,
    int? fileSize,
    DraftStatus? status,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? retryCount,
    String? errorKey,
    bool clearError = false,
    bool clearDraftId = false,
  }) {
    return PrescriptionDraft(
      requestId: requestId ?? this.requestId,
      draftId: clearDraftId ? null : (draftId ?? this.draftId),
      userId: userId ?? this.userId,
      patientId: patientId ?? this.patientId,
      localPath: localPath ?? this.localPath,
      mimeType: mimeType ?? this.mimeType,
      fileSize: fileSize ?? this.fileSize,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      retryCount: retryCount ?? this.retryCount,
      errorKey: clearError ? null : (errorKey ?? this.errorKey),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'requestId': requestId,
      'draftId': draftId,
      'userId': userId,
      'patientId': patientId,
      'localPath': localPath,
      'mimeType': mimeType,
      'fileSize': fileSize,
      'status': status.value,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'retryCount': retryCount,
      'errorKey': errorKey,
    };
  }

  factory PrescriptionDraft.fromJson(Map<String, dynamic> json) {
    return PrescriptionDraft(
      requestId: json['requestId'] as String,
      draftId: json['draftId'] as String?,
      userId: json['userId'] as String,
      patientId: json['patientId'] as String,
      localPath: json['localPath'] as String,
      mimeType: json['mimeType'] as String? ?? 'image/jpeg',
      fileSize: json['fileSize'] as int? ?? 0,
      status: DraftStatusX.fromString(json['status'] as String?),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      retryCount: json['retryCount'] as int? ?? 0,
      errorKey: json['errorKey'] as String?,
    );
  }
}
