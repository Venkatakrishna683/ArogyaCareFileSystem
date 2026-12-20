// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';
import '../../../core/l10n/app_strings.dart';

// Frontend-only - Backend M1-01 - 3 Functions matrame
// No hardcoded auth codes / keys - Config via --dart-define only
// BACKEND CONTRACT - M1-01 AC4 Demo OTP Matrame:
// verifyOtp: { phone: "<10-digit-phone>", otp: "<6-digit-otp>" } -> { success: true } - Token Ivvadhu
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
  bool get isOtpVerified => phone != null && phone!.isNotEmpty;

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

  // ✅ FIX - Profile null ayina crash avvakunda safe ga build cheyyi
  ProfileModel? _buildProfile(Map data, String fallbackPhone) {
    final userId = (data['userId'] ?? '').toString().trim();
    if (userId.isEmpty) return null; // ❌ userId lekapothe fake profile create cheyyaku - AC7
    final backendPhone = (data['phone'] as String? ?? '').trim();
    return ProfileModel(
      userId: userId,
      phone: backendPhone.isNotEmpty ? backendPhone : fallbackPhone,
      locale: data['locale'] as String? ?? locale,
      requestedRole: (data['requestedRole'] as String? ?? '').isNotEmpty
          ? data['requestedRole'] as String
          : 'Patient',
      effectiveRoles: List<String>.from(data['effectiveRoles'] ?? []),
      isApproved: _parseApproved(data),
    );
  }

  bool _isNetworkError(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('socketexception') ||
        message.contains('clientexception') ||
        message.contains('failed host lookup') ||
        message.contains('network is unreachable') ||
        message.contains('networkerror') ||
        message.contains('failed to fetch') ||
        message.contains('xmlhttprequest error') ||
        message.contains('connection failed') ||
        message.contains('connection refused');
  }

  String _cleanBackendError(Object e) {
    if (_isNetworkError(e)) {
      return t('offline');
    }
    final raw = e.toString().replaceAll('Exception: ', '').trim();
    // ✅ FIX - AC6 - FunctionsHttpException lopala OTP_ALREADY_USED untundhi
    if (raw.contains('OTP_ALREADY_USED') || raw.contains('already used')) return t('otp_already_used');
    if (raw.contains('USE_SUPABASE_AUTH')) return t('token_missing');
    if (raw.contains('WRONG_CODE') || raw.contains('INVALID_OTP') || raw.contains('OTP_INVALID')) return t('wrong_code');
    if (raw.contains('OTP_EXPIRED') || raw.contains('EXPIRED')) return t('expired');
    if (raw.contains('INVALID_ROLE')) return t('invalid_role');
    if (raw.contains('INVALID_PROFILE_RESPONSE') || raw.contains('PROFILE_NOT_FOUND')) return t('profile_not_found');
    if (raw.contains('UNAUTHORIZED') || raw.contains('INVALID_TOKEN')) return t('token_missing');
    if (raw.contains('ANONYMOUS_DISABLED') || raw.contains('anonymous_provider_disabled')) return t('token_missing');
    if (raw.contains('LIMIT_REACHED')) return t('limit');
    if (raw.contains('SERVICE_UNAVAILABLE')) return t('service_unavailable');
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
      // ✅ FIX - saved_user_id lekapoina saved_phone unte phone unchu - OTP verified flow break avvakunda
      // Profile ledu kabatti Role Screen ki vellali - Phone ni null cheyyaku
      phone = savedPhone ?? prefs.getString('pending_phone');
      profile = null;
      notifyListeners();
      return;
    }

    // ✅ FIX - BIGGEST FIX - Token lekapothe getMe() call cheyyaku
    // getMe() lopala ensureToken() kottha Anonymous create chesthundhi
    // Kottha Id != saved_user_id -> patientId mismatch -> Please sign in again
    await AuthService.loadToken();
    if (AuthService.authToken == null || AuthService.authToken!.isEmpty) {
      // Token ledu - Kottha Anonymous create cheyyakudadhu - Login ki pampinchali
      phone = savedPhone;
      profile = null;
      notifyListeners();
      return;
    }

    try {
      final data = await _service.getMe();
      selectedLanguage = _backendLocaleToLanguage(data['locale'] as String?);
      final backendPhone = (data['phone'] as String? ?? '').trim();
      final finalPhone = backendPhone.isNotEmpty ? backendPhone : (savedPhone ?? '');
      final built = _buildProfile(data, finalPhone);
      // ✅ FIX - getMe nunchi vachina Id != saved_user_id ayithe - Kottha Anonymous Id - Adhi vadakudadhu
      if (built == null || built.userId != savedUserId) {
        throw Exception('INVALID_PROFILE_RESPONSE');
      }
      profile = built;
      // ✅ AC5 - getMe lo profile lekapothe stale session - Revoke cheyyi
      if (profile == null) throw Exception('INVALID_PROFILE_RESPONSE');
      phone = profile!.phone;
    } catch (e) {
      if (_isNetworkError(e)) {
        debugPrint('Restore offline - keeping cached session');
        phone = savedPhone;
        notifyListeners();
        return;
      }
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
    // ✅ FIX - Backend lo requestOtp ledu - OTP pampaledhu - Fake cooldown vaddu
    resendCooldown = 0;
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
        // ✅ FIX - Review Comment 3 - Malli getMe() call cheyyaku - Service already try chesindhi
        debugPrint('verifyOtp - profile null, skipping second getMe');
        profileData = null;
      }

      if (profileData != null) {
        // ✅ FIX - userId lekapothe _buildProfile null isthundhi - Crash avvadhu - AC7
        profile = _buildProfile(profileData, phone!);
        if (profile != null) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('saved_phone', phone!);
          await prefs.setString('saved_user_id', profile!.userId);
          await prefs.setString('saved_language', selectedLanguage);
          await prefs.remove('pending_phone');
        } else {
          profile = null;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('saved_phone', phone!);
          await prefs.setString('pending_phone', phone!);
          // ✅ FIX - profile null ayithe saved_user_id delete cheyyaku - Patha session pothundhi
          // OTP pass ayindhi kabatti phone matrame save cheyyi
        }
      } else {
        profile = null;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('saved_phone', phone!);
        await prefs.setString('pending_phone', phone!);
        // ✅ FIX - Ikkada kuda saved_user_id delete cheyyaku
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

  // ✅ FIX - BIGGEST FIX - profile null ayina Role save avvali
  Future<bool> requestRole(String role) async {
    if (isLoading) return false;

    isLoading = true;
    error = null;
    notifyListeners();

    try {
      // ✅ FIX - verifyOtp tarvatha profile null untundhi - Mundu getMe tho profile techuko
      // Lekapothe RoleScreen lo Patient click chesina emi avvadhu - Stuck avthundhi
      if (profile == null) {
        try {
          final freshProfile = await _service.getMe();
          profile = _buildProfile(freshProfile, phone ?? '');
          if (profile != null) {
            phone = profile!.phone;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('saved_phone', phone!);
            await prefs.setString('saved_user_id', profile!.userId);
          }
        } catch (e) {
          // ✅ getMe fail ayithe Role save cheyyalem - Backend session ledu
          error = _cleanBackendError(e);
          notifyListeners();
          return false;
        }
        if (profile == null) {
          error = t('profile_not_found');
          notifyListeners();
          return false;
        }
      }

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

      final updated = _buildProfile(fresh, finalPhone);
      if (updated == null) throw Exception('INVALID_PROFILE_RESPONSE');
      profile = updated;
      phone = profile!.phone;
      error = null;
      notifyListeners();
      // ✅ FIX - Role save ayithe Success - Pending ayina sare RoleScreen navigation decide chesthundhi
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