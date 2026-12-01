import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';

class RoleScreen extends StatelessWidget {
  const RoleScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();

    // Roles - F03 prakaram
    final roles = [
      {'key': 'patient', 'icon': Icons.person, 'desc': 'Upload prescriptions, find medicines'},
      {'key': 'doctor', 'icon': Icons.local_hospital, 'desc': 'Manage patients, write prescriptions'},
      {'key': 'pharmacy', 'icon': Icons.local_pharmacy, 'desc': 'Manage stock, serve orders'},
    ];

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
            const Text(
              'Select your role to continue.',
              style: TextStyle(fontSize: 14, color: Colors.black54),
            ),
            const SizedBox(height: 20),

            // Role Cards - 3 Cards
            ...roles.map((r) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: InkWell(
                  onTap: () async {
                    // Requested Role ni save cheyyi - Effective Role ni marcham
                    // AC2: Doctor adigithe, isApproved = false avthadhi
                    await p.requestRole(r['key'] as String);
                    if (context.mounted) context.go('/home');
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
                                r['desc'] as String,
                                style: const TextStyle(fontSize: 13, color: Colors.black54),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right, color: Color(0xFF0E9A8B)),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),

            const Spacer(),

            // Pending Approval Banner - F03 State
            // Doctor / Pharmacy adigithe, approval pending lo untadhi
            if (p.profile?.requestedRole != 'patient' && !(p.profile?.isApproved ?? true))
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