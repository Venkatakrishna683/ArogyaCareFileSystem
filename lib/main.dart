import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config/supabase_config.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/prescription/providers/prescription_provider.dart';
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

  // ✅ FIX - Start route ni profile + approval batti decide cheyyi - isLoggedIn chalu kadu
  String startRoute = '/language';
  final prefs = await SharedPreferences.getInstance();
  final hasVerifiedPhone = (prefs.getString('saved_phone') ?? '').isNotEmpty;

  if (auth.profile != null) {
    final role = auth.profile!.requestedRole.toLowerCase().trim();
    final approved = auth.profile!.isApproved;
    // ✅ 1. Patient -> Home - Role emaina Approved ayithe Home
    if (role == 'patient' || approved) {
      startRoute = '/home';
    } else {
      // ✅ 2. Doctor / Pharmacy Unapproved -> Direct /pending - Home ki vaddu - Flicker vaddu
      startRoute = '/pending';
    }
  } else if (hasVerifiedPhone || auth.phone != null) {
    // ✅ 3. OTP ayipoyindhi kani profile / role ledu -> /role - Malli /otp ki vaddu
    // OTP inka verify avvaledu ante pending_phone matrame untundhi - saved_phone undadhu
    // App restart lo saved_phone unte verified anamata - Role ki pampinchu
    if (hasVerifiedPhone) {
      startRoute = '/role';
    } else {
      startRoute = '/otp';
    }
  } else {
    startRoute = '/language';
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
        ChangeNotifierProvider(create: (_) => PrescriptionProvider()),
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