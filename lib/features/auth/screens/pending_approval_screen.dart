import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class PendingApprovalScreen extends StatelessWidget {
  const PendingApprovalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    // ✅ FIX - Role ni kuda localize cheyyi - Backend nunchi "Doctor" vasthe aa key tho translate
    final rawRole = (auth.profile?.requestedRole ?? 'Doctor').toLowerCase().trim();
    final roleLabel = auth.t(rawRole.isNotEmpty ? rawRole : 'doctor');

    return Scaffold(
      appBar: AppBar(
        // ✅ FIX - Hardcode 'Pending Approval' theesesam - Localized
        title: Text(auth.t('pending')),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F2A44),
        elevation: 0,
        automaticallyImplyLeading: false,
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.hourglass_top, size: 64, color: Color(0xFF0E9A8B)),
            const SizedBox(height: 24),
            // ✅ Task 2 - Doctor / Pharmacy ki Home kadu - Idhe screen matrame
            // ✅ FIX - 'Your $role request...' Hardcode theesesam - Localized + role param
            Text(
              auth.t('pending_title'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Color(0xFF0F2A44)),
            ),
            const SizedBox(height: 8),
            Text(
              roleLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0E9A8B)),
            ),
            const SizedBox(height: 12),
            // ✅ FIX - Telugu mix Hardcode theesesam - Localized
            Text(
              auth.t('pending_desc'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 24),
            if (auth.error != null && auth.error!.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(auth.error!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
              ),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: auth.isLoading
                    ? null
                    : () async {
                        // Refresh - Admin approve chesara leda check cheyyi
                        final fresh = context.read<AuthProvider>();
                        await fresh.restoreSession();
                        if (!context.mounted) return;
                        final after = context.read<AuthProvider>();
                        if (after.profile?.isApproved == true) {
                          context.go('/home');
                          return;
                        }
                        // ✅ FIX - Inka pending ayithe user ki cheppu - Silent ga undakudadhu
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(after.t('pending_still'))),
                        );
                      },
                child: auth.isLoading
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(auth.t('check_status')),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: auth.isLoading
                  ? null
                  : () async {
                      // ✅ FIX - SignOut tarvatha /language ki vellali - Akkade undakudadhu
                      final ok = await context.read<AuthProvider>().signOut();
                      if (ok && context.mounted) context.go('/language');
                    },
              child: Text(auth.t('sign_out')),
            ),
          ],
        ),
      ),
    );
  }
}