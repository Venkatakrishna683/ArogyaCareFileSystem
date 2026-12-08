# Proposed phone authentication handoff for M1-01, M1-02 and M1-03

M1-01 should configure phone sign-in and the SMS provider in Supabase Auth and own profile provisioning and role approval. M1-02 should normalize to E.164, submit the phone through Supabase Auth and verify the SMS code through the Flutter SDK. This gives Flutter a genuine access token, refresh token and canonical `auth.users.id`. M1-03 continues validating the bearer through Auth and taking the actor UUID from that response.

```dart
await supabase.auth.signInWithOtp(phone: e164Phone);
final result = await supabase.auth.verifyOTP(
  phone: e164Phone,
  token: smsCode,
  type: OtpType.sms,
);
final session = result.session;
if (session == null) throw StateError('Phone verification returned no session');
final userId = session.user.id;
```

Drive Flutter routing from SDK session state. At launch read `currentSession`, wait for refresh when the restored session has expired, and use `onAuthStateChange` for initial session, sign-in, token refresh and sign-out. Handle stream errors and cancel the subscription when the provider is disposed. Use the SDK's configured persistence and refresh. Clear local profile state on sign-out and call `supabase.auth.signOut()`. Treat cached preferences as UI data. Supabase access tokens can remain valid until expiry after logout, so M1-09 grant revocation needs independent live authorization checks.

```dart
final active = supabase.auth.currentSession;
if (active == null || active.isExpired) throw StateError('Sign-in required');
final headers = {
  'apikey': publishableKey,
  'Authorization': 'Bearer ${active.accessToken}',
};
// Send to /functions/v1/v1/... using the current session for each request.
```

Agree on one canonical profile table. Use a UUID primary key referencing `auth.users(id)` and provision the profile idempotently through a trusted path using the validated Auth UUID. Migrate legacy phone-based rows only after a verified identity match and handle ambiguous matches explicitly. Keep preference fields separate from server-managed effective roles and approval. Remove direct anonymous grants and enable RLS before exposing the table. Scope authenticated reads to the caller and grant updates only to explicitly permitted preference columns, or expose a narrowly authorized preference endpoint.

```sql
-- Illustrative policy after agreeing on the canonical table and migrating data.
alter table public.profiles enable row level security;
revoke all on public.profiles from public, anon, authenticated;
grant select on public.profiles to authenticated;
grant update (locale) on public.profiles to authenticated;
create policy profile_read_self on public.profiles for select to authenticated
  using ((select auth.uid()) = id);
create policy profile_update_self on public.profiles for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);
```

Validate tomorrow against an isolated Auth configuration with test phone OTP, expired and incorrect codes, app restart, token refresh, logout and two synthetic users. Compare the Auth UUID, profile primary key and prescription actor, then verify own-patient access and cross-patient denial. Discuss migration ownership and remove demo paths as part of the implementation review.

[Supabase phone sign-in](https://supabase.com/docs/reference/dart/auth-signinwithotp) · [OTP verification](https://supabase.com/docs/reference/dart/auth-verifyotp) · [Auth state changes](https://supabase.com/docs/reference/dart/auth-onauthstatechange) · [Session lifecycle](https://supabase.com/docs/guides/auth/sessions)
