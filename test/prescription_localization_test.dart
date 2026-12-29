import 'package:arogya_care_file_system/core/l10n/app_strings.dart';
import 'package:arogya_care_file_system/features/prescription/services/prescription_localization.dart';
import 'package:arogya_care_file_system/features/prescription/services/picker_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all supported locales have the same localization keys', () {
    final Set<String> englishKeys = AppStrings.all['en']!.keys.toSet();

    for (final String locale in const <String>['hi', 'te', 'kn']) {
      expect(AppStrings.all[locale]!.keys.toSet(), englishKeys, reason: locale);
    }
  });

  test('provider errors map to translated keys and unknown errors are safe',
      () {
    expect(
      PrescriptionLocalization.errorKey('reviewFailed'),
      'review_failed',
    );
    expect(
      PrescriptionLocalization.errorKey('confirmFailed'),
      'confirm_failed',
    );
    expect(
      PrescriptionLocalization.errorKey('draftFetchFailed'),
      'something_went_wrong',
    );
    expect(
      PrescriptionLocalization.errorKey('galleryCancelled'),
      'gallery_cancelled',
    );
    expect(
      PrescriptionLocalization.errorKey('unknown-provider-error'),
      'something_went_wrong',
    );
  });

  test('picker accepts JPG and PNG and rejects HEIC with localized guidance',
      () {
    expect(PrescriptionPickerService.isSupportedImageName('rx.JPG'), isTrue);
    expect(PrescriptionPickerService.isSupportedImageName('rx.png'), isTrue);
    expect(PrescriptionPickerService.isSupportedImageName('rx.heic'), isFalse);
    expect(PrescriptionPickerService.isSupportedImageName('rx.webp'), isFalse);
    for (final String locale in const <String>['en', 'hi', 'te', 'kn']) {
      final String hint = AppStrings.all[locale]!['invalid_file']!;
      expect(hint, contains('JPG'));
      expect(hint, contains('PNG'));
    }
  });
}
