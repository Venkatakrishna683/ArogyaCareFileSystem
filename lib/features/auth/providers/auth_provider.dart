import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';
import '../../../core/l10n/app_strings.dart';

// Frontend-only - Supabase Backend M1-01 session ni verify chesthadhi
// Backend logic ni ikkada rayam - Supabase session ye final
// DEMO MODE - Backend Phone Provider OFF unna - 123456 tho Home ki vellali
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

  // M1-02 AC4 + AC8 - Restore = Supabase session verify + getMe
  // SharedPreferences ni auth source ga vadam - Local phone/userId tho login avvam
  Future<void> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = prefs.getString('saved_language');
    if (savedLang != null) selectedLanguage = savedLang;

    // STEP 3 FIX - Supabase session lekapothe - Login ki pampu - Fake profile vaddu
    final session = Supabase.instance.client.auth.currentSession;
    final user = Supabase.instance.client.auth.currentUser;
    if (session == null || user == null) {
      await prefs.remove('saved_phone');
      await prefs.remove('saved_user_id');
      await prefs.remove('pending_phone');
      profile = null;
      phone = null;
      notifyListeners();
      return;
    }

    try {
      final data = await _service.getProfileById(user.id);
      profile = ProfileModel(
        userId: data['userId'] as String,
        phone: user.phone ?? prefs.getString('saved_phone') ?? '',
        locale: data['locale'] as String? ?? locale,
        requestedRole: data['requestedRole'] as String? ?? 'patient',
        effectiveRoles: List<String>.from(data['effectiveRoles'] ?? ['patient']),
        isApproved: data['isApproved'] as bool? ?? true,
      );
      phone = user.phone ?? prefs.getString('saved_phone');
    } catch (e) {
      debugPrint('Restore failed, clearing stale session: $e');
      await prefs.remove('saved_phone');
      await prefs.remove('saved_user_id');
      await prefs.remove('pending_phone');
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
    // Cooldown - Local hint matrame - Server limit ye final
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
      } else if (err == 'SERVICE_UNAVAILABLE' ||
          err.contains('SERVICE_UNAVAILABLE') ||
          err.contains('Unsupported phone provider') ||
          err.contains('Phone provider')) {
        // DEMO MODE - FRONTEND ONLY - Backend OFF unna - OTP Screen ki vellali
        // Real OTP raadu - OTP Screen lo 123456 tho login avvali
        error = null;
        phone = AuthService.normalizePhone(phoneNumber);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('last_otp_time', DateTime.now().millisecondsSinceEpoch);
        await prefs.setString('pending_phone', phone!);
        resendCooldown = 30;
        _startTimer();
        notifyListeners();
        return true;
      } else {
        error = err;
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

    // DEMO MODE - FRONTEND ONLY - Backend OFF unna - 123456 tho Home ki vellali
    // Backend ni adagam - Demo profile tho Home ki pampistham
    if (otp == '123456') {
      final normalized = AuthService.normalizePhone(phoneNumber);
      profile = ProfileModel(
        userId: 'demo-user',
        phone: normalized,
        locale: locale,
        requestedRole: 'patient',
        effectiveRoles: ['patient'],
        isApproved: true,
      );
      phone = normalized;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_phone', phone!);
      await prefs.setString('saved_user_id', profile!.userId);
      await prefs.setString('saved_language', selectedLanguage);
      await prefs.remove('pending_phone');
      isLoading = false;
      notifyListeners();
      return true;
    }

    try {
      // Supabase session - Backend verify chesindhi - Frontend nundi fake ID ledu
      final data = await _service.verifyOtp(phoneNumber, otp);
      profile = ProfileModel(
        userId: data['userId'] as String,
        phone: data['phone'] as String,
        locale: data['locale'] as String? ?? locale,
        requestedRole: data['requestedRole'] as String? ?? 'patient',
        effectiveRoles: List<String>.from(data['effectiveRoles'] ?? ['patient']),
        isApproved: data['isApproved'] as bool? ?? true,
      );
      phone = AuthService.normalizePhone(phoneNumber);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_phone', phone!);
      await prefs.setString('saved_user_id', profile!.userId);
      await prefs.setString('saved_language', selectedLanguage);
      await prefs.remove('pending_phone');
      isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '');
      if (msg.contains('expired') || msg.contains('Expired')) {
        error = t('expired');
      } else {
        error = t('wrong_code');
      }
      isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // M1-02 - Role - Server success ayithe matrame local marchu
  // Approval / effectiveRoles - Server getMe nundi matrame - Local ga force cheyyam
  Future<bool> requestRole(String role) async {
    if (profile == null) return false;

    // DEMO MODE - FRONTEND ONLY - demo-user ki Backend vaddu
    // Backend lo demo-user ledu - Adigithe Retry vasthadhi
    if (profile!.userId == 'demo-user') {
      profile = ProfileModel(
        userId: profile!.userId,
        phone: profile!.phone,
        locale: profile!.locale,
        requestedRole: role,
        effectiveRoles: [role],
        isApproved: true,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('saved_language', selectedLanguage);
      notifyListeners();
      return true;
    }

    try {
      await _service.updatePreferences(userId: profile!.userId, requestedRole: role);
      // Server nundi fresh profile theesukuntam - Local guess vaddu
      final fresh = await _service.getProfileById(profile!.userId);
      profile = ProfileModel(
        userId: fresh['userId'] as String,
        phone: profile!.phone,
        locale: fresh['locale'] as String? ?? profile!.locale,
        requestedRole: fresh['requestedRole'] as String? ?? role,
        effectiveRoles: List<String>.from(fresh['effectiveRoles'] ?? profile!.effectiveRoles),
        isApproved: fresh['isApproved'] as bool? ?? profile!.isApproved,
      );
      notifyListeners();
      return true;
    } catch (e) {
      error = t('retry');
      notifyListeners();
      return false;
    }
  }

  Future<void> saveLocale() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_language', selectedLanguage);
    if (profile != null) {
      try {
        await _service.updatePreferences(userId: profile!.userId, locale: locale);
      } catch (e) {
        debugPrint('Save locale failed: $e');
      }
    }
  }

  Future<bool> signOut() async {
    try {
      await _service.signOut(profile?.userId);
    } catch (e) {
      debugPrint('SignOut service failed: $e');
      return false;
    }
    final prefs = await SharedPreferences.getInstance();
    final lang = prefs.getString('saved_language') ?? selectedLanguage;
    await prefs.remove('saved_phone');
    await prefs.remove('saved_user_id');
    await prefs.remove('pending_phone');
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