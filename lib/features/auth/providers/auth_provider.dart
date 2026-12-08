import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';
import '../../../core/l10n/app_strings.dart';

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

  Future<void> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = prefs.getString('saved_language');
    if (savedLang != null) selectedLanguage = savedLang;
    final savedPhone = prefs.getString('saved_phone');
    final savedUserId = prefs.getString('saved_user_id');
    if (savedPhone != null && savedUserId != null) {
      try {
        // FIXED - Frontend - getProfileById ippudu Map isthadhi - ProfileModel kaadu
        final data = await _service.getProfileById(savedUserId);
        profile = ProfileModel(
          userId: data['userId'] as String,
          phone: savedPhone,
          locale: data['locale'] as String? ?? locale,
          requestedRole: data['requestedRole'] as String? ?? 'patient',
          effectiveRoles: List<String>.from(data['effectiveRoles'] ?? ['patient']),
          isApproved: data['isApproved'] as bool? ?? true,
        );
        phone = savedPhone;
      } catch (e) {
        debugPrint('Restore failed, using saved: $e');
        profile = ProfileModel(
          userId: savedUserId,
          phone: savedPhone,
          locale: locale,
          requestedRole: 'patient',
          effectiveRoles: ['patient'],
          isApproved: true,
        );
        phone = savedPhone;
      }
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
      } else if (err.startsWith('WAIT_')) {
        final secs = err.split('_')[1];
        error = '${t('wait')} ${secs}s';
      } else if (err == 'LIMIT_REACHED') {
        _timer?.cancel();      // ADD - Timer aapali
        resendCooldown = 0;    // ADD - Resend button ravali - Please wait povali
        error = t('limit');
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
      // FIXED - Frontend - verifyOtp ippudu Map isthadhi - Daanini ProfileModel ga marchali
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
      if (msg == 'WRONG_CODE') {
        error = t('wrong_code');
      } else if (msg == 'EXPIRED') {
        error = t('expired');
      } else {
        error = msg;
      }
      isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> requestRole(String role) async {
    if (profile == null) return;
    await _service.updatePreferences(userId: profile!.userId, requestedRole: role);
    profile = ProfileModel(
      userId: profile!.userId,
      phone: profile!.phone,
      locale: profile!.locale,
      requestedRole: role,
      effectiveRoles: profile!.effectiveRoles,
      isApproved: false,
    );
    notifyListeners();
  }

  Future<void> saveLocale() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('saved_language', selectedLanguage);
    if (profile != null) {
      await _service.updatePreferences(userId: profile!.userId, locale: locale);
    }
  }

  Future<void> signOut() async {
    await _service.signOut(profile?.userId);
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
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}