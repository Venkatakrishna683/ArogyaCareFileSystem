import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/config/msg91_config.dart';
import '../models/profile_model.dart';

class AuthService {
  final _db = Supabase.instance.client;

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

  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'INVALID_NUMBER';

    // FIXED - AC6 - Resend Limit - 1 Hour lo 5 sarlu matrame
    // Idi lekunda enni sarlu kottina OTP vasthundhi
    final oneHourAgo = DateTime.now().subtract(const Duration(hours: 1)).toIso8601String();
    final countRes = await _db
        .from('otp_attempts')
        .select('id')
        .eq('phone', phone)
        .gte('created_at', oneHourAgo);
    if ((countRes as List).length >= 2) {
      return 'LIMIT_REACHED';
    }

    final recent = await _db
        .from('otp_attempts')
        .select('created_at')
        .eq('phone', phone)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (recent != null) {
      final last = DateTime.parse(recent['created_at'] as String);
      final diff = DateTime.now().difference(last).inSeconds;
      if (diff < 30) return 'WAIT_${30 - diff}';
    }

    await _db.from('otp_attempts').update({'is_used': true}).eq('phone', phone).eq('is_used', false);

    final otp = (100000 + Random().nextInt(900000)).toString();
    final expiresAt = DateTime.now().add(const Duration(minutes: 5)).toIso8601String();

    await _db.from('otp_attempts').insert({
      'phone': phone,
      'otp_code': otp,
      'expires_at': expiresAt,
      'is_used': false,
      'attempt_count': 0,
    });

    try {
      final authKey = Msg91Config.authKey;
      final templateId = Msg91Config.templateId;

      if (authKey.isEmpty || authKey == 'PASTE_YOUR_AUTHKEY_HERE' || templateId.isEmpty) {
        debugPrint('⚠️ Msg91Config lo Key / Template ledu - Demo mode');
        debugPrint('🔐 OTP for $phone is: $otp');
        return null;
      }

      final mobile = phone.replaceFirst('+91', '');
      // FIXED - Timeout - MSG91 response rakapothe 10 sec lo aagipovali - Loading stuck avvadu
      final res = await http.post(
        Uri.parse('https://api.msg91.com/api/v5/otp'),
        headers: {'Content-Type': 'application/json', 'authkey': authKey},
        body: jsonEncode({'template_id': templateId, 'mobile': mobile, 'otp': otp}),
      ).timeout(const Duration(seconds: 10));
      debugPrint('MSG91 Response: ${res.statusCode} - ${res.body}');
    } catch (e) {
      debugPrint('MSG91 Error: $e - Demo OTP: $otp');
    }
    return null;
  }

  Future<ProfileModel> verifyOtp(String rawPhone, String code) async {
    final phone = normalizePhone(rawPhone);
    final row = await _db
        .from('otp_attempts')
        .select()
        .eq('phone', phone)
        .eq('otp_code', code)
        .eq('is_used', false)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (row == null) throw Exception('WRONG_CODE');
    final expires = DateTime.parse(row['expires_at'] as String);
    if (DateTime.now().isAfter(expires)) throw Exception('EXPIRED');
    await _db.from('otp_attempts').update({'is_used': true}).eq('id', row['id']);
    final existing = await _db.from('profiles').select().eq('phone', phone).maybeSingle();
    if (existing != null) return ProfileModel.fromJson(existing);
    final inserted = await _db.from('profiles').insert({
      'phone': phone,
      'locale': 'en',
      'requested_role': 'patient',
      'effective_roles': ['patient'],
      'is_approved': true,
    }).select().single();
    return ProfileModel.fromJson(inserted);
  }

  Future<ProfileModel> getProfileById(String id) async {
    final row = await _db.from('profiles').select().eq('id', id).single();
    return ProfileModel.fromJson(row);
  }

  Future<void> updatePreferences({required String userId, String? locale, String? requestedRole}) async {
    final data = <String, dynamic>{'updated_at': DateTime.now().toIso8601String()};
    if (locale != null) data['locale'] = locale;
    if (requestedRole != null) data['requested_role'] = requestedRole;
    await _db.from('profiles').update(data).eq('id', userId);
  }

  Future<void> signOut(String? userId) async {
    if (userId != null) {
      await _db.from('profiles').update({'session_revoked_at': DateTime.now().toIso8601String()}).eq('id', userId);
    }
  }
}