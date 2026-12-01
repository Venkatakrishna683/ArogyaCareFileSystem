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
    // FIXED - p ni ikkada define chesam - Build lo define cheyyali
    final p = context.watch<AuthProvider>();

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
              'OTP sent to ${widget.phone}',
              style: const TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 20),

            // OTP Input - 6 digits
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

            // Error - Thappu OTP / Expired
            if (_localError != null || p.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _localError ?? p.error!,
                  style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600),
                ),
              ),

            const SizedBox(height: 20),

            // FIXED - Verify Button - Bracket correct chesam
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: p.isLoading
                    ? null
                    : () async {
                        final otp = _otpCtrl.text.trim();
                        if (otp.length != 6) {
                          setState(() => _localError = 'Please enter 6-digit OTP');
                          return;
                        }
                        final ok = await p.verifyOtp(widget.phone, otp);
                        if (!context.mounted) return;
                        if (ok) {
                          // FIXED - Verify ayithe /role ki vellali, /home ki kadhu
                          context.go('/role');
                        } else {
                          // Error ni AuthProvider lo ne chupistham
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

            // Resend + Cooldown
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
                              const SnackBar(content: Text('OTP resent')),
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