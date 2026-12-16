// M1-04 - F04 - Crop / Rotate Adapter
// AC1 - Select chesina photo ni crop chesi confirm cheste
// saved preview lo crop reflect avvali

import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';

class CropException implements Exception {
  final String errorKey;
  const CropException(this.errorKey);
}

class PrescriptionCropService {
  Future<String?> cropImage({
    required String sourcePath,
    required BuildContext context,
  }) async {
    try {
      final CroppedFile? cropped = await ImageCropper().cropImage(
        sourcePath: sourcePath,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 85,
        maxWidth: 2048,
        maxHeight: 2048,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop Prescription',
            toolbarColor: const Color(0xFF0F2A44),
            toolbarWidgetColor: Colors.white,
            activeControlsWidgetColor: const Color(0xFF0E9A8B),
            initAspectRatio: CropAspectRatioPreset.original,
            lockAspectRatio: false,
            hideBottomControls: false,
          ),
          IOSUiSettings(
            title: 'Crop Prescription',
            aspectRatioPresets: [
              CropAspectRatioPreset.original,
              CropAspectRatioPreset.square,
              CropAspectRatioPreset.ratio4x3,
              CropAspectRatioPreset.ratio16x9,
            ],
          ),
          WebUiSettings(
            context: context,
          ),
        ],
      );

      // User crop cancel cheste null - error kaadhu - original photo ne undali
      if (cropped == null) return null;
      return cropped.path;
    } catch (_) {
      throw const CropException('cropFailed');
    }
  }
}