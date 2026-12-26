import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../widgets/home_card.dart';
import '../../auth/providers/auth_provider.dart';

// ✅ FIX - Stateless -> Stateful - Redirect okasari matrame cheyyali - Build loop aapakunda
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _redirected = false;

  void _comingSoon(BuildContext context, AuthProvider p) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(p.t('coming_soon'))),
    );
  }

  void _redirectOnce(String route) {
    if (_redirected) return;
    _redirected = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go(route);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AuthProvider>();

    // ✅ FIX - Task 2 AC3 - Unapproved Doctor / Pharmacy Home lo undakudadhu
    // Home lo banner chupinchi Patient features ivvadam - Thappu
    // Direct /pending ki pampinchali - Home render cheyyakudadhu
    final role = (p.profile?.requestedRole ?? '').toLowerCase().trim();
    final isUnapprovedStaff = p.profile != null &&
        role != 'patient' &&
        !(p.profile?.isApproved ?? false);

    if (isUnapprovedStaff) {
      _redirectOnce('/pending');
      // Pending ki velthe varaku loading matrame - Home content chupinchaku
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    // ✅ FIX - Profile lekapothe Home chupinchaku - Role select cheyyaledhu anamata
    // OTP ayindhi kani profile ledu -> /role ki - Home lo Patient features ivvadhu
    if (p.profile == null) {
      _redirectOnce('/role');
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(p.t('home')),
        backgroundColor: const Color(0xFF0E9A8B),
        foregroundColor: Colors.white,
        actions: [
          // ✅ FIX - Wallet Icon Theesesam - Home lo Wallet vaddu - Logout matrame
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
            // ✅ FIX - Pending banner Theesesam - Home lo banner undakudadhu
            // Unapproved staff Home ki vasthe paina redirect avtharu - Banner avasaram ledu

            // ✅ AC5 - Search - Backend ledu kabatti Coming Soon
            SearchBar(
              hintText: p.t('search'),
              leading: const Icon(Icons.search),
              // ✅ FIX - SearchBar tap cheste keyboard raakunda - Coming Soon matrame
              onTap: () {
                FocusScope.of(context).unfocus();
                _comingSoon(context, p);
              },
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

            // ✅ M1-04 - Upload -> /capture - Old /upload kaadhu
            HomeCard(
              title: p.t('upload'),
              subtitle: p.t('upload_desc'),
              icon: Icons.camera_alt,
              color: AppColors.teal,
              onTap: () => context.push('/capture'),
            ),

            // ✅ M1-04 - My Prescriptions -> /prescription-queue - Coming Soon kaadhu
            HomeCard(
              title: p.t('my_prescriptions'),
              subtitle: p.t('my_prescriptions_desc'),
              icon: Icons.folder,
              color: AppColors.navy,
              onTap: () => context.push('/prescription-queue'),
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
        type: BottomNavigationBarType.fixed,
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
