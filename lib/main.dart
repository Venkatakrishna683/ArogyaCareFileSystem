import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config/supabase_config.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/upload/providers/upload_provider.dart';
import 'routes/app_router.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // FIXED 1 - dotenv.load() ki try-catch pettanu - Idi main fix
  // Mundhu: await dotenv.load(fileName: ".env"); - Fail ayithe white screen
  // Ippudu: Fail ayina kuda app continue avthadhi
  try {
    await dotenv.load(fileName: ".env");
  } catch (e) {
    debugPrint('⚠️ .env load failed: $e - App will continue without MSG91');
  }

  // FIX 1 - Supabase init fail ayina kuda app open avvali
  try {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      anonKey: SupabaseConfig.anonKey,
    );
  } catch (e) {
    debugPrint('Supabase init failed: $e');
  }

  runApp(const ArogyaCareFileSystemApp());
}

class ArogyaCareFileSystemApp extends StatelessWidget {
  const ArogyaCareFileSystemApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => UploadProvider()),
      ],
      child: MaterialApp.router(
        title: 'ArogyaFile',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        routerConfig: AppRouter.router,
      ),
    );
  }
}