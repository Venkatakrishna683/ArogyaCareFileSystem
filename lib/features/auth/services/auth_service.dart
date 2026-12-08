// FRONTEND ONLY - M1-02 - No Backend Logic Here
// Backend ready ayyedaka - Local Synthetic Response vadutham

class AuthService {
  static const demoOtp = '123456'; // Demo OTP - Test Build Only - Ticket AC2, AC4
  static int _resendCount = 0;
  static String? _lastPhone;
  static DateTime? _firstResendTime;

  static String normalizePhone(String raw) {
    var p = raw.trim().replaceAll(' ', '').replaceAll('-', '');
    if (p.startsWith('+91')) return p;
    if (p.startsWith('91') && p.length == 12) return '+$p';
    if (p.length == 10) return '+91$p';
    return p;
  }

  static bool isValidIndianPhone(String raw) {
    final p = normalizePhone(raw);
    return RegExp(r'^\+91[6-9]\d{9}$').hasMatch(p);
  }

  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';
    // TODO - Backend Ready Ayyaka - POST /functions/v1/verifyOtp call cheyyali
    if (_lastPhone != phone) {
      _lastPhone = phone;
      _resendCount = 0;
      _firstResendTime = DateTime.now();
    }
    if (_firstResendTime != null &&
      DateTime.now().difference(_firstResendTime!).inHours >= 1) {
      _resendCount = 0;
      _firstResendTime = DateTime.now();
    }
    _resendCount++;
  if (_resendCount > 2) {
    return 'LIMIT_REACHED';
  }
    await Future.delayed(const Duration(seconds: 1));
    return null;
  }

  Future<Map<String, dynamic>> verifyOtp(String rawPhone, String code) async {
    final phone = normalizePhone(rawPhone);
    await Future.delayed(const Duration(seconds: 1));
    if (code != demoOtp) throw Exception('WRONG_CODE');
    return {
      'userId': 'demo-user-$phone',
      'phone': phone,
      'locale': 'en',
      'requestedRole': 'patient',
      'effectiveRoles': ['patient'],
      'isApproved': true,
    };
  }

  Future<Map<String, dynamic>> getProfileById(String id) async {
    return {
      'userId': id,
      'phone': '',
      'locale': 'en',
      'requestedRole': 'patient',
      'effectiveRoles': ['patient'],
      'isApproved': true,
    };
  }

  Future<void> updatePreferences({required String userId, String? locale, String? requestedRole}) async {
    // TODO - Backend Ready Ayyaka - PATCH /v1/me/preferences call cheyyali
  }

  Future<void> signOut(String? userId) async {
    // TODO - Backend Ready Ayyaka - POST /auth/v1/logout call cheyyali
  }
}