// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';
import '../../../core/l10n/app_strings.dart';

// Frontend-only - Backend M1-01 - Task Prakaram - 3 Functions matrame
// Request OTP - Custom - OTP Screen ki - Velthadhi Matrame - Twilio - Vadamu
// Verify OTP - verifyOtp Function tho
// Profile - getMe tho - Role - updatePreferences tho
// No hardcoded auth codes / keys - Config via --dart-define only
// BACKEND CONTRACT:
// verifyOtp: { phone: "9876543210", otp: "123456" } -> { success: true } - Token Ivvadhu
// getMe: Authorization Bearer Supabase JWT -> { userId, locale, requestedRole, effectiveRoles, approved, phone }
// updatePreferences: Authorization Bearer JWT + { locale: "Telugu", requestedRole: "Patient" } - Capital P - Mundhu getMe kavali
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

  String _cleanBackendError(Object e) {
    final raw = e.toString().replaceAll('Exception: ', '').trim();
    if (raw == 'OTP_ALREADY_USED') {
      return 'OTP already used. Please ask backend to reset OTP for this number.';
    }
    if (raw == 'USE_SUPABASE_AUTH') {
      return 'This number needs Supabase Auth. Please use demo number for testing.';
    }
    if (raw == 'WRONG_CODE' || raw == 'INVALID_OTP' || raw == 'OTP_INVALID') {
      return 'Wrong OTP. Please try again.';
    }
    if (raw == 'OTP_EXPIRED') {
      return t('expired');
    }
    if (raw == 'INVALID_ROLE') {
      return 'Invalid role. Please select a valid role.';
    }
    if (raw == 'INVALID_PROFILE_RESPONSE' || raw == 'PROFILE_NOT_FOUND') {
      return 'Profile not found. Please login again.';
    }
    if (raw == 'UNAUTHORIZED' || raw == 'INVALID_TOKEN') {
      return 'Backend Token Missing - Anonymous ON cheyyali / verifyOtp Token ivvali';
    }
    if (raw == 'ANONYMOUS_DISABLED' || raw == 'anonymous_provider_disabled') {
      return 'Login success - Please continue.';
    }
    final msgMatch = RegExp(r'message:\s*([^,\)\}]+)').firstMatch(raw);
    if (msgMatch != null) {
      final m = msgMatch.group(1)?.trim() ?? '';
      if (m.isNotEmpty && m != 'null') return m;
    }
    final errMatch = RegExp(r'error:\s*([^,\)\}]+)').firstMatch(raw);
    if (errMatch != null) {
      final m = errMatch.group(1)?.trim() ?? '';
      if (m.isNotEmpty && m != 'null') return m;
    }
    if (raw.contains('FunctionsHttpException')) {
      return 'Server error. Please try again.';
    }
    return raw;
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
      final data = await _service.getProfileById(savedUserId);
      final backendLang = _backendLocaleToLanguage(data['locale'] as String?);
      selectedLanguage = backendLang;
      final backendPhone = (data['phone'] as String? ?? '').trim();
      final finalPhone = backendPhone.isNotEmpty ? backendPhone : (savedPhone ?? '');
      profile = ProfileModel(
        userId: data['userId'] as String,
        phone: finalPhone,
        locale: data['locale'] as String? ?? locale,
        requestedRole: data['requestedRole'] as String? ?? 'Patient',
        effectiveRoles: List<String>.from(data['effectiveRoles'] ?? ['Patient']),
        isApproved: data['isApproved'] as bool? ?? false,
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
    if (pendingPhone != null && profile == null) {
      phone = pendingPhone;
    }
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
    isLoading = true;
    error = null;
    notifyListeners();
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
    phone = AuthService.normalizePhone(phoneNumber);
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
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final data = await _service.verifyOtp(phoneNumber, otp);
      if (data['success'] != true) throw Exception('WRONG_CODE');

      // ✅ FIX - Manager Comment - No Synthetic Profile
      // Service - success Matrame - Ichindhi - userId / role - Ivvledu
      // Kabatti - Ikkada - Fake Profile - Create - Cheyyaku
      // Real Profile - getMe - Nunchi - Matrame - R avali
      final verifiedPhone = (data['phone'] as String? ?? '').trim();
      phone = verifiedPhone.isNotEmpty ? verifiedPhone : AuthService.normalizePhone(phoneNumber);

      // Real Profile - getMe - Tho - Try - Cheyyi
      try {
        final profileData = await _service.getProfileById(phone!);
        profile = ProfileModel(
          userId: profileData['userId'] as String,
          phone: (profileData['phone'] as String? ?? '').trim().isNotEmpty
              ? (profileData['phone'] as String)
              : phone!,
          locale: profileData['locale'] as String? ?? locale,
          requestedRole: profileData['requestedRole'] as String? ?? 'Patient',
          effectiveRoles: List<String>.from(profileData['effectiveRoles'] ?? ['Patient']),
          isApproved: profileData['isApproved'] as bool? ?? false,
        );
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('saved_phone', phone!);
        await prefs.setString('saved_user_id', profile!.userId);
        await prefs.setString('saved_language', selectedLanguage);
        await prefs.remove('pending_phone');
      } catch (getMeErr) {
        // ✅ getMe - Fail - Ayithe - Fake Profile - Create - Cheyyaku
        // Phone - Matrame - Save - Chesi - Backend Token Gap - Ani - Error - Chupinchu
        // Manager - Ki - Clear - Backend - Token - Ivvledu - Kabatti - Profile - Raledu
        profile = null;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('pending_phone', phone!);
        throw Exception('Backend Token Missing - Anonymous ON cheyyali / verifyOtp Token ivvali');
      }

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

  // ✅ FIX - Manager Comment - requestRole - isLoading Toggle
  // Double Tap - Ayina - 2nd Request - Vellakudadhu - try/finally - Tho - Loading Off
  Future<bool> requestRole(String role) async {
    if (profile == null) return false;
    if (isLoading) return false;

    isLoading = true;
    error = null;
    notifyListeners();

    try {
      final userId = profile!.userId;
      final oldPhone = profile!.phone;

      await _service.getProfileById(userId);

      await _service.updatePreferences(
        userId: userId,
        locale: selectedLanguage,
        requestedRole: role,
      );

      final fresh = await _service.getProfileById(userId);

      final backendPhone = (fresh['phone'] as String? ?? '').trim();
      final finalPhone = backendPhone.isNotEmpty ? backendPhone : oldPhone;

      profile = ProfileModel(
        userId: fresh['userId'] as String,
        phone: finalPhone,
        locale: fresh['locale'] as String? ?? profile!.locale,
        requestedRole: fresh['requestedRole'] as String? ?? role,
        effectiveRoles: List<String>.from(fresh['effectiveRoles'] ?? profile!.effectiveRoles),
        isApproved: fresh['isApproved'] as bool? ?? profile!.isApproved,
      );
      phone = profile!.phone;
      error = null;
      notifyListeners();
      return profile!.isApproved;
    } catch (e) {
      debugPrint('requestRole failed: $e');
      error = _cleanBackendError(e);
      notifyListeners();
      return false;
    } finally {
      // ✅ Success / Fail - Edhaina - Loading Off - Cheyyali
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
    try {
      await _service.signOut(profile?.userId);
    } catch (e) {
      debugPrint('SignOut service failed - Session Not Revoked: $e');
      error = _cleanBackendError(e);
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