import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthTokenSession {
  const AuthTokenSession({
    required this.accessToken,
    this.expiresAt,
    this.isExpired = false,
  });

  final String accessToken;
  final int? expiresAt;
  final bool isExpired;

  bool needsRefresh(DateTime now) {
    if (isExpired) return true;
    final int? expiry = expiresAt;
    if (expiry == null) return false;
    final int nowSeconds = now.millisecondsSinceEpoch ~/ 1000;
    return expiry - nowSeconds <= 60;
  }
}

class AuthService {
  SupabaseClient get _client => Supabase.instance.client;

  static String? authToken;

  static Future<void> saveToken(String token) async {
    authToken = null;
    final prefs = await SharedPreferences.getInstance();
    final bool saved = await prefs.setString('auth_token', token);
    if (!saved) throw StateError('Could not persist Supabase access token');
    authToken = token;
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

  static Future<String?> ensureToken() async {
    try {
      final auth = Supabase.instance.client.auth;
      return await _ensureToken(
        currentSession: () async => _tokenSession(auth.currentSession),
        refreshSession: () async {
          final AuthResponse response = await auth.refreshSession();
          return _tokenSession(response.session);
        },
        signInAnonymously: () async {
          final AuthResponse response = await auth.signInAnonymously();
          return _tokenSession(response.session);
        },
        persistToken: saveToken,
        clearToken: clearToken,
        now: DateTime.now,
      );
    } catch (e) {
      debugPrint('ensureToken failed: $e');
      try {
        await clearToken();
      } catch (clearError) {
        debugPrint('Could not clear invalid persisted token: $clearError');
      }
      return null;
    }
  }

  @visibleForTesting
  static Future<String?> ensureTokenForTesting({
    required Future<AuthTokenSession?> Function() currentSession,
    required Future<AuthTokenSession?> Function() refreshSession,
    required Future<AuthTokenSession?> Function() signInAnonymously,
    required Future<void> Function(String token) persistToken,
    required Future<void> Function() clearToken,
    required DateTime Function() now,
  }) {
    return _ensureToken(
      currentSession: currentSession,
      refreshSession: refreshSession,
      signInAnonymously: signInAnonymously,
      persistToken: persistToken,
      clearToken: clearToken,
      now: now,
    );
  }

  static AuthTokenSession? _tokenSession(Session? session) {
    if (session == null) return null;
    return AuthTokenSession(
      accessToken: session.accessToken,
      expiresAt: session.expiresAt,
      isExpired: session.isExpired,
    );
  }

  static Future<String?> _ensureToken({
    required Future<AuthTokenSession?> Function() currentSession,
    required Future<AuthTokenSession?> Function() refreshSession,
    required Future<AuthTokenSession?> Function() signInAnonymously,
    required Future<void> Function(String token) persistToken,
    required Future<void> Function() clearToken,
    required DateTime Function() now,
  }) async {
    final AuthTokenSession? current = await currentSession();
    if (current != null && current.accessToken.isNotEmpty) {
      if (!current.needsRefresh(now())) {
        return _persistValidToken(
          current.accessToken,
          persistToken,
          clearToken,
        );
      }
      final AuthTokenSession? refreshed = await _tryGetSession(refreshSession);
      if (_isUsable(refreshed, now())) {
        final String token = refreshed!.accessToken;
        return _persistValidToken(token, persistToken, clearToken);
      }
      await clearToken();
      return null;
    }

    final AuthTokenSession? refreshed = await _tryGetSession(refreshSession);
    if (_isUsable(refreshed, now())) {
      final String token = refreshed!.accessToken;
      return _persistValidToken(token, persistToken, clearToken);
    }
    await clearToken();

    final AuthTokenSession? anonymous =
        await _tryGetSession(signInAnonymously);
    if (!_isUsable(anonymous, now())) return null;
    final String token = anonymous!.accessToken;
    return _persistValidToken(token, persistToken, clearToken);
  }

  static Future<String?> _persistValidToken(
    String token,
    Future<void> Function(String token) persistToken,
    Future<void> Function() clearToken,
  ) async {
    try {
      await persistToken(token);
      return token;
    } catch (e) {
      debugPrint('Could not persist valid Supabase access token: $e');
      try {
        await clearToken();
      } catch (clearError) {
        debugPrint('Could not clear stale persisted token: $clearError');
      }
      return token;
    }
  }

  static Future<AuthTokenSession?> _tryGetSession(
    Future<AuthTokenSession?> Function() getSession,
  ) async {
    try {
      return await getSession();
    } catch (_) {
      return null;
    }
  }

  static bool _isUsable(AuthTokenSession? session, DateTime now) {
    return session != null &&
        session.accessToken.isNotEmpty &&
        !session.needsRefresh(now);
  }

  Future<String?> _ensureSupabaseSession() async {
    return ensureToken();
  }

  Future<Map<String, String>> _authHeaders() async {
    final token = await _ensureSupabaseSession();
    if (token == null || token.isEmpty) {
      throw Exception('INVALID_TOKEN');
    }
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