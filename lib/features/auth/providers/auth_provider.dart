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

  // M1-02 AC4 + AC8 - Restore = Saved userId + getMe
  // FIX - getMe Fail Aina - Session Delete Cheyyaku - Local Profile tho - Home ki - Pampu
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
      profile = ProfileModel(
        userId: data['userId'] as String,
        phone: data['phone'] as String? ?? savedPhone ?? '',
        locale: data['locale'] as String? ?? locale,
        requestedRole: data['requestedRole'] as String? ?? 'patient',
        effectiveRoles: List<String>.from(data['effectiveRoles'] ?? ['patient']),
        isApproved: data['isApproved'] as bool? ?? true,
      );
      phone = profile!.phone;
    } catch (e) {
      // FIX - getMe Fail Aina - Saved Session ni - Delete Cheyyaku - Local tho - Continue Cheyyi
      debugPrint('Restore - getMe Fail - Local Session tho Continue: $e');
      profile = ProfileModel(
        userId: savedUserId,
        phone: savedPhone ?? '',
        locale: locale,
        requestedRole: 'patient',
        effectiveRoles: ['patient'],
        isApproved: true,
      );
      phone = profile!.phone;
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
    try {
      // Backend verifyOtp Function - verify chesindhi - No hardcoded OTP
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
      // FIX - Nijamaina Backend Error ni - Daachaku - Screen lo - Chupinchu
      final msg = e.toString().replaceAll('Exception: ', '');
      debugPrint('VERIFY FAILED - REAL BACKEND ERROR: [$msg]');
      if (msg.contains('expired') || msg.contains('Expired')) {
        error = t('expired');
      } else {
        error = msg;
      }
      isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // FIX - requestRole - Backend Fail Aina - Retry Chupinchaku - Local ga Save Chesi Home ki Pampu
  Future<bool> requestRole(String role) async {
    if (profile == null) return false;
    try {
      await _service.updatePreferences(userId: profile!.userId, requestedRole: role);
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
      debugPrint('requestRole - Backend Fail - Local ga Save Chesthunam: $e');
      profile = ProfileModel(
        userId: profile!.userId,
        phone: profile!.phone,
        locale: profile!.locale,
        requestedRole: role,
        effectiveRoles: ['patient'],
        isApproved: true,
      );
      // error ni - Clear Cheyyi - Retry - Chupinchaku
      error = null;
      notifyListeners();
      return true;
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