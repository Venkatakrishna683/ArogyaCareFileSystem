import 'dart:async';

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
    debugPrint('Supabase not configured');
  }
  final AuthProvider auth = AuthProvider();
  final PrescriptionProvider prescription = PrescriptionProvider();
  auth.onClearPrescriptionState = prescription.clearForSignOut;
  await auth.restoreSession();
  await auth.restoreOtpState();
  String startRoute = '/language';
  final prefs = await SharedPreferences.getInstance();
  final bool hasVerifiedPhone =
      (prefs.getString('saved_phone') ?? '').isNotEmpty;
  if (auth.profile != null) {
    final String role = auth.profile!.requestedRole.toLowerCase().trim();
    final bool approved = auth.profile!.isApproved;
    if (role == 'patient' || approved) {
      startRoute = '/home';
    } else {
      startRoute = '/pending';
    }
  } else if (hasVerifiedPhone || auth.phone != null) {
    if (hasVerifiedPhone) {
      startRoute = '/role';
    } else {
      startRoute = '/otp';
    }
  } else {
    startRoute = '/language';
  }
  runApp(
    ArogyaCareFileSystemApp(
      auth: auth,
      prescription: prescription,
      startRoute: startRoute,
    ),
  );
}

class ArogyaCareFileSystemApp extends StatefulWidget {
  final AuthProvider auth;
  final PrescriptionProvider prescription;
  final String startRoute;

  const ArogyaCareFileSystemApp({
    super.key,
    required this.auth,
    required this.prescription,
    required this.startRoute,
  });

  @override
  State<ArogyaCareFileSystemApp> createState() =>
      _ArogyaCareFileSystemAppState();
}

class _ArogyaCareFileSystemAppState extends State<ArogyaCareFileSystemApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _resumeDraftSync());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _resumeDraftSync();
  }

  void _resumeDraftSync() {
    final String? userId = widget.auth.profile?.userId;
    if (userId == null || userId.isEmpty) return;
    unawaited(widget.prescription.loadDrafts(userId));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: widget.auth),
        ChangeNotifierProvider(create: (_) => UploadProvider()),
        ChangeNotifierProvider.value(value: widget.prescription),
      ],
      child: MaterialApp.router(
        title: 'ArogyaFile',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        routerConfig: AppRouter.getRouter(
          widget.startRoute,
          refreshListenable: widget.auth,
        ),
      ),
    );
  }
}
