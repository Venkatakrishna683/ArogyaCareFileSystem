import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config/supabase_config.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/upload/providers/upload_provider.dart';
import 'routes/app_router.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (SupabaseConfig.isConfigured) {
    try {
      await Supabase.initialize(
        url: SupabaseConfig.url,
        anonKey: SupabaseConfig.anonKey,
      );
    } catch (e) {
      debugPrint('Supabase init failed: $e');
    }
  } else {
    debugPrint('Supabase not configured - Missing SUPABASE_URL / SUPABASE_ANON_KEY');
  }
  final auth = AuthProvider();
  await auth.restoreSession();
  await auth.restoreOtpState();
  String startRoute = '/language';
  if (auth.isLoggedIn) {
    startRoute = '/home'; 
  } else if (auth.phone != null) {
    startRoute = '/otp';
  } else {
    final prefsPhone = auth.phone;
    if (prefsPhone != null) startRoute = '/otp';
  }

  runApp(ArogyaCareFileSystemApp(auth: auth, startRoute: startRoute));
}

class ArogyaCareFileSystemApp extends StatelessWidget {
  final AuthProvider auth;
  final String startRoute;
  const ArogyaCareFileSystemApp({super.key, required this.auth, required this.startRoute});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: auth),
        ChangeNotifierProvider(create: (_) => UploadProvider()),
      ],
      child: MaterialApp.router(
        title: 'ArogyaFile',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        routerConfig: AppRouter.getRouter(startRoute),
      ),
    );
  }
}