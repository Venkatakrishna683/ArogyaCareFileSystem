// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';
import '../../../core/l10n/app_strings.dart';

// Frontend-only - Backend M1-01 - 3 Functions matrame
// No hardcoded auth codes / keys - Config via --dart-define only
// BACKEND CONTRACT:
// verifyOtp: { phone: "9876543210", otp: "123456" } -> { success: true } - Token Ivvadhu
// getMe: Authorization Bearer Supabase JWT -> { userId, locale, requestedRole, effectiveRoles, approved, phone }
// updatePreferences: Authorization Bearer JWT + { locale: "Telugu", requestedRole: "Patient" }
class AuthProvider extends ChangeNotifier {
  final _service = AuthService();
  bool isLoading = false;
  String selectedLanguage = 'English';
  String? phone;
  String? error;
  ProfileModel? profile;
  int resendCooldown = 0;
  Timer? _timer;

  bool get isLoggedIn => profile != null;

  String get locale {
    switch (selectedLanguage) {
      case 'Telugu':
        return 'te';
      case 'Hindi':
        return 'hi';
      case 'Kannada':
        return 'kn';
      case 'English':
      default:
        return 'en';
    }
  }

  String t(String key) => AppStrings.get(locale, key);

  void setLanguage(String lang) {
    selectedLanguage = lang;
    notifyListeners();
  }

  String _backendLocaleToLanguage(String? backendLocale) {
    final v = (backendLocale ?? '').trim().toLowerCase();
    if (v == 'telugu' || v == 'te') return 'Telugu';
    if (v == 'hindi' || v == 'hi') return 'Hindi';
    if (v == 'kannada' || v == 'kn') return 'Kannada';
    return 'English';
  }

  bool _parseApproved(Map data) {
    if (data['isApproved'] is bool) return data['isApproved'] as bool;
    if (data['approved'] is bool) return data['approved'] as bool;
    if (data['is_approved'] is bool) return data['is_approved'] as bool;
    return false;
  }

  String _cleanBackendError(Object e) {
    if (e is SocketException ||
        e.toString().contains('SocketException') ||
        e.toString().contains('Failed host lookup') ||
        e.toString().contains('Network is unreachable') ||
        e.toString().contains('Connection failed')) {
      return t('offline');
    }
    final raw = e.toString().replaceAll('Exception: ', '').trim();
    if (raw == 'OTP_ALREADY_USED') return t('otp_already_used');
    if (raw == 'USE_SUPABASE_AUTH') return t('token_missing');
    if (raw == 'WRONG_CODE' || raw == 'INVALID_OTP' || raw == 'OTP_INVALID') return t('wrong_code');
    if (raw == 'OTP_EXPIRED' || raw == 'EXPIRED') return t('expired');
    if (raw == 'INVALID_ROLE') return t('invalid_role');
    if (raw == 'INVALID_PROFILE_RESPONSE' || raw == 'PROFILE_NOT_FOUND') return t('profile_not_found');
    if (raw == 'UNAUTHORIZED' || raw == 'INVALID_TOKEN') return t('token_missing');
    if (raw == 'ANONYMOUS_DISABLED' || raw == 'anonymous_provider_disabled') return t('token_missing');
    if (raw == 'LIMIT_REACHED') return t('limit');
    if (raw == 'SERVICE_UNAVAILABLE') return t('service_unavailable');
    if (raw.contains('FunctionsHttpException')) return t('service_unavailable');
    return t('service_unavailable');
  }

  Future<void> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = prefs.getString('saved_language');
    if (savedLang != null) selectedLanguage = savedLang;

    final savedUserId = prefs.getString('saved_user_id');
    final savedPhone = prefs.getString('saved_phone');
    if (savedUserId == null || savedUserId.isEmpty) {
      profile = null;
      phone = null;
      notifyListeners();
      return;
    }
    try {
      final data = await _service.getMe();
      selectedLanguage = _backendLocaleToLanguage(data['locale'] as String?);
      final backendPhone = (data['phone'] as String? ?? '').trim();
      final finalPhone = backendPhone.isNotEmpty ? backendPhone : (savedPhone ?? '');
      profile = ProfileModel(
        userId: data['userId'] as String,
        phone: finalPhone,
        locale: data['locale'] as String? ?? locale,
        requestedRole: (data['requestedRole'] as String? ?? '').isNotEmpty
            ? data['requestedRole'] as String
            : 'Patient',
        effectiveRoles: List<String>.from(data['effectiveRoles'] ?? []),
        isApproved: _parseApproved(data),
      );
      phone = profile!.phone;
    } catch (e) {
      debugPrint('Restore failed, revoking stale session: $e');
      try {
        await _service.signOut(savedUserId);
      } catch (_) {}
      await prefs.remove('saved_phone');
      await prefs.remove('saved_user_id');
      await prefs.remove('pending_phone');
      await prefs.remove('saved_role');
      await prefs.remove('auth_token');
      profile = null;
      phone = null;
    }
    notifyListeners();
  }

  Future<void> restoreOtpState() async {
    final prefs = await SharedPreferences.getInstance();
    final pendingPhone = prefs.getString('pending_phone');
    if (pendingPhone != null && profile == null) phone = pendingPhone;
    final lastOtp = prefs.getInt('last_otp_time') ?? 0;
    final diff = DateTime.now().millisecondsSinceEpoch - lastOtp;
    if (diff < 30000) {
      resendCooldown = ((30000 - diff) / 1000).ceil();
      _startTimer();
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (resendCooldown <= 0) {
        _timer?.cancel();
      } else {
        resendCooldown--;
      }
      notifyListeners();
    });
  }

  Future<bool> sendOtp(String phoneNumber) async {
    if (isLoading) return false;
    isLoading = true;
    error = null;
    notifyListeners();
    final normalized = AuthService.normalizePhone(phoneNumber);
    final prefsEarly = await SharedPreferences.getInstance();
    await prefsEarly.setString('pending_phone', normalized);
    phone = normalized;

    final err = await _service.requestOtp(phoneNumber);
    isLoading = false;
    if (err != null) {
      if (err == 'INVALID_NUMBER') {
        error = t('invalid_number');
      } else if (err == 'LIMIT_REACHED') {
        _timer?.cancel();
        resendCooldown = 3600;
        _startTimer();
        error = t('limit');
      } else if (err == 'SERVICE_UNAVAILABLE') {
        error = t('service_unavailable');
      } else {
        error = _cleanBackendError(err);
      }
      notifyListeners();
      return false;
    }
    phone = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('last_otp_time', DateTime.now().millisecondsSinceEpoch);
    await prefs.setString('pending_phone', phone!);
    resendCooldown = 30;
    _startTimer();
    notifyListeners();
    return true;
  }

  Future<bool> resendOtp() async {
    if (resendCooldown > 0) return false;
    if (phone == null) return false;
    return sendOtp(phone!);
  }

  Future<bool> verifyOtp(String phoneNumber, String otp) async {
    if (isLoading) return false;
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final data = await _service.verifyOtp(phoneNumber, otp);
      if (data['success'] != true) throw Exception('WRONG_CODE');

      final verifiedPhone = (data['phone'] as String? ?? '').trim();
      phone = verifiedPhone.isNotEmpty ? verifiedPhone : AuthService.normalizePhone(phoneNumber);

      Map<String, dynamic>? profileData;
      if (data['profile'] is Map) {
        profileData = Map<String, dynamic>.from(data['profile'] as Map);
      } else {
        profileData = await _service.getMe();
      }

      profile = ProfileModel(
        userId: profileData['userId'] as String,
        phone: (profileData['phone'] as String? ?? '').trim().isNotEmpty
            ? (profileData['phone'] as String)
            : phone!,
        locale: profileData['locale'] as String? ?? locale,
        requestedRole: (profileData['requestedRole'] as String? ?? '').isNotEmpty
            ? profileData['requestedRole'] as String
            : 'Patient',
        effectiveRoles: List<String>.from(profileData['effectiveRoles'] ?? []),
        isApproved: _parseApproved(profileData),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_phone', phone!);
      await prefs.setString('saved_user_id', profile!.userId);
      await prefs.setString('saved_language', selectedLanguage);
      await prefs.remove('pending_phone');

      isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      final msg = _cleanBackendError(e);
      debugPrint('VERIFY FAILED - REAL BACKEND ERROR: [$msg] - RAW: [$e]');
      error = msg;
      isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // ✅ FIX - requestRole return true on success - isApproved kadhu
  Future<bool> requestRole(String role) async {
    if (profile == null) return false;
    if (isLoading) return false;

    isLoading = true;
    error = null;
    notifyListeners();

    try {
      final userId = profile!.userId;
      final oldPhone = profile!.phone;

      await _service.updatePreferences(
        userId: userId,
        locale: selectedLanguage,
        requestedRole: role,
      );

      final fresh = await _service.getMe();
      final backendPhone = (fresh['phone'] as String? ?? '').trim();
      final finalPhone = backendPhone.isNotEmpty ? backendPhone : oldPhone;

      profile = ProfileModel(
        userId: fresh['userId'] as String,
        phone: finalPhone,
        locale: fresh['locale'] as String? ?? profile!.locale,
        requestedRole: (fresh['requestedRole'] as String? ?? '').isNotEmpty
            ? fresh['requestedRole'] as String
            : role,
        effectiveRoles: List<String>.from(fresh['effectiveRoles'] ?? profile!.effectiveRoles),
        isApproved: _parseApproved(fresh),
      );
      phone = profile!.phone;
      error = null;
      notifyListeners();
      // ✅ FIX - Role save ayithe Success - Pending ayina sare Home ki vellali
      // Home lo Pending banner chupistham - isApproved tho aapakudadhu
      return true;
    } catch (e) {
      debugPrint('requestRole failed: $e');
      error = _cleanBackendError(e);
      notifyListeners();
      return false;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> saveLocale() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_language', selectedLanguage);
    if (profile != null) {
      try {
        await _service.updatePreferences(userId: profile!.userId, locale: selectedLanguage);
      } catch (e) {
        debugPrint('Save locale failed: $e');
      }
    }
  }

  Future<bool> signOut() async {
    final ok = await _service.signOut(profile?.userId);
    if (!ok) {
      error = t('service_unavailable');
      notifyListeners();
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final lang = prefs.getString('saved_language') ?? selectedLanguage;
    await prefs.remove('saved_phone');
    await prefs.remove('saved_user_id');
    await prefs.remove('pending_phone');
    await prefs.remove('saved_role');
    await prefs.remove('auth_token');
    await prefs.setString('saved_language', lang);
    profile = null;
    phone = null;
    error = null;
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}