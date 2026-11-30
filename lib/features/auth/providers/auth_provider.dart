import 'package:flutter/material.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';

class AuthProvider extends ChangeNotifier {
  final _service = AuthService();

  bool isLoading = false;
  String selectedLanguage = 'Telugu';
  String? phone;
  String? error;

  // M1-01: Profile + Permissions - Ivi lekunda AC3, AC5 check cheyyalem
  ProfileModel? profile;
  int resendCooldown = 0;

  bool get isLoggedIn => profile != null;
  bool get isStaffApproved => profile?.isApproved ?? false;

  // Locale mapping - F01 Language Screen kosam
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

  void setLanguage(String lang) {
    selectedLanguage = lang;
    notifyListeners();
  }

  // AC1 + AC2: OTP Request - Throttle + Validation
  Future<bool> sendOtp(String phoneNumber) async {
    isLoading = true;
    error = null;
    notifyListeners();

    final err = await _service.requestOtp(phoneNumber);
    isLoading = false;
    if (err != null) {
      error = err;
      notifyListeners();
      return false;
    }
    phone = AuthService.normalizePhone(phoneNumber);
    resendCooldown = 30;
    notifyListeners();
    return true;
  }

  // FIXED: Mundhu bool matrame vachedhi, ippudu profile kuda save avthadhi
  Future<bool> verifyOtp(String phoneNumber, String otp) async {
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      profile = await _service.verifyOtp(phoneNumber, otp);
      phone = phoneNumber;
      isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      error = e.toString().replaceAll('Exception: ', '');
      isLoading = false;
      notifyListeners();
      return false;
    }
  }

  // AC3: Role Request - effectiveRoles ni marcham, requested_role matrame
  Future<void> requestRole(String role) async {
    if (profile == null) return;
    await _service.updatePreferences(userId: profile!.userId, requestedRole: role);
    profile = ProfileModel(
      userId: profile!.userId,
      phone: profile!.phone,
      locale: profile!.locale,
      requestedRole: role,
      effectiveRoles: profile!.effectiveRoles, // Server approve chesaka matrame marthadhi
      isApproved: false,
    );
    notifyListeners();
  }

  // Locale save - PATCH /v1/me/preferences
  Future<void> saveLocale() async {
    if (profile == null) return;
    await _service.updatePreferences(userId: profile!.userId, locale: locale);
  }

  // AC5: Sign out - Session revoke
  Future<void> signOut() async {
    await _service.signOut(profile?.userId);
    profile = null;
    phone = null;
    error = null;
    notifyListeners();
  }
}