import 'package:arogya_care_file_system/features/auth/models/profile_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cache decoding accepts OTP verified profiles without a role', () {
    final ProfileModel? profile = ProfileModel.fromCacheJson({
      'userId': 'user-1',
      'phone': '+911234567890',
      'locale': 'en',
      'requested_role': '',
      'effectiveRoles': <String>[],
      'isApproved': false,
      'sessionRevoked': false,
    });

    expect(profile, isNotNull);
    expect(profile!.requestedRole, isEmpty);
  });

  test('cache serialization is separate and toJson retains its payload shape',
      () {
    final ProfileModel profile = ProfileModel(
      userId: 'user-1',
      phone: '+911234567890',
      requestedRole: '',
      effectiveRoles: const <String>[],
      isApproved: false,
    );

    expect(profile.toCacheJson(), profile.toJson());
    expect(profile.toJson().keys.toSet(), <String>{
      'userId',
      'phone',
      'locale',
      'requested_role',
      'effectiveRoles',
      'isApproved',
      'sessionRevoked',
    });
  });
}
