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

  static bool _sessionNeedsRefresh(Session session) {
    if (session.isExpired) return true;
    final int? expiresAt = session.expiresAt;
    if (expiresAt == null) return false;
    final int nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return expiresAt - nowSeconds <= 60;
  }

  static Future<String?> ensureToken() async {
    try {
      final Session? session = Supabase.instance.client.auth.currentSession;
      if (session != null && session.accessToken.isNotEmpty) {
        if (!_sessionNeedsRefresh(session)) {
          await saveToken(session.accessToken);
          return session.accessToken;
        }
        try {
          final AuthResponse res =
              await Supabase.instance.client.auth.refreshSession();
          final String? refreshed = res.session?.accessToken;
          if (refreshed != null && refreshed.isNotEmpty) {
            await saveToken(refreshed);
            return refreshed;
          }
        } catch (_) {}
        await clearToken();
        return null;
      }
      try {
        final AuthResponse res =
            await Supabase.instance.client.auth.refreshSession();
        final String? refreshed = res.session?.accessToken;
        if (refreshed != null && refreshed.isNotEmpty) {
          await saveToken(refreshed);
          return refreshed;
        }
      } catch (_) {}
      await clearToken();
      final AuthResponse res =
          await Supabase.instance.client.auth.signInAnonymously();
      final String? token = res.session?.accessToken;
      if (token != null && token.isNotEmpty) {
        await saveToken(token);
        return token;
      }
    } catch (e) {
      debugPrint('ensureToken failed: $e');
      return null;
    }
    return null;
  }

  Future<String?> _ensureSupabaseSession() async {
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
    if (r == 'family member' || r == 'family' || r == 'familymember') {
      return 'Family Member';
    }
    if (r == 'doctor') return 'Doctor';
    if (r == 'pharmacy') return 'Pharmacy';
    if (r == 'hospital admin' || r == 'hospitaladmin' || r == 'admin') {
      return 'Hospital Admin';
    }
    if (r == 'patient') return 'Patient';
    return role.trim();
  }

  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';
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
    if (data is! Map) throw Exception('WRONG_CODE');
    var map = Map<String, dynamic>.from(data);
    if (map['data'] is Map) {
      map = Map<String, dynamic>.from(map['data'] as Map);
    }
    if (map['error'] != null) {
      final err = map['error'].toString();
      if (err.contains('OTP_ALREADY_USED') || err.contains('already used')) {
        throw Exception('OTP_ALREADY_USED');
      }
      if (err.contains('USE_SUPABASE_AUTH')) {
        throw Exception('USE_SUPABASE_AUTH');
      }
      if (err.contains('WRONG_CODE') || err.contains('INVALID_OTP')) {
        throw Exception('WRONG_CODE');
      }
      if (err.contains('OTP_EXPIRED') || err.contains('EXPIRED')) {
        throw Exception('OTP_EXPIRED');
      }
      throw Exception(err);
    }
    if (map['success'] != true) {
      if (map['message'] != null) throw Exception(map['message'].toString());
      throw Exception('WRONG_CODE');
    }
    final backendToken = (map['access_token'] as String? ?? '').trim();
    if (backendToken.isNotEmpty) {
      await saveToken(backendToken);
    }
    final token = await _ensureSupabaseSession();
    final hasSession = token != null && token.isNotEmpty;
    Map<String, dynamic>? realProfile;
    if (hasSession) {
      try {
        realProfile = await getMe();
      } catch (e) {
        debugPrint('getMe after verifyOtp failed: $e');
        realProfile = null;
      }
    }
    return {
      'success': true,
      'phone': phone,
      'authenticated': hasSession,
      'needsProfile': realProfile == null,
      'profile': realProfile,
    };
  }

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
    if (map['data'] is Map) {
      map = Map<String, dynamic>.from(map['data'] as Map);
    }
    if (map['error'] != null) throw Exception(map['error'].toString());
    Map<String, dynamic>? profileMap;
    if (map['profile'] is Map) {
      profileMap = Map<String, dynamic>.from(map['profile'] as Map);
    } else if (map['user'] is Map) {
      profileMap = Map<String, dynamic>.from(map['user'] as Map);
    } else {
      profileMap = map;
    }
    final userId =
        (profileMap['userId'] ?? profileMap['id'] ?? profileMap['user_id'] ?? '')
            .toString();
    if (userId.isEmpty) throw Exception('INVALID_PROFILE_RESPONSE');
    return {
      'userId': userId,
      'phone': profileMap['phone'] ?? '',
      'locale': profileMap['locale'] ?? profileMap['language'] ?? 'en',
      'requestedRole':
          (profileMap['requestedRole'] ?? profileMap['role'] ?? '').toString(),
      'effectiveRoles':
          profileMap['effectiveRoles'] ?? profileMap['roles'] ?? [],
      'isApproved': profileMap['isApproved'] ??
          profileMap['approved'] ??
          profileMap['is_approved'] ??
          false,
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
    final backendRole =
        requestedRole != null ? toBackendRole(requestedRole) : null;
    final res = await _client.functions.invoke(
      'updatePreferences',
      headers: headers,
      body: {'userId': userId, 'locale': locale, 'requestedRole': backendRole},
    );
    final data = res.data;
    if (data is Map) {
      var map = Map<String, dynamic>.from(data);
      if (map['data'] is Map) {
        map = Map<String, dynamic>.from(map['data'] as Map);
      }
      if (map['error'] != null) throw Exception(map['error'].toString());
    }
  }

  Future<bool> signOut(String? userId) async {
    try {
      await _client.auth.signOut();
      await clearToken();
      return true;
    } catch (e) {
      debugPrint('signOut failed: $e');
      return false;
    }
  }
}