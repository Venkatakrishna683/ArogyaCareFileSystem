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
    // ✅ FIX - Web / Chrome lo Camera picker work avvadu
    // pickerFailed kakunda clear ga cameraUnavailable ivvali - AC2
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

  // Android lo app kill ayina / picker interrupt ayina - F04 picker interruption
  // ✅ FIX Comment 4 - Idhi provider loadDrafts() nunchi call avuthundhi
  Future<XFile?> retrieveLostData() async {
    // ✅ FIX - Web lo retrieveLostData work avvadu - call cheyyakudadhu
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
    // ✅ FIX - Web lo file.path = blob:... - extension undadhu
    // file.name lo matrame real name + extension untundhi
    final String nameToCheck =
        kIsWeb ? file.name.toLowerCase() : file.path.toLowerCase();

    // ✅ FIX Comment 2 - HEIC allow cheyyakudadhu
    // Backend M1-03 only PNG / JPEG / WEBP accept chesthundhi
    // HEIC ni .jpg ani pampithe MIME mismatch tho 422 vasthundhi
    final bool isImage = nameToCheck.endsWith('.jpg') ||
        nameToCheck.endsWith('.jpeg') ||
        nameToCheck.endsWith('.png') ||
        nameToCheck.endsWith('.webp');

    if (!isImage) {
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
}
