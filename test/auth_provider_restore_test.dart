import 'package:arogya_care_file_system/features/auth/models/profile_model.dart';
import 'package:arogya_care_file_system/features/auth/providers/auth_provider.dart';
import 'package:arogya_care_file_system/features/auth/services/auth_service.dart';
import 'package:arogya_care_file_system/features/auth/services/profile_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('restores cached profile when session lookup is offline', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_user_id', 'user-1');
    await prefs.setString('saved_phone', '5551000000');
    final cache = _MemoryProfileCache(_profile('user-1'));
    final provider = AuthProvider(
      service: _FakeAuthService(
        getMeHandler: () => throw Exception('SocketException: offline'),
      ),
      profileCache: cache,
    );

    await provider.restoreSession();

    expect(provider.profile?.userId, 'user-1');
    expect(provider.profile?.requestedRole, 'doctor');
    expect(provider.profile?.isApproved, isFalse);
    expect(provider.phone, '5551000000');
    provider.dispose();
  });

  test('does not create a profile from phone when the cache is missing',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_user_id', 'user-1');
    await prefs.setString('saved_phone', '5551000000');
    final provider = AuthProvider(
      service: _FakeAuthService(
        getMeHandler: () => throw Exception('SocketException: offline'),
      ),
      profileCache: _MemoryProfileCache(),
    );

    await provider.restoreSession();

    expect(provider.profile, isNull);
    expect(provider.phone, '5551000000');
    provider.dispose();
  });

  test('replaces cached profile when OTP switches accounts', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_user_id', 'user-1');
    final cache = _MemoryProfileCache(_profile('user-1'));
    bool clearedPrescriptionState = false;
    final provider = AuthProvider(
      service: _FakeAuthService(
        verifyOtpHandler: () async => {
          'success': true,
          'phone': '5552000000',
          'profile': {
            'userId': 'user-2',
            'phone': '5552000000',
            'locale': 'en',
            'requestedRole': 'patient',
            'effectiveRoles': ['patient'],
            'isApproved': true,
          },
        },
      ),
      profileCache: cache,
    )..onClearPrescriptionState = () async {
        clearedPrescriptionState = true;
      };

    expect(await provider.verifyOtp('5552000000', '123456'), isTrue);

    expect(cache.profile?.userId, 'user-2');
    expect(cache.events, ['clear', 'write:user-2']);
    expect(clearedPrescriptionState, isTrue);
    expect(prefs.getString('saved_user_id'), 'user-2');
    provider.dispose();
  });

  test('requestRole clears prescription state when getMe changes accounts',
      () async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_user_id', 'user-1');
    bool clearedPrescriptionState = false;
    final Map<String, dynamic> newProfile = {
      'userId': 'user-2',
      'phone': '5552000000',
      'locale': 'en',
      'requestedRole': 'Patient',
      'effectiveRoles': ['patient'],
      'isApproved': true,
    };
    final AuthProvider provider = AuthProvider(
      service: _FakeAuthService(getMeHandler: () async => newProfile),
      profileCache: _MemoryProfileCache(_profile('user-1')),
    )
      ..profile = null
      ..onClearPrescriptionState = () async {
        clearedPrescriptionState = true;
      };

    expect(await provider.requestRole('Doctor'), isTrue);

    expect(clearedPrescriptionState, isTrue);
    expect(provider.profile?.userId, 'user-2');
    expect(prefs.getString('saved_user_id'), 'user-2');
    provider.dispose();
  });

  test('clears cached profile on successful sign-out', () async {
    final cache = _MemoryProfileCache(_profile('user-1'));
    final provider = AuthProvider(
      service: _FakeAuthService(signOutResult: true),
      profileCache: cache,
    )..profile = _profile('user-1');

    expect(await provider.signOut(), isTrue);

    expect(cache.profile, isNull);
    expect(provider.profile, isNull);
    provider.dispose();
  });
}

ProfileModel _profile(String userId) => ProfileModel(
      userId: userId,
      phone: '5551000000',
      locale: 'en',
      requestedRole: 'doctor',
      effectiveRoles: const ['doctor'],
      isApproved: false,
    );

class _FakeAuthService extends AuthService {
  _FakeAuthService({
    this.getMeHandler,
    this.verifyOtpHandler,
    this.signOutResult = false,
  });

  final Future<Map<String, dynamic>> Function()? getMeHandler;
  final Future<Map<String, dynamic>> Function()? verifyOtpHandler;
  final bool signOutResult;

  @override
  Future<Map<String, dynamic>> getMe() async {
    if (getMeHandler != null) return getMeHandler!();
    throw UnimplementedError();
  }

  @override
  Future<Map<String, dynamic>> verifyOtp(String phone, String code) async {
    if (verifyOtpHandler != null) return verifyOtpHandler!();
    throw UnimplementedError();
  }

  @override
  Future<void> updatePreferences({
    required String userId,
    String? locale,
    String? requestedRole,
  }) async {}

  @override
  Future<bool> signOut(String? userId) async => signOutResult;
}

class _MemoryProfileCache implements ProfileCache {
  _MemoryProfileCache([this.profile]);

  ProfileModel? profile;
  final List<String> events = [];

  @override
  Future<ProfileModel?> read() async => profile;

  @override
  Future<void> write(ProfileModel value) async {
    profile = value;
    events.add('write:${value.userId}');
  }

  @override
  Future<void> clear() async {
    profile = null;
    events.add('clear');
  }
}
