import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class RoleScreen extends StatelessWidget {
  const RoleScreen({super.key});

  void _goAfterRole(BuildContext context, AuthProvider p) {
    final fresh = p.profile;
    if (fresh == null) return;
    final selected = fresh.requestedRole.toLowerCase().trim();

    // ✅ 1. Patient -> Home
    if (selected == 'patient') {
      context.go('/home');
      return;
    }
    // ✅ 2. Doctor / Pharmacy - Approved ayithe matrame Home
    if (fresh.isApproved) {
      context.go('/home');
      return;
    }
    // ✅ 3. Doctor / Pharmacy - Unapproved ayithe Home vaddu - Pending ki
    context.go('/pending');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();

    // ✅ Task 2 - 3 Roles Matrame - Hospital Admin / Family Member Vaddu
    final roles = [
      {'key': 'patient', 'icon': Icons.person, 'desc_key': 'patient_desc'},
      {'key': 'doctor', 'icon': Icons.local_hospital, 'desc_key': 'doctor_desc'},
      {'key': 'pharmacy', 'icon': Icons.local_pharmacy, 'desc_key': 'pharmacy_desc'},
    ];

    // FIX - Backend requestedRole "Patient" Capital lo vasthundhi - Lowercase ki marchi check cheyyi
    final currentRole = (p.profile?.requestedRole ?? '').toLowerCase();
    final isPending = p.profile != null &&
        currentRole != 'patient' &&
        !(p.profile?.isApproved ?? false);

    return Scaffold(
      backgroundColor: const Color(0xFFF6F9F9),
      appBar: AppBar(
        title: Text(p.t('choose_role')),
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
              p.t('choose_role'),
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF0F2A44)),
            ),
            const SizedBox(height: 6),
            Text(
              p.t('choose_role_sub'),
              style: const TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 20),

            if (p.error != null && p.error!.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(p.error!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
              ),

            // Role Cards - 3 Cards
            ...roles.map((r) {
              final roleKey = r['key'] as String;
              // ✅ FIX - Manager Comment 3 - Guard Ippudu Work Avthundhi
              // Provider requestRole() - Lo isLoading = true - Chesthundhi - Kabatti
              // Ikkada isLoading true ayithe onTap = null - Double Tap Aagipothundhi
              final isLoading = p.isLoading;
              final isSelected = currentRole == roleKey;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Opacity(
                  opacity: isLoading ? 0.5 : 1.0,
                  child: InkWell(
                    onTap: isLoading
                        ? null
                        : () async {
                            // ✅ FIX - Already ee role select chesi unte malli backend call vaddu - Direct navigate
                            if (isSelected && p.profile != null) {
                              if (!context.mounted) return;
                              _goAfterRole(context, p);
                              return;
                            }
                            // ✅ FIX - Await tarvatha stale p vaddu - Fresh provider ni read() tho techuko
                            final ok = await context.read<AuthProvider>().requestRole(roleKey);
                            if (!context.mounted) return;
                            final freshProvider = context.read<AuthProvider>();
                            if (!ok || (freshProvider.error != null && freshProvider.error!.isNotEmpty)) {
                              final msg = freshProvider.error ?? freshProvider.t('service_unavailable');
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(msg)),
                              );
                              return;
                            }
                            if (freshProvider.profile == null) return;
                            _goAfterRole(context, freshProvider);
                          },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFFD6EDEA) : const Color(0xFFE3F0EE),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFF0E9A8B)
                              : const Color(0xFF0E9A8B).withValues(alpha: 0.15),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: const Color(0xFF0E9A8B),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(r['icon'] as IconData, color: Colors.white, size: 28),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.t(roleKey),
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0F2A44)),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  p.t(r['desc_key'] as String),
                                  style: const TextStyle(fontSize: 13, color: Colors.black54),
                                ),
                              ],
                            ),
                          ),
                          if (isLoading)
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else
                            const Icon(Icons.chevron_right, color: Color(0xFF0E9A8B)),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),

            const Spacer(),

            if (isPending)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(p.t('pending'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
          ],
        ),
      ),
    );
  }
}