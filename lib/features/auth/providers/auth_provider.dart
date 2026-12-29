// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/profile_model.dart';
import '../services/auth_service.dart';
import '../services/profile_cache.dart';
import '../../../core/l10n/app_strings.dart';

class AuthProvider extends ChangeNotifier {
  final AuthService _service;
  final ProfileCache _profileCache;

  AuthProvider({AuthService? service, ProfileCache? profileCache})
      : _service = service ?? AuthService(),
        _profileCache = profileCache ?? SecureProfileCache();

  bool isLoading = false;
  String selectedLanguage = 'English';
  String? phone;
  String? error;
  ProfileModel? profile;
  int resendCooldown = 0;
  Timer? _timer;
  Future<void> Function()? onClearPrescriptionState;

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

  ProfileModel? _buildProfile(Map data, String fallbackPhone) {
    final userId = (data['userId'] ?? '').toString().trim();
    if (userId.isEmpty) return null;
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
    if (raw.contains('OTP_ALREADY_USED') || raw.contains('already used')) {
      return t('otp_already_used');
    }
    if (raw.contains('USE_SUPABASE_AUTH')) return t('token_missing');
    if (raw.contains('WRONG_CODE') ||
        raw.contains('INVALID_OTP') ||
        raw.contains('OTP_INVALID')) {
      return t('wrong_code');
    }
    if (raw.contains('OTP_EXPIRED') || raw.contains('EXPIRED')) {
      return t('expired');
    }
    if (raw.contains('INVALID_ROLE')) return t('invalid_role');
    if (raw.contains('INVALID_PROFILE_RESPONSE') ||
        raw.contains('PROFILE_NOT_FOUND')) {
      return t('profile_not_found');
    }
    if (raw.contains('UNAUTHORIZED') || raw.contains('INVALID_TOKEN')) {
      return t('token_missing');
    }
    if (raw.contains('NOT_SIGNED_IN')) return t('token_missing');
    if (raw.contains('ANONYMOUS_DISABLED') ||
        raw.contains('anonymous_provider_disabled')) {
      return t('token_missing');
    }
    if (raw.contains('LIMIT_REACHED')) return t('limit');
    if (raw.contains('SERVICE_UNAVAILABLE')) {
      return t('service_unavailable');
    }
    if (raw.contains('FunctionsHttpException')) {
      return t('service_unavailable');
    }
    return t('service_unavailable');
  }

  Future<void> _clearPrescriptionState() async {
    final Future<void> Function()? clear = onClearPrescriptionState;
    if (clear == null) return;
    try {
      await clear();
    } catch (e) {
      debugPrint('Clear prescription state failed: $e');
    }
  }

  Future<void> restoreSession() async {
    final prefs = await SharedPreferences.getInstance();
    // Remove the legacy plaintext copy; Supabase Auth owns session persistence.
    await prefs.remove('auth_token');
    final savedLang = prefs.getString('saved_language');
    if (savedLang != null) selectedLanguage = savedLang;
    final savedUserId = prefs.getString('saved_user_id');
    final savedPhone = prefs.getString('saved_phone');
    profile = null;
    if (savedUserId == null || savedUserId.isEmpty) {
      await _profileCache.clear();
      phone = savedPhone ?? prefs.getString('pending_phone');
      notifyListeners();
      return;
    }
    try {
      // getMe obtains its bearer from the current Supabase session and
      // refreshes an expired session. A cached access token is not proof that
      // the session is still valid, and an absent token must not block an
      // offline restore from the encrypted profile cache.
      final data = await _service.getMe();
      selectedLanguage = _backendLocaleToLanguage(data['locale'] as String?);
      final backendPhone = (data['phone'] as String? ?? '').trim();
      final finalPhone =
          backendPhone.isNotEmpty ? backendPhone : (savedPhone ?? '');
      final built = _buildProfile(data, finalPhone);
      if (built == null || built.userId != savedUserId) {
        throw Exception('INVALID_PROFILE_RESPONSE');
      }
      profile = built;
      phone = profile!.phone;
    } catch (e) {
      if (_isNetworkError(e)) {
        debugPrint('Restore offline - keeping cached session');
        final cachedProfile = await _profileCache.read();
        if (cachedProfile?.userId == savedUserId) {
          profile = cachedProfile;
          phone = cachedProfile!.phone;
        } else {
          if (cachedProfile != null) await _profileCache.clear();
          phone = savedPhone;
        }
        notifyListeners();
        return;
      }
      debugPrint('Restore failed, revoking stale session: $e');
      try {
        await _service.signOut(savedUserId);
      } catch (_) {}
      await _clearPrescriptionState();
      await _profileCache.clear();
      await prefs.remove('saved_phone');
      await prefs.remove('saved_user_id');
      await prefs.remove('pending_phone');
      await prefs.remove('saved_role');
      profile = null;
      phone = null;
    }
    if (profile != null) await _profileCache.write(profile!);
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
      final String? previousUserId = profile?.userId;
      final data = await _service.verifyOtp(phoneNumber, otp);
      if (data['success'] != true) throw Exception('WRONG_CODE');
      final verifiedPhone = (data['phone'] as String? ?? '').trim();
      phone = verifiedPhone.isNotEmpty
          ? verifiedPhone
          : AuthService.normalizePhone(phoneNumber);
      Map<String, dynamic>? profileData;
      if (data['profile'] is Map) {
        profileData = Map<String, dynamic>.from(data['profile'] as Map);
      } else {
        profileData = null;
      }
      if (profileData != null) {
        profile = _buildProfile(profileData, phone!);
        if (profile != null) {
          final prefs = await SharedPreferences.getInstance();
          final String? savedUserId = prefs.getString('saved_user_id');
          final String? priorAccountId = previousUserId ?? savedUserId;
          if (priorAccountId != null &&
              priorAccountId.isNotEmpty &&
              priorAccountId != profile!.userId) {
            await _clearPrescriptionState();
            await _profileCache.clear();
          }
          await _profileCache.write(profile!);
          await prefs.setString('saved_phone', phone!);
          await prefs.setString('saved_user_id', profile!.userId);
          await prefs.setString('saved_language', selectedLanguage);
          await prefs.remove('pending_phone');
        } else {
          profile = null;
          final prefs = await SharedPreferences.getInstance();
          await _profileCache.clear();
          // Keep saved_user_id until requestRole resolves the newly verified
          // account, so it can detect and clear a previous account's cache.
          await prefs.setString('saved_phone', phone!);
          await prefs.setString('pending_phone', phone!);
        }
      } else {
        profile = null;
        final prefs = await SharedPreferences.getInstance();
        await _profileCache.clear();
        // Keep saved_user_id until requestRole resolves the newly verified
        // account, so it can detect and clear a previous account's cache.
        await prefs.setString('saved_phone', phone!);
        await prefs.setString('pending_phone', phone!);
      }
      isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      final msg = _cleanBackendError(e);
      debugPrint('VERIFY FAILED: [$msg]');
      error = msg;
      isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> requestRole(String role) async {
    if (isLoading) return false;
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      if (profile == null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final previousUserId = prefs.getString('saved_user_id');
          final freshProfile = await _service.getMe();
          profile = _buildProfile(freshProfile, phone ?? '');
          if (profile != null) {
            phone = profile!.phone;
            if (previousUserId != null && previousUserId != profile!.userId) {
              await _clearPrescriptionState();
              await _profileCache.clear();
            }
            await _profileCache.write(profile!);
            await prefs.setString('saved_phone', phone!);
            await prefs.setString('saved_user_id', profile!.userId);
          }
        } catch (e) {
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
      await _profileCache.write(profile!);
      error = null;
      notifyListeners();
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
        await _service.updatePreferences(
          userId: profile!.userId,
          locale: selectedLanguage,
        );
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
    await _clearPrescriptionState();
    final prefs = await SharedPreferences.getInstance();
    final lang = prefs.getString('saved_language') ?? selectedLanguage;
    await prefs.remove('saved_phone');
    await prefs.remove('saved_user_id');
    await prefs.remove('pending_phone');
    await prefs.remove('saved_role');
    await _profileCache.clear();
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
