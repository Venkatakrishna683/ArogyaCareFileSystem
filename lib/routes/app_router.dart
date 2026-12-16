import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../features/auth/providers/auth_provider.dart';
import '../features/auth/screens/language_screen.dart';
import '../features/auth/screens/login_screen.dart';
import '../features/auth/screens/otp_screen.dart';
import '../features/auth/screens/role_screen.dart';
import '../features/auth/screens/pending_approval_screen.dart';
import '../features/home/screens/home_screen.dart';
import '../features/upload/screens/upload_screen.dart';
import '../features/prescriptions/screens/prescription_list_screen.dart';
import '../features/prescriptions/screens/prescription_detail_screen.dart';
import '../features/pharmacy/screens/find_pharmacy_screen.dart';
import '../features/family/screens/family_vault_screen.dart';
import '../features/wallet/screens/wallet_screen.dart';
import '../features/reminders/screens/reminder_screen.dart';
import '../features/prescription/screens/capture_screen.dart';
import '../features/prescription/screens/upload_status_screen.dart';

class AppRouter {
  // FIXED - AC7 - startRoute tho router - Idi ledu kabatte main.dart error vachindhi
  static GoRouter getRouter(String startRoute) {
    return GoRouter(
      initialLocation: startRoute,
      routes: [
        GoRoute(path: '/language', builder: (c, s) => const LanguageScreen()),
        GoRoute(path: '/login', builder: (c, s) => const LoginScreen()),
        GoRoute(path: '/otp', builder: (c, s) {
          final phone = s.extra as String? ?? '';
          return OtpScreen(phone: phone);
        }),
        GoRoute(path: '/role', builder: (c, s) => const RoleScreen()),
        // ✅ FIX - Task 2 AC3 - Doctor / Pharmacy Unapproved -> /pending
        // Idi lekapothe RoleScreen nundi context.go('/pending') cheste error vasthundhi
        GoRoute(path: '/pending', builder: (c, s) => const PendingApprovalScreen()),
        GoRoute(path: '/home', builder: (c, s) => const HomeScreen()),
        GoRoute(path: '/upload', builder: (c, s) => const UploadScreen()),
        GoRoute(path: '/prescriptions', builder: (c, s) => const PrescriptionListScreen()),
        GoRoute(path: '/prescription-detail', builder: (c, s) => const PrescriptionDetailScreen()),
        GoRoute(path: '/find-pharmacy', builder: (c, s) => const FindPharmacyScreen()),
        GoRoute(path: '/family', builder: (c, s) => const FamilyVaultScreen()),
        GoRoute(path: '/wallet', builder: (c, s) => const WalletScreen()),
        GoRoute(path: '/reminders', builder: (c, s) => const ReminderScreen()),
        // ✅ M1-04 - Capture + Queue - Old routes ni touch cheyyaledu
        // userId / patientId - AuthProvider profile nunchi - ProfileModel lo field peru userId
        GoRoute(
          path: '/capture',
          builder: (c, s) {
            final auth = Provider.of<AuthProvider>(c, listen: false);
            final String userId = auth.profile?.userId ?? '';
            return CaptureScreen(userId: userId, patientId: userId);
          },
        ),
        GoRoute(
          path: '/prescription-queue',
          builder: (c, s) {
            final auth = Provider.of<AuthProvider>(c, listen: false);
            final String userId = auth.profile?.userId ?? '';
            return UploadStatusScreen(userId: userId, patientId: userId);
          },
        ),
      ],
    );
  }

  // Old code kosam - Ekkada AppRouter.router ani vadithe error rakunda
  static GoRouter get router => getRouter('/language');
}