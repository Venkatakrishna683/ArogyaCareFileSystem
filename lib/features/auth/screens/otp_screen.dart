import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class OtpScreen extends StatefulWidget {
  final String phone;
  const OtpScreen({super.key, required this.phone});

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final _otpCtrl = TextEditingController();
  String? _localError;

  @override
  void dispose() {
    _otpCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();
    final displayPhone = widget.phone.isNotEmpty ? widget.phone : (p.phone ?? '');
    final isOffline = (p.error ?? '').toLowerCase().contains('internet') ||
        (p.error ?? '').toLowerCase().contains('offline') ||
        (p.error ?? '').contains('No internet');

    return Scaffold(
      backgroundColor: const Color(0xFFF6F9F9),
      appBar: AppBar(
        title: Text(p.t('enter_otp')),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F2A44),
        elevation: 0,
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              p.t('enter_otp'),
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF0F2A44)),
            ),
            const SizedBox(height: 6),
            Text(
              '${p.t('otp_sent')} - $displayPhone',
              style: const TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 4),
            Text(
              p.t('number_saved'),
              style: const TextStyle(fontSize: 13, color: Color(0xFF0E9A8B), fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _otpCtrl,
              keyboardType: TextInputType.number,
              maxLength: 6,
              decoration: InputDecoration(
                hintText: '• • • • • •',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onChanged: (_) {
                if (_localError != null) setState(() => _localError = null);
              },
            ),
            if (_localError != null || p.error != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isOffline ? Colors.amber.shade100 : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: isOffline ? Colors.amber.shade300 : Colors.red.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _localError ?? p.error!,
                      style: TextStyle(
                        color: isOffline ? Colors.black87 : Colors.red,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            // ✅ FIX - Hardcode 'Number:' vaddu - Localized key vadali
                            '${p.t('number_label')}: $displayPhone',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: p.isLoading
                              ? null
                              : () async {
                                  if (isOffline) {
                                    final otp = _otpCtrl.text.trim();
                                    if (otp.length == 6) {
                                      final ok = await p.verifyOtp(displayPhone, otp);
                                      if (ok && context.mounted) context.go('/role');
                                    }
                                  } else {
                                    await p.resendOtp();
                                  }
                                },
                          child: Text(p.t('retry')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: p.isLoading
                    ? null
                    : () async {
                        final otp = _otpCtrl.text.trim();
                        if (otp.length != 6) {
                          // ✅ FIX - Hardcode English vaddu - Localized key vadali
                          setState(() => _localError = p.t('enter_6_digit'));
                          return;
                        }
                        final ok = await p.verifyOtp(displayPhone, otp);
                        if (!context.mounted) return;
                        if (ok) {
                          context.go('/role');
                        } else {
                          setState(() {});
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0E9A8B),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: p.isLoading
                    ? const CircularProgressIndicator(color: Colors.white)
                    : Text(p.t('verify'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: p.resendCooldown > 0
                      ? null
                      : () async {
                          final ok = await p.resendOtp();
                          if (ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(p.t('otp_sent'))),
                            );
                          }
                        },
                  child: Text(
                    p.resendCooldown > 0
                        ? '${p.t('wait')} ${p.resendCooldown}s'
                        : p.t('resend'),
                  ),
                ),
                TextButton(
                  onPressed: () => context.go('/login'),
                  child: Text(p.t('edit_number')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}