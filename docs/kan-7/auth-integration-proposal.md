# Proposed phone authentication handoff for M1-01, M1-02 and M1-03

Production sign-in must establish a genuine Supabase Auth session before the app enables KAN-7. The M1-01/M1-02 owners must remove demo and synthetic identity paths from the production login flow and verify that phone OTP produces a real session. Synthetic accounts are for isolated acceptance only. KAN-7 derives its actor from the verified Auth user UUID and enforces self-patient access.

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

## Verified branch handoff for PR #7

Latest fetched refs were main `91043af`, backend-only-m1-01 `3f64351`, pr-auth-ui `242c554`, ui-changes `d73c4cb` and PR #7 `e79b802`. Scratch merge simulations were clean. Both M1-02 refs are already in main's ancestry. The ui-changes file changes were reverted, so a corrected M1-02 PR needs new commits against recovered main.

| Owner | Current contract and minimum change |
| --- | --- |
| M1-01 | `supabase/functions/verifyOtp/index.ts:10?25` has a demo success without session issuance and directs real numbers to Supabase Auth. Configure native phone OTP in the shared Supabase project and remove the demo success from the real sign-in path. `supabase/functions/getMe/index.ts:5?22` and `supabase/functions/updatePreferences/index.ts:5?28` already validate existing bearers and derive identity from Auth. Align both with the agreed profile table. In a new migration starting from `supabase/migrations/01_users_table.sql:1?13`, replace broad anonymous CRUD with scoped RLS and least-privilege grants, and map verified legacy IDs to an Auth UUID foreign key. |
| M1-02 | On recovered main, `lib/features/auth/services/auth_service.dart:25?115` verifies in `otp_attempts` and reads or writes `profiles`. On ui-changes, lines 23?76 simulate delivery and return a demo ID. Switch the service to the agreed Supabase Auth flow and profile API. In `lib/features/auth/providers/auth_provider.dart:18,41?64,130?145,183?195` on main, derive login, restore, refresh and logout from the SDK session. Read the current access token and Auth UUID for protected requests. |
| M1-03 | `supabase/functions/v1/handler.ts:153?172,195` accepts a genuine Supabase bearer and derives the actor UUID from Auth. Prescription foreign keys reference `auth.users.id`, independent of application profile table names. Keep this contract and confirm a synthetic Flutter OTP session can stage, review, confirm and read a private prescription once M1-01/M1-02 land. |

Functional compatibility remains blocked. The isolated password-grant evidence covers the backend contract. The complete Flutter OTP login-to-confirmation flow remains unverified.
