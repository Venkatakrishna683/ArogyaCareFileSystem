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

  try {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      anonKey: SupabaseConfig.anonKey,
    );
  } catch (e) {
    debugPrint('Supabase init failed: $e');
  }

  // FIXED - AC4 + AC7 - App open ayyagane session + OTP state restore cheyyi
  // Idi ledu kabatte Refresh kotte Language ki veltundhi
  final auth = AuthProvider();
  await auth.restoreSession();
  await auth.restoreOtpState();

  // FIXED - AC7 - Start route decide cheyyi
  String startRoute = '/language';
  if (auth.isLoggedIn) {
    startRoute = '/home'; // Already login ayyunte - Direct Home
  } else if (auth.phone != null) {
    // OTP pending lo unte - Direct OTP Screen - Language ki kaadu
    // restoreOtpState lo phone set avvali - Kani ippudu phone restore avvatledu kabatti kindha fix chudu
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
        // FIXED - Static router kaadu - startRoute tho router
        routerConfig: AppRouter.getRouter(startRoute),
      ),
    );
  }
}