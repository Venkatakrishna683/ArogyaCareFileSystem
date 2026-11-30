import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/validators.dart';
import '../../../core/widgets/app_textfield.dart';
import '../../../core/widgets/primary_button.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phoneCtrl = TextEditingController();

  @override
  void dispose() {
    _phoneCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Login')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Enter your mobile number', style: AppTextStyles.heading),
            const SizedBox(height: 8),
            const Text('enter your otp', style: AppTextStyles.small),
            const SizedBox(height: 24),
            if (p.error != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning, color: Colors.orange),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.error ?? 'Something went wrong',
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                  ],
                ),
              ),
            if (p.error != null) const SizedBox(height: 12),
            AppTextField(
              hint: '10-digit Mobile Number',
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              maxLength: 10,
            ),
            const SizedBox(height: 24),
            PrimaryButton(
              text: 'Send OTP',
              isLoading: p.isLoading,
              onPressed: () async {
                final raw = _phoneCtrl.text.trim();
                if (!Validators.isValidPhone(raw)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Valid 10-digit number ivvandi - 6-9 tho start avvali')),
                  );
                  return;
                }
                final ok = await p.sendOtp(raw);
                if (ok && context.mounted) {
                  context.go('/otp', extra: raw);
                }
              },
            ),
            // const SizedBox(height: 16),
            // // FIXED - Ikkada string add chesanu
            // const Center(
            //   child: Text(
            //     textAlign: TextAlign.center,
            //     style: TextStyle(color: Colors.grey),
            //   ),
            // ),
            const SizedBox(height: 12),
            if (p.resendCooldown > 0)
              Center(
                child: Text(
                  'Resend available in ${p.resendCooldown} seconds',
                  style: const TextStyle(color: Colors.orange),
                ),
              ),
          ],
        ),
      ),
    );
  }
}