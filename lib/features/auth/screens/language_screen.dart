import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../providers/auth_provider.dart';

class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AuthProvider>();

    final langs = [
      {'name': 'English', 'native': 'English', 'icon': 'A'},
      {'name': 'Telugu', 'native': 'తెలుగు', 'icon': 'త'},
      {'name': 'Hindi', 'native': 'हिन्दी', 'icon': 'ह'},
      {'name': 'Kannada', 'native': 'ಕನ್ನಡ', 'icon': 'ಕ'},
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF6F9F9),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.teal,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.add, color: Colors.white, size: 28),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'ArogyaFile',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFF0B2F3A)),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () {},
                    child: const Text('Help', style: TextStyle(color: AppColors.teal, fontWeight: FontWeight.w700, fontSize: 16)),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              const Text('Choose your language', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Color(0xFF0B2F3A))),
              const SizedBox(height: 6),
              const Text('Select the language you want to use.', style: TextStyle(fontSize: 15, color: Colors.black54)),
              const SizedBox(height: 20),

              ...langs.map((lang) {
                final selected = provider.selectedLanguage == lang['name'];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: InkWell(
                    // FIXED - Idi main fix - Tap cheste 3 panulu jaragali
                    onTap: () async {
                      // 1. Language ni Provider lo set cheyyi - Preview kosam
                      provider.setLanguage(lang['name']!);
                      // 2. FIXED - Phone lo SAVE cheyyi - Idi lekunda Home ki language velladu
                      await provider.saveLocale();
                      // 3. Appudu Login ki vellu
                      if (context.mounted) context.go('/login');
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: selected ? const Color(0xFFD9EDEA) : const Color(0xFFE3F0EE),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.teal.withOpacity(selected ? 0.3 : 0.15)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(lang['native']!, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF0B2F3A))),
                                const SizedBox(height: 2),
                                Text(
                                  selected ? 'Selected' : lang['name']!,
                                  style: const TextStyle(fontSize: 13, color: Colors.black54),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: AppColors.teal, size: 22),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ],
          ),
        ),
      ),
    );
  }
}