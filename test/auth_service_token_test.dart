import 'package:arogya_care_file_system/features/auth/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final DateTime now = DateTime.utc(2026, 12, 23, 12);
  final int currentSeconds = now.millisecondsSinceEpoch ~/ 1000;

  test('uses a valid current session without refreshing it',
      () async {
    int refreshCalls = 0;
    String? persisted;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => AuthTokenSession(
        accessToken: 'current-token',
        expiresAt: currentSeconds + 3600,
      ),
      refreshSession: () async {
        refreshCalls++;
        return null;
      },
      signInAnonymously: () async => null,
      persistToken: (String value) async {
        persisted = value;
      },
      clearToken: () async {},
      now: () => now,
    );

    expect(token, 'current-token');
    expect(persisted, 'current-token');
    expect(refreshCalls, 0);
  });

  test('uses the new account session after an account switch', () async {
    AuthTokenSession activeSession = AuthTokenSession(
      accessToken: 'user-1-token',
      expiresAt: currentSeconds + 3600,
    );
    String? persisted;

    Future<String?> ensureToken() => AuthService.ensureTokenForTesting(
          currentSession: () async => activeSession,
          refreshSession: () async => null,
          signInAnonymously: () async => null,
          persistToken: (String value) async {
            persisted = value;
          },
          clearToken: () async {},
          now: () => now,
        );

    expect(await ensureToken(), 'user-1-token');

    activeSession = AuthTokenSession(
      accessToken: 'user-2-token',
      expiresAt: currentSeconds + 3600,
    );

    expect(await ensureToken(), 'user-2-token');
    expect(persisted, 'user-2-token');
  });

  test('refreshes an expired current session and persists its new token',
      () async {
    String? persisted;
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
      signInAnonymously: () async => null,
      persistToken: (String value) async {
        persisted = value;
      },
      clearToken: () async {},
      now: () => now,
    );

    expect(token, 'refreshed-token');
    expect(persisted, 'refreshed-token');
    expect(refreshCalls, 1);
  });

  test('does not fall back to anonymous auth when an expired session fails',
      () async {
    bool cleared = false;
    int anonymousCalls = 0;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => const AuthTokenSession(
        accessToken: 'expired-token',
        expiresAt: 1,
        isExpired: true,
      ),
      refreshSession: () async => null,
      signInAnonymously: () async {
        anonymousCalls++;
        return const AuthTokenSession(accessToken: 'anonymous-token');
      },
      persistToken: (String value) async {},
      clearToken: () async {
        cleared = true;
      },
      now: () => now,
    );

    expect(token, isNull);
    expect(cleared, isTrue);
    expect(anonymousCalls, 0);
  });

  test('recovers a missing Supabase session with anonymous auth',
      () async {
    String? persisted;
    int clearCalls = 0;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => null,
      refreshSession: () async => null,
      signInAnonymously: () async => AuthTokenSession(
        accessToken: 'anonymous-token',
        expiresAt: currentSeconds + 3600,
      ),
      persistToken: (String value) async {
        persisted = value;
      },
      clearToken: () async {
        clearCalls++;
      },
      now: () => now,
    );

    expect(token, 'anonymous-token');
    expect(persisted, 'anonymous-token');
    expect(clearCalls, 1);
  });

  test('rejects an expired refresh and missing anonymous sessions', () async {
    bool cleared = false;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => null,
      refreshSession: () async => const AuthTokenSession(
        accessToken: 'expired-refresh',
        expiresAt: 1,
        isExpired: true,
      ),
      signInAnonymously: () async => null,
      persistToken: (String value) async {},
      clearToken: () async {
        cleared = true;
      },
      now: () => now,
    );

    expect(token, isNull);
    expect(cleared, isTrue);
  });

  test('uses a valid refreshed token when persistence fails', () async {
    bool cleared = false;

    final String? token = await AuthService.ensureTokenForTesting(
      currentSession: () async => AuthTokenSession(
        accessToken: 'expiring-token',
        expiresAt: currentSeconds + 30,
      ),
      refreshSession: () async => AuthTokenSession(
        accessToken: 'refreshed-token',
        expiresAt: currentSeconds + 3600,
      ),
      signInAnonymously: () async => null,
      persistToken: (String value) async {
        throw StateError('preferences unavailable');
      },
      clearToken: () async {
        cleared = true;
      },
      now: () => now,
    );

    expect(token, 'refreshed-token');
    expect(cleared, isTrue);
  });
}
