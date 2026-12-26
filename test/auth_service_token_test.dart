import 'package:arogya_care_file_system/features/auth/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final DateTime now = DateTime.utc(2026, 12, 23, 12);
  final int currentSeconds = now.millisecondsSinceEpoch ~/ 1000;

  test('uses a valid current Supabase session without refreshing', () async {
    int refreshCalls = 0;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => AuthTokenSession(
        accessToken: 'current-token',
        expiresAt: currentSeconds + 3600,
      ),
      refreshSession: () async {
        refreshCalls++;
        return null;
      },
      now: () => now,
    );

    expect(token, 'current-token');
    expect(refreshCalls, 0);
  });

  test('refreshes an expired current Supabase session', () async {
    int refreshCalls = 0;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => const AuthTokenSession(
        accessToken: 'expired-token',
        expiresAt: 1,
        isExpired: true,
      ),
      refreshSession: () async {
        refreshCalls++;
        return AuthTokenSession(
          accessToken: 'refreshed-token',
          expiresAt: currentSeconds + 3600,
        );
      },
      now: () => now,
    );

    expect(token, 'refreshed-token');
    expect(refreshCalls, 1);
  });

  test('returns null when no persisted Supabase session exists', () async {
    int refreshCalls = 0;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => null,
      refreshSession: () async {
        refreshCalls++;
        return null;
      },
      now: () => now,
    );

    expect(token, isNull);
    expect(refreshCalls, 1);
  });

  test('returns null when an expired session cannot be refreshed', () async {
    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => const AuthTokenSession(
        accessToken: 'expired-token',
        expiresAt: 1,
        isExpired: true,
      ),
      refreshSession: () async => null,
      now: () => now,
    );

    expect(token, isNull);
  });

  test('refreshes a session close to expiry', () async {
    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => AuthTokenSession(
        accessToken: 'expiring-token',
        expiresAt: currentSeconds + 30,
      ),
      refreshSession: () async => AuthTokenSession(
        accessToken: 'refreshed-token',
        expiresAt: currentSeconds + 3600,
      ),
      now: () => now,
    );

    expect(token, 'refreshed-token');
  });
}
