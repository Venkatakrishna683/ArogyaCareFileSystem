// Frontend-only - Supabase Backend M1-01 ki call chesthadhi
// BACKEND CONTRACT - M1-01 AC4 Prakaram Demo OTP Matrame:
// requestOtp: BACKEND LO LEDU - Call chesthe SERVICE_UNAVAILABLE vasthundhi - Manager P1
// verifyOtp: { phone: "<10-digit-phone>", otp: "<6-digit-otp>" } -> { success: true } - Token Ivvadhu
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

  // ✅ FIX - M1-04 - Draft kuda idhe token vadali - Token source okkate
  // Public chesam - DraftApiService ikkada nunchi ne token theesukuntundhi
  static Future<String?> ensureToken() async {
    await loadToken();
    if (authToken != null && authToken!.isNotEmpty) return authToken;
    try {
      var session = Supabase.instance.client.auth.currentSession;
      if (session != null && session.accessToken.isNotEmpty) {
        await saveToken(session.accessToken);
        return session.accessToken;
      }
      // ✅ FIX - Session lekapothe refresh try cheyyi - kottha anonymous create cheyyaku
      // Kottha anonymous create chesthe patientId == user.id break avthundhi - 403 vasthundhi
      try {
        final res = await Supabase.instance.client.auth.refreshSession();
        final refreshed = res.session?.accessToken;
        if (refreshed != null && refreshed.isNotEmpty) {
          await saveToken(refreshed);
          return refreshed;
        }
      } catch (_) {}
      // ✅ FIX - Refresh kuda fail ayithe matrame kottha anonymous - App restart taruvatha session lekapothe
      // Ikkada kottha session create chesthe - getMe kuda adhe session tho profile create chesthundhi
      // Kabatti patientId == user.id match avthundhi
      final res = await Supabase.instance.client.auth.signInAnonymously();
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

  Future<String?> _ensureSupabaseSession() async {
    // ✅ FIX - Backend token already unte - Anonymous tho overwrite cheyyaku
    // Backend token pothe phone -> profile link pothundhi - AC1 / AC7 fail
    return ensureToken();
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
    // ✅ Backend M1-01 lo 5 roles ki grant check untundhi - Mapping kosam matrame
    // Frontend Task 2 UI lo 3 roles matrame chupistham - Patient / Doctor / Pharmacy
    if (r == 'family member' || r == 'family' || r == 'familymember') return 'Family Member';
    if (r == 'doctor') return 'Doctor';
    if (r == 'pharmacy') return 'Pharmacy';
    if (r == 'hospital admin' || r == 'hospitaladmin' || r == 'admin') return 'Hospital Admin';
    if (r == 'patient') return 'Patient';
    return role.trim();
  }

  // ✅ FIX - Issue 1 - Manager P1 - requestOtp backend lo ledu
  // invoke('requestOtp') chesthe SERVICE_UNAVAILABLE vasthundhi
  // Backend lo verifyOtp matrame undhi - Kabatti call cheyyam
  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';
    debugPrint('requestOtp skipped - Backend has only verifyOtp');
    return null;
  }

  // ✅ FIXED - P1 - No Synthetic Profile
  // verifyOtp tarvatha getMe() call chesi Real Backend Profile matrame return cheyyi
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
    if (data is! Map) throw Exception('WRONG_CODE');

    var map = Map<String, dynamic>.from(data);
    if (map['data'] is Map) map = Map<String, dynamic>.from(map['data'] as Map);

    if (map['error'] != null) {
      final err = map['error'].toString();
      // ✅ FIX - Review Comment + AC6 - == kadu contains vadali
      // FunctionsHttpException lopala OTP_ALREADY_USED untundhi
      if (err.contains('OTP_ALREADY_USED') || err.contains('already used')) {
        throw Exception('OTP_ALREADY_USED');
      }
      if (err.contains('USE_SUPABASE_AUTH')) throw Exception('USE_SUPABASE_AUTH');
      if (err.contains('WRONG_CODE') || err.contains('INVALID_OTP')) throw Exception('WRONG_CODE');
      if (err.contains('OTP_EXPIRED') || err.contains('EXPIRED')) throw Exception('OTP_EXPIRED');
      throw Exception(err);
    }

    if (map['success'] != true) {
      if (map['message'] != null) throw Exception(map['message'].toString());
      throw Exception('WRONG_CODE');
    }

    // ✅ FIX - Backend Token Ivvadhu ani contract lo undhi
    // Kani future lo backend token isthe save chesko - Anonymous tho overwrite cheyyaku
    final backendToken = (map['access_token'] as String? ?? '').trim();
    if (backendToken.isNotEmpty) {
      await saveToken(backendToken);
    }

    // ✅ Step 1 - Session ensure cheyyi - Backend token unte adhe vadali - Anonymous OFF ayina OTP pass avvali
    final token = await _ensureSupabaseSession();
    final hasSession = token != null && token.isNotEmpty;

    // ✅ Step 2 - Real Profile - getMe() direct call - Empty id vaddu
    // Session lekapothe getMe call cheyyaku - Backend 401 isthundhi - OTP matram pass
    Map<String, dynamic>? realProfile;
    if (hasSession) {
      try {
        realProfile = await getMe();
      } catch (e) {
        // ✅ getMe fail ayithe OTP fail kadu - Profile lekunda munduku vellu
        // Provider getMe malli try cheyyakudadhu - Ikkada throw cheyyaku
        debugPrint('getMe after verifyOtp failed (OTP still pass): $e');
        realProfile = null;
      }
    }

    // ✅ Step 3 - Real data matrame return - Fake profile ledu
    return {
      'success': true,
      'phone': phone,
      'authenticated': hasSession,
      'needsProfile': realProfile == null,
      'profile': realProfile,
    };
  }

  // ✅ FIX - getMe() - Backend profile matrame - Fake field pettam
  Future<Map<String, dynamic>> getMe() async {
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

    Map<String, dynamic>? profileMap;
    if (map['profile'] is Map) {
      profileMap = Map<String, dynamic>.from(map['profile'] as Map);
    } else if (map['user'] is Map) {
      profileMap = Map<String, dynamic>.from(map['user'] as Map);
    } else {
      profileMap = map;
    }

    final userId = (profileMap['userId'] ?? profileMap['id'] ?? profileMap['user_id'] ?? '').toString();
    if (userId.isEmpty) throw Exception('INVALID_PROFILE_RESPONSE');

    return {
      'userId': userId,
      'phone': profileMap['phone'] ?? '',
      'locale': profileMap['locale'] ?? profileMap['language'] ?? 'en',
      'requestedRole': (profileMap['requestedRole'] ?? profileMap['role'] ?? '').toString(),
      'effectiveRoles': profileMap['effectiveRoles'] ?? profileMap['roles'] ?? [],
      'isApproved': profileMap['isApproved'] ?? profileMap['approved'] ?? profileMap['is_approved'] ?? false,
    };
  }

  Future<Map<String, dynamic>> getProfileById(String id) async {
    return getMe();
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

  Future<bool> signOut(String? userId) async {
    try {
      await _client.auth.signOut();
      await clearToken();
      return true;
    } catch (e) {
      debugPrint('signOut failed - token NOT cleared: $e');
      return false;
    }
  }
}