// M1-04 - F04 - Camera / Gallery Adapter
// AC2 - Camera denial / Gallery cancel / Invalid file ki errorKey matrame istham
// UI lo direct ga ImagePicker vadakudadhu - Service dvara matrame

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

class PickerException implements Exception {
  // ARB key matrame - Hardcoded English string vaddu
  final String errorKey;
  const PickerException(this.errorKey);
}

class PrescriptionPickerService {
  final ImagePicker _picker = ImagePicker();

  // Max 5 MiB - M1-03 backend limit - Frontend lo mundhe check
  static const int maxFileSize = 5 * 1024 * 1024;

  Future<XFile?> pickFromCamera() async {
    if (kIsWeb) {
      throw const PickerException('cameraUnavailable');
    }
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      // User cancel chesina / back kottina - null vasthundhi - error kaadhu
      if (file == null) return null;
      await _validate(file);
      return file;
    } on PickerException {
      rethrow;
    } on PlatformException catch (e) {
      // Camera permission deny ayithe code ila vasthundhi
      if (e.code == 'camera_access_denied' ||
          e.code == 'photo_access_denied' ||
          e.message?.toLowerCase().contains('permission') == true) {
        throw const PickerException('cameraDenied');
      }
      throw const PickerException('pickerFailed');
    } catch (_) {
      throw const PickerException('pickerFailed');
    }
  }

  Future<XFile?> pickFromGallery() async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 85,
      );
      // Surface cancellation so the capture screen can offer another source.
      if (file == null) {
        throw const PickerException('galleryCancelled');
      }
      await _validate(file);
      return file;
    } on PickerException {
      rethrow;
    } on PlatformException catch (e) {
      if (e.code == 'photo_access_denied' ||
          e.message?.toLowerCase().contains('permission') == true) {
        throw const PickerException('galleryDenied');
      }
      throw const PickerException('pickerFailed');
    } catch (_) {
      throw const PickerException('pickerFailed');
    }
  }

  // Recover a picker result if Android interrupted the app.
  Future<XFile?> retrieveLostData() async {
    if (kIsWeb) return null;
    try {
      final LostDataResponse response = await _picker.retrieveLostData();
      if (response.isEmpty) return null;
      final XFile? file = response.file;
      if (file == null) return null;
      await _validate(file);
      return file;
    } on PickerException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<void> _validate(XFile file) async {
    final String nameToCheck =
        kIsWeb ? file.name.toLowerCase() : file.path.toLowerCase();

    // Accept only formats that the capture flow can identify and label safely.
    if (!isSupportedImageName(nameToCheck)) {
      throw const PickerException('invalidFile');
    }

    final int size = await file.length();
    if (size <= 0) {
      throw const PickerException('invalidFile');
    }
    if (size > maxFileSize) {
      throw const PickerException('fileTooLarge');
    }
  }

  @visibleForTesting
  static bool isSupportedImageName(String name) {
    final String lower = name.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png');
  }
}
