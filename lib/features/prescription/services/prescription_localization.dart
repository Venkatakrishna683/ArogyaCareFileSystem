class PrescriptionLocalization {
  const PrescriptionLocalization._();

  static const Map<String, String> _errorKeys = <String, String>{
    'cameraDenied': 'camera_permission_denied',
    'galleryDenied': 'gallery_permission_denied',
    'galleryCancelled': 'gallery_cancelled',
    'cameraUnavailable': 'camera_unavailable',
    'cropFailed': 'crop_failed',
    'pickerFailed': 'picker_failed',
    'invalidFile': 'invalid_file',
    'fileTooLarge': 'file_too_large',
    'storageFull': 'storage_full',
    'storageFailed': 'storage_failed',
    'fileUnreadable': 'storage_failed',
    'notSignedIn': 'not_signed_in',
    'notAuthorized': 'not_authorized',
    'draftNotFound': 'draft_not_found',
    'draftCreateFailed': 'draft_create_failed',
    'draftFetchFailed': 'something_went_wrong',
    'draftUpdateFailed': 'something_went_wrong',
    'uploadFailed': 'upload_failed',
    'reviewFailed': 'review_failed',
    'confirmFailed': 'confirm_failed',
    'reviewRequiredFirst': 'review_required_first',
    'imageAlreadyUploaded': 'image_already_uploaded',
    'imageRequired': 'image_required',
    'imageNotFound': 'image_not_found',
    'idempotencyConflict': 'idempotency_conflict',
    'draftConflict': 'something_went_wrong',
    'profileNotLoaded': 'not_signed_in',
    'noImageSelected': 'select_photo_first',
    'networkError': 'network_error',
  };

  static String errorKey(String providerKey) =>
      _errorKeys[providerKey] ?? 'something_went_wrong';
}
