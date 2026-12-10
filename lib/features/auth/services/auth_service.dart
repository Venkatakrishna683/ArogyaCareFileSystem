// Frontend-only - Supabase Backend M1-01 ki call chesthadhi
// Backend logic ni ikkada malli rayam - Backend API ni pilustham matrame
// Task Prakaram - Backend lo - 3 Functions matrame - getMe, verifyOtp, updatePreferences
// CUSTOM WAY - Supabase Phone / Twilio - Vadamu - Money - Pettamu
// Request OTP - Backend ki Call Ledu - OTP Screen ki - Velthadhi Matrame
// Verify OTP - verifyOtp Function matrame
// No hardcoded demo number / demo OTP - User - Type - Cheyyali
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthService {
  SupabaseClient get _client => Supabase.instance.client;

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

  // Request OTP - Backend ki Call - Velladhu - Twilio - Avsaram - Ledu
  // Number Valid ah - Ani - Matrame - Check - Chesi - OTP Screen ki - Pampistham
  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';
    // No signInWithOtp - No auth/v1/otp - No Twilio - No Money
    debugPrint('Custom OTP - OTP Screen ki velthunnam - Phone: $phone');
    return null;
  }

  // Verify OTP - Backend Function verifyOtp - CamelCase - Exact Peru
  // Ikkada - Matrame - Backend ki - Call - Velthadhi
  // Backend Demo - 9876543210 / 123456 - Tho - Match - Avvalani - Anni Formats - Pampistham
  Future<Map<String, dynamic>> verifyOtp(String rawPhone, String code) async {
    final phone = normalizePhone(rawPhone); // +919876543210
    final phone10 = phone.replaceAll('+91', '').replaceAll(' ', ''); // 9876543210
    final otpStr = code.trim(); // "123456" - String
    final otpNum = int.tryParse(otpStr) ?? 0; // 123456 - Number

    debugPrint('VERIFY SENDING - phone10: [$phone10] - phoneFull: [$phone] - otpStr: [$otpStr] - otpNum: [$otpNum]');

    final res = await _client.functions.invoke(
      'verifyOtp',
      body: {
        'phone': phone10,
        'phoneNumber': phone10,
        'fullPhone': phone,
        'otp': otpStr,
        'code': otpStr,
        'otpNumber': otpNum,
      },
    );
    final data = res.data;
    debugPrint('VERIFY RESPONSE: $data');
    if (data is! Map) throw Exception('WRONG_CODE');
    final map = Map<String, dynamic>.from(data as Map);
    if (map['error'] != null) throw Exception(map['error'].toString());
    return {
      'userId': map['userId'] ?? '',
      'phone': map['phone'] ?? phone,
      'locale': map['locale'] ?? 'en',
      'requestedRole': map['requestedRole'] ?? 'patient',
      'effectiveRoles': map['effectiveRoles'] ?? ['patient'],
      'isApproved': map['isApproved'] ?? true,
    };
  }

  // getMe - Backend Function
  Future<Map<String, dynamic>> getProfileById(String id) async {
    final res = await _client.functions.invoke(
      'getMe',
      method: HttpMethod.get,
    );
    final data = Map<String, dynamic>.from(res.data as Map);
    return {
      'userId': data['userId'] ?? id,
      'phone': data['phone'] ?? '',
      'locale': data['locale'] ?? 'en',
      'requestedRole': data['requestedRole'] ?? 'patient',
      'effectiveRoles': data['effectiveRoles'] ?? ['patient'],
      'isApproved': data['isApproved'] ?? true,
    };
  }

  // updatePreferences - Backend Function
  Future<void> updatePreferences({
    required String userId,
    String? locale,
    String? requestedRole,
  }) async {
    await _client.functions.invoke(
      'updatePreferences',
      body: {'locale': locale, 'requestedRole': requestedRole},
    );
  }

  Future<void> signOut(String? userId) async {
    try {
      await _client.auth.signOut();
    } catch (e) {
      debugPrint('signOut failed: $e');
    }
  }
}