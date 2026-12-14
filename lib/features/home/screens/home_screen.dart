import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../widgets/home_card.dart';
import '../../auth/providers/auth_provider.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  void _comingSoon(BuildContext context, AuthProvider p) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(p.t('coming_soon'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();
    // ✅ AC5 + M1-01 AC3 - Unapproved staff ki pending banner
    final isPending = (p.profile?.requestedRole ?? '').toLowerCase() != 'patient' &&
        !(p.profile?.isApproved ?? true);

    return Scaffold(
      appBar: AppBar(
        title: Text(p.t('home')),
        backgroundColor: const Color(0xFF0E9A8B),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.account_balance_wallet),
            tooltip: p.t('wallet'),
            // ✅ AC5 - Wallet future module - Coming Soon
            onPressed: () => _comingSoon(context, p),
          ),
          IconButton(
            icon: const Icon(Icons.logout, color: Colors.white),
            tooltip: p.t('sign_out'),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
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
                final ok = await context.read<AuthProvider>().signOut();
                if (ok && context.mounted) context.go('/language');
              }
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // ✅ AC5 - Pending banner - Unapproved staff ki
            if (isPending)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(p.t('pending'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),

            // ✅ AC5 - Search - Backend ledu kabatti Coming Soon
            SearchBar(
              hintText: p.t('search'),
              leading: const Icon(Icons.search),
              onTap: () => _comingSoon(context, p),
            ),
            const SizedBox(height: 16),

            // ✅ AC5 - Emergency SOS - Future - Coming Soon
            InkWell(
              onTap: () => _comingSoon(context, p),
              borderRadius: BorderRadius.circular(16),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE8E8),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.emergency, color: AppColors.red, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        p.t('emergency_sos'),
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.red),
                      ),
                    ),
                    Text(p.t('coming_soon'), style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // ✅ AC5 - ONLY implemented action - Upload matrame open avvali
            HomeCard(
              title: p.t('upload'),
              subtitle: p.t('upload_desc'),
              icon: Icons.camera_alt,
              color: AppColors.teal,
              onTap: () => context.push('/upload'),
            ),

            // ✅ AC5 - Future modules - Tap cheste Coming Soon - Open avvakudadhu
            HomeCard(
              title: p.t('my_prescriptions'),
              subtitle: p.t('coming_soon'),
              icon: Icons.folder,
              color: AppColors.navy,
              onTap: () => _comingSoon(context, p),
            ),
            HomeCard(
              title: p.t('find_medicine'),
              subtitle: p.t('coming_soon'),
              icon: Icons.local_pharmacy,
              color: AppColors.green,
              onTap: () => _comingSoon(context, p),
            ),
            HomeCard(
              title: p.t('reminders'),
              subtitle: p.t('coming_soon'),
              icon: Icons.alarm,
              color: AppColors.orange,
              onTap: () => _comingSoon(context, p),
            ),
            HomeCard(
              title: p.t('family'),
              subtitle: p.t('coming_soon'),
              icon: Icons.family_restroom,
              color: Colors.purple,
              onTap: () => _comingSoon(context, p),
            ),
          ],
        ),
      ),
      // ✅ AC5 - Bottom Tab - Home matrame active - Migilinavi Coming Soon
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: 0,
        selectedItemColor: const Color(0xFF0E9A8B),
        onTap: (i) {
          if (i != 0) _comingSoon(context, p);
        },
        items: [
          BottomNavigationBarItem(icon: const Icon(Icons.home), label: p.t('home')),
          BottomNavigationBarItem(icon: const Icon(Icons.folder), label: p.t('vault')),
          BottomNavigationBarItem(icon: const Icon(Icons.person), label: p.t('profile')),
        ],
      ),
    );
  }
}