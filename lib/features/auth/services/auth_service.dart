// Frontend-only - Supabase Backend M1-01 ki call chesthadhi
// BACKEND CONTRACT:
// verifyOtp: { phone: "9876543210", otp: "123456" } -> { success: true } - Token Ivvadhu
// getMe / updatePreferences: Authorization Bearer Supabase JWT kavali
// WAY 1: Anonymous ON unte Token vasthundhi - OFF unna kuda OTP Pass avvali - OTP ni Anonymous tho aapakudadhu
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthService {
  SupabaseClient get _client => Supabase.instance.client;

  static String? authToken;

  static Future<void> saveToken(String token) async {
    authToken = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_token', token);
  }

  static Future<void> loadToken() async {
    if (authToken != null && authToken!.isNotEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    authToken = prefs.getString('auth_token');
  }

  static Future<void> clearToken() async {
    authToken = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
  }

  // Anonymous Session - Optional - Fail ayina Throw cheyyaku - OTP ni aapakudadhu
  Future<String?> _ensureSupabaseSession() async {
    try {
      var session = _client.auth.currentSession;
      if (session != null && session.accessToken.isNotEmpty) {
        await saveToken(session.accessToken);
        return session.accessToken;
      }
      final res = await _client.auth.signInAnonymously();
      final token = res.session?.accessToken;
      if (token != null && token.isNotEmpty) {
        await saveToken(token);
        debugPrint('SUPABASE SESSION CREATED - Anonymous');
        return token;
      }
    } catch (e) {
      debugPrint('Anonymous session ledu: $e - OTP / Login continue avthundhi');
      return null;
    }
    return null;
  }

  Future<Map<String, String>> _authHeaders() async {
    final token = await _ensureSupabaseSession();
    if (token == null || token.isEmpty) return {};
    return {'Authorization': 'Bearer $token'};
  }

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

  static String phone10(String raw) {
    return normalizePhone(raw).replaceAll('+91', '').replaceAll(' ', '');
  }

  static String toBackendRole(String role) {
    final r = role.trim().toLowerCase();
    if (r == 'family member' || r == 'family' || r == 'familymember') return 'Family Member';
    if (r == 'doctor') return 'Doctor';
    if (r == 'pharmacy') return 'Pharmacy';
    if (r == 'hospital admin' || r == 'hospitaladmin' || r == 'admin') return 'Hospital Admin';
    return 'Patient';
  }

  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';
    debugPrint('Custom OTP - OTP Screen ki velthunnam - Phone: $phone');
    return null;
  }

  Future<Map<String, dynamic>> verifyOtp(String rawPhone, String code) async {
    final phone = normalizePhone(rawPhone);
    final p10 = phone10(rawPhone);
    final otpStr = code.trim();
    if (otpStr.length != 6) throw Exception('INVALID_OTP');
    final res = await _client.functions.invoke(
      'verifyOtp',
      body: {'phone': p10, 'otp': otpStr},
    );
    final data = res.data;
    debugPrint('VERIFY RESPONSE: $data');
    if (data is! Map) throw Exception('WRONG_CODE');
    var map = Map<String, dynamic>.from(data);
    if (map['data'] is Map) map = Map<String, dynamic>.from(map['data'] as Map);
    if (map['error'] != null) {
      final err = map['error'].toString();
      if (err == 'OTP_ALREADY_USED') throw Exception('OTP_ALREADY_USED');
      if (err == 'USE_SUPABASE_AUTH') throw Exception('USE_SUPABASE_AUTH');
      throw Exception(err);
    }
    if (map['success'] == true) {
      // ✅ FIX - Manager Comment - No Synthetic Profile
      // Backend - success Matrame - Ichindhi - userId / role / token - Ivvledu
      // Kabatti - Manam - Fake - userId / role - Create - Cheyyakudadhu
      // Real - Identity - getMe - Nunchi - Matrame - Vasthundhi
      await _ensureSupabaseSession();
      return {
        'success': true,
        'phone': phone,
        'authenticated': false,
        'needsProfile': true,
      };
    }
    if (map['message'] != null && map['success'] == false) {
      throw Exception(map['message'].toString());
    }
    throw Exception('WRONG_CODE');
  }

  Future<Map<String, dynamic>> getProfileById(String id) async {
    final headers = await _authHeaders();
    final res = await _client.functions.invoke(
      'getMe',
      method: HttpMethod.get,
      headers: headers,
    );
    final data = res.data;
    if (data is! Map) throw Exception('INVALID_PROFILE_RESPONSE');
    var map = Map<String, dynamic>.from(data);
    if (map['data'] is Map) map = Map<String, dynamic>.from(map['data'] as Map);
    if (map['error'] != null) throw Exception(map['error'].toString());
    if (map['userId'] == null && map['id'] == null && map['user_id'] == null) {
      throw Exception('INVALID_PROFILE_RESPONSE');
    }
    return {
      'userId': (map['userId'] ?? map['id'] ?? map['user_id'] ?? id).toString(),
      'phone': map['phone'] ?? '',
      'locale': map['locale'] ?? 'en',
      'requestedRole': (map['requestedRole'] ?? map['role'] ?? 'Patient').toString(),
      'effectiveRoles': map['effectiveRoles'] ?? ['Patient'],
      'isApproved': map['isApproved'] ?? map['approved'] ?? false,
    };
  }

  Future<void> updatePreferences({
    required String userId,
    String? locale,
    String? requestedRole,
  }) async {
    final headers = await _authHeaders();
    final backendRole = requestedRole != null ? toBackendRole(requestedRole) : null;
    final res = await _client.functions.invoke(
      'updatePreferences',
      headers: headers,
      body: {'userId': userId, 'locale': locale, 'requestedRole': backendRole},
    );
    final data = res.data;
    if (data is Map) {
      var map = Map<String, dynamic>.from(data);
      if (map['data'] is Map) map = Map<String, dynamic>.from(map['data'] as Map);
      if (map['error'] != null) throw Exception(map['error'].toString());
    }
  }

  Future<void> signOut(String? userId) async {
    // FIX - Review Comment - signOut() must NOT suppress exceptions
    // Fail Ayithe Error ni Propagate Cheyyi - Token Clear Cheyyaku - Provider return false chesthundhi
    // Success Ayithe Matrame Token Clear Cheyyi - Supabase + Local State Consistent Ga Untundhi
    await _client.auth.signOut();
    await clearToken();
  }
}