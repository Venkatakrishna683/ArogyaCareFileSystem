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

    // FIX 1 - Order marchanu: 【entity-Figma¦canonical_name=Figma】 F01 lo English paina undhi
    // Mundhu: ['Telugu', 'English', 'Hindi', 'Kannada']
    // Ippudu: ['English', 'Telugu', 'Hindi', 'Kannada']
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
              // FIX 2 - Header marchanu: Second image la Logo + Help
              // Mundhu: Pedda 'ArogyaFile' text + 'Mee Arogyam...' tagline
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
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0B2F3A),
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () {},
                    child: const Text(
                      'Help',
                      style: TextStyle(
                        color: AppColors.teal,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 28),

              // FIX 3 - Title marchanu: Second image la English lo
              // Mundhu: 'Mee Bhasha Enchukondi / Select Language'
              const Text(
                'Choose your language',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0B2F3A),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Select the language you want to use.',
                style: TextStyle(fontSize: 15, color: Colors.black54),
              ),
              const SizedBox(height: 20),

              // FIX 4 - MAIN FIX: GridView -> List - Ikkade anni marchindi
              // Mundhu: Expanded + GridView.builder (2 columns) - Height ekkuva, Continue meedha ki vachesindhi
              // Ippudu: Column lo 4 chinna cards - Second image la
              ...langs.map((lang) {
                final selected = provider.selectedLanguage == lang['name'];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: InkWell(
                    onTap: () {
                      provider.setLanguage(lang['name']!);
                      // FIX 5 - Continue button lekunda, tap cheste ne Login ki
                      // Second image lo Continue button ledu
                      context.go('/login');
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: selected
                            ? const Color(0xFFD9EDEA)
                            : const Color(0xFFE3F0EE),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.teal.withOpacity(selected ? 0.3 : 0.15),
                        ),
                      ),
                      child: Row(
                        children: [
                          // Native script pedda ga - Telugu aithe 'తెలుగు'
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  lang['native']!,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0B2F3A),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  // Second image lo English kindha 'Selected' undhi
                                  selected && lang['name'] == 'English'
                                      ? 'Selected'
                                      : lang['name']!,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            color: AppColors.teal,
                            size: 22,
                          ),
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