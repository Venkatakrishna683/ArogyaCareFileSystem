import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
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

  // CORRECTED - Real MSG91 SMS Sending Add Chesanu
  Future<String?> requestOtp(String rawPhone) async {
    final phone = normalizePhone(rawPhone);
    if (!isValidIndianPhone(phone)) return 'Invalid number - 10-digit, 6-9 tho start avvali';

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
      if (diff < 30) return 'Please wait ${30 - diff} seconds before resending';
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

    // FIXED - TODO Teesesi, Real MSG91 Call Pettanu
    // Mundhu: debugPrint matrame undedhi - Phone ki SMS velledu
    // Ippudu: MSG91 API ki POST chestham - Phone ki Real SMS vasthadhi
    try {
      final authKey = dotenv.env['MSG91_AUTH_KEY'] ?? '';
      final templateId = dotenv.env['MSG91_TEMPLATE_ID'] ?? '';

      if (authKey.isEmpty || templateId.isEmpty) {
        debugPrint('⚠️ .env lo MSG91_AUTH_KEY / TEMPLATE_ID ledu - Demo mode');
        debugPrint('🔐 OTP for $phone is: $otp');
        return null;
      }

      // MSG91 ki 91 lekunda number pampali - +919876543210 -> 9876543210
      final mobile = phone.replaceFirst('+91', '');

      final res = await http.post(
        Uri.parse('https://api.msg91.com/api/v5/otp'),
        headers: {'Content-Type': 'application/json', 'authkey': authKey},
        body: jsonEncode({
          'template_id': templateId,
          'mobile': mobile,
          'otp': otp,
          // MSG91 template lo OTP variable undali - ##OTP##
        }),
      );

      debugPrint('MSG91 Response: ${res.statusCode} - ${res.body}');
      if (res.statusCode != 200) {
        // SMS fail ayina kuda OTP ni DB lo uncham - Demo lo table lo chusi test cheyyochu
        debugPrint('⚠️ SMS fail ayyindhi, kani OTP DB lo undhi: $otp');
      }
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

    if (row == null) throw Exception('Incorrect code - Please check OTP');
    final expires = DateTime.parse(row['expires_at'] as String);
    if (DateTime.now().isAfter(expires)) throw Exception('Code expired - Please resend OTP');

    await _db.from('otp_attempts').update({'is_used': true}).eq('id', row['id']);

    final existing = await _db.from('profiles').select().eq('phone', phone).maybeSingle();
    if (existing != null) {
      return ProfileModel.fromJson(existing);
    }
    final inserted = await _db.from('profiles').insert({
      'phone': phone,
      'locale': 'en',
      'requested_role': 'patient',
      'effective_roles': ['patient'],
      'is_approved': true,
    }).select().single();
    return ProfileModel.fromJson(inserted);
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