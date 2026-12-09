// Frontend-only - Supabase Backend M1-01 ki call chesthadhi
// Backend logic ni ikkada malli rayam - Backend API ni pilustham matrame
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

  // M1-01 Supabase - requestOtp - Supabase Auth OTP pampisthadhi
  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';
    try {
      await _client.auth.signInWithOtp(phone: phone);
      return null;
    } on AuthException catch (e) {
      final msg = e.message.toLowerCase();
      if (msg.contains('limit') || msg.contains('too many')) {
        return 'LIMIT_REACHED';
      }
      // STEP 8 FIX - Unsupported phone provider - Backend lo provider OFF
      // User ki raw English error vaddu - Log lo matrame - User ki SERVICE_UNAVAILABLE
      if (msg.contains('unsupported phone provider') ||
          msg.contains('phone provider') ||
          msg.contains('unsupported')) {
        debugPrint('Supabase phone provider not configured: ${e.message}');
        return 'SERVICE_UNAVAILABLE';
      }
      debugPrint('requestOtp failed: ${e.message}');
      return 'SERVICE_UNAVAILABLE';
    } catch (e) {
      debugPrint('requestOtp failed: $e');
      return 'SERVICE_UNAVAILABLE';
    }
  }

  // M1-01 Supabase - POST /functions/v1/verifyOtp
  Future<Map<String, dynamic>> verifyOtp(String rawPhone, String code) async {
    final phone = normalizePhone(rawPhone);
    final res = await _client.auth.verifyOTP(
      phone: phone,
      token: code,
      type: OtpType.sms,
    );
    final user = res.user;
    if (user == null) throw Exception('WRONG_CODE');
    // Profile - Backend getMe nundi theesukuntam - Ikkada fake profile create cheyyam
    final profile = await getProfileById(user.id);
    return profile;
  }

  // M1-01 Supabase - GET /functions/v1/getMe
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

  // M1-01 Supabase - POST /functions/v1/updatePreferences
  Future<void> updatePreferences({
    required String userId,
    String? locale,
    String? requestedRole,
  }) async {
    await _client.functions.invoke(
      'updatePreferences',
      body: {
        'locale': locale,
        'requestedRole': requestedRole,
      },
    );
  }

  // M1-01 Supabase - Real signOut - Session revoke Backend lo avthadhi
  Future<void> signOut(String? userId) async {
    await _client.auth.signOut();
  }
}