import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../widgets/home_card.dart';
import '../../auth/providers/auth_provider.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: Text(p.t('home')),
        backgroundColor: const Color(0xFF0E9A8B),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.account_balance_wallet),
            tooltip: p.t('wallet'),
            onPressed: () => context.push('/wallet'),
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.white),
            tooltip: p.t('sign_out'),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  // FIXED - Hardcoded Telugu / English vadakudadhu - t() vadali
                  title: Text(p.t('sign_out')),
                  content: Text(p.t('sign_out_confirm')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(p.t('cancel'))),
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(p.t('sign_out'), style: const TextStyle(color: Colors.red)),
                    ),
                  ],
                ),
              );
              if (confirm == true && context.mounted) {
                await context.read<AuthProvider>().signOut();
                if (context.mounted) context.go('/language');
              }
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFFE8E8),
                borderRadius: BorderRadius.circular(16),
              ),
              // FIXED - const Row vadakudadhu - p.t() vadali kabatti const theesanu
              child: Row(
                children: [
                  const Icon(Icons.emergency, color: AppColors.red, size: 36),
                  const SizedBox(width: 12),
                  Text(
                    p.t('emergency_sos'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.red),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            HomeCard(
              title: p.t('upload'),
              subtitle: p.t('upload'),
              icon: Icons.camera_alt,
              color: AppColors.teal,
              onTap: () => context.push('/upload'),
            ),
            HomeCard(
              title: p.t('my_prescriptions'),
              subtitle: p.t('my_prescriptions'),
              icon: Icons.folder,
              color: AppColors.navy,
              onTap: () => context.push('/prescriptions'),
            ),
            HomeCard(
              title: p.t('find_medicine'),
              subtitle: p.t('find_medicine'),
              icon: Icons.local_pharmacy,
              color: AppColors.green,
              onTap: () => context.push('/find-pharmacy'),
            ),
            HomeCard(
              title: p.t('reminders'),
              subtitle: p.t('reminders'),
              icon: Icons.alarm,
              color: AppColors.orange,
              onTap: () => context.push('/reminders'),
            ),
            HomeCard(
              title: p.t('family'),
              subtitle: p.t('family'),
              icon: Icons.family_restroom,
              color: Colors.purple,
              onTap: () => context.push('/family'),
            ),
            const SizedBox(height: 16),
            Text(
              p.t('coming_soon'),
              style: const TextStyle(color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}