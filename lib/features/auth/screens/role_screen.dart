import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class RoleScreen extends StatelessWidget {
  const RoleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();

    final roles = [
      {'key': 'patient', 'icon': Icons.person, 'desc_key': 'patient_desc'},
      {'key': 'doctor', 'icon': Icons.local_hospital, 'desc_key': 'doctor_desc'},
      {'key': 'pharmacy', 'icon': Icons.local_pharmacy, 'desc_key': 'pharmacy_desc'},
    ];

    // FIX - Backend requestedRole "Patient" Capital lo vasthundhi - Lowercase ki marchi check cheyyi
    final currentRole = (p.profile?.requestedRole ?? '').toLowerCase();
    final isPending = currentRole != 'patient' && !(p.profile?.isApproved ?? true);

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

            // FIX - Backend Error vasthe - Ikkada chupinchu - SnackBar lo kaadhu - Screen lone undu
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
              // FIX - Double Tap aapu - isLoading true ayithe tap cheyyakudadhu
              final isLoading = p.isLoading;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: InkWell(
                  onTap: isLoading
                      ? null
                      : () async {
                          // STEP 4 FIX - requestRole bool ni check cheyyi - p.error ni kaadu
                          // Server success ayithe matrame Home ki - Fail ayithe Role Screen lone undu
                          final ok = await p.requestRole(r['key'] as String);
                          if (!context.mounted) return;

                          // FIX - ok == true ante Backend approved=true - Home ki vellu
                          if (ok) {
                            context.go('/home');
                            return;
                          }

                          // FIX - ok == false + error == null ante Backend success kani approved=false
                          // Ante Doctor / Pharmacy - Approval Pending - Error kaadhu - SnackBar vaddu
                          if (p.error == null || p.error!.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(p.t('pending'))),
                            );
                            return;
                          }

                          // FIX - ok == false + error undhi ante Real Backend Error - 401 / 404 / Invalid role
                          // Role Screen lone undu - SnackBar lo error chupinchu
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(p.error ?? p.t('retry'))),
                          );
                        },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE3F0EE),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF0E9A8B).withOpacity(0.15)),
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
                                p.t(r['key'] as String),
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
                        // FIX - Loading ayithe spinner chupinchu - Chevron vaddu - Double tap ardham avthundhi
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
              );
            }).toList(),

            const Spacer(),

            // Pending banner - Server profile nundi matrame - Supabase getMe nundi vachina isApproved
            // Frontend lo local ga force cheyyam - AuthProvider lo getMe nundi fresh profile vasthadhi
            // FIX - requestedRole ni lowercase tho compare cheyyi - Backend "Patient" Capital isthundhi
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