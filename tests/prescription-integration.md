# KAN-7 local integration test

Use a disposable Supabase CLI project on a machine with a supported local runtime and Node.js 20 or later. Initialize a fresh project outside the app checkout. Copy migrations `002` through `004` and the entire `supabase/functions/v1` directory into the equivalent locations in that project. The empty `001` migration is unnecessary for this fresh fixture.

Use the default local API port (54321). Enable email/password signup and turn off email confirmation for this disposable stack so the test can sign in immediately after signup. Keep Edge Function JWT verification enabled. Start the local stack with `supabase start`, then serve the function with `supabase functions serve v1` if your CLI does not serve it automatically. Run these commands from the disposable project. See the [Supabase CLI setup guide](https://supabase.com/docs/guides/local-development/cli/getting-started).

Set `KAN7_LOCAL_ANON_KEY` in the test process environment to the local stack's legacy anon key from `supabase status`. From the app checkout, run:

```powershell
node tests/prescription-integration.mjs
```

In local mode the test uses `http://127.0.0.1:54321` and creates fresh synthetic accounts. In both modes it rejects redirects and reads database rows through the Data API with the patients' own sessions. Each run leaves synthetic records for inspection.

Open the HTML report at the path printed by the command. A completed run shows saved records, the downloaded PNG, and each access check. An incomplete run shows the failure and only the checks that ran. The report contains synthetic IDs and data. It omits passwords, API keys, and session tokens.

## Isolated cloud project

The `--isolated-kan7` flag targets only project `amnjhasquvkascwdjkqf`. Set `KAN7_ISOLATED_PUBLIC_KEY` to its publishable API key and supply two distinct, confirmed synthetic accounts through `KAN7_OWNER_EMAIL`, `KAN7_OWNER_PASSWORD`, `KAN7_OTHER_EMAIL`, and `KAN7_OTHER_PASSWORD`. The test signs in with those accounts. It performs no cloud signup or email confirmation.

```powershell
node tests/prescription-integration.mjs --isolated-kan7
```

After deploying the candidate to the isolated project, set `KAN7_TEST_BROWSER_ORIGIN` to one of its `KAN7_ALLOWED_ORIGINS` entries to exercise gateway preflight and an Origin-bearing PUT. The harness sends HTTP directly. Use the browser separately to verify browser enforcement.

The lost-response check discards the successful confirmation response body, reads the committed row independently, and retries with the same key and payload. It verifies replay and persistence once the isolated run reaches that step.

## AC7 test-only read revocation

Use a direct PostgreSQL connection to the isolated project with a database role that can create a policy and switch to `authenticated`. Supply the synthetic owner's UUID and a confirmed synthetic prescription with medicines from the same run. Use a local PostgreSQL password file or another secure credential mechanism.

```powershell
psql -h db.amnjhasquvkascwdjkqf.supabase.co -U postgres -d postgres -v owner_id=OWNER_UUID -v prescription_id=PRESCRIPTION_UUID -f tests/kan7-revocation-fixture.sql
```

The fixture runs in a single transaction, compares visibility before and after a temporary restrictive policy takes effect, and rolls back. The database connection must be dedicated to this invocation. A SQL exception stops psql and disconnects, rolling back the transaction. Run against synthetic data when no other isolated regression is running. It exercises prescription and dependent medicine RLS. Storage access, confirmation races and the M1-09 grant lifecycle require separate integration evidence.

### Platform contracts and concurrent AC7 fixture

Run `tests/run-prescription-integration.ps1 -PlatformFixturesOnly -RaceFixtures` with the two confirmed isolated synthetic accounts and `KAN7_TEST_BROWSER_ORIGIN` set to the deployed loopback origin. This targets the platform fixtures instead of rerunning the full suite. It uses an Android-style EXIF JPEG, an iOS screenshot-style PNG, and a distinct landscape web file fixture. The web case sends the browser preflight and Origin header. The checks compare confirmation schema, stored bytes, owner and denied reads, and same-key replay. The runner is an HTTP fixture client and does not exercise native pickers or the Flutter OTP handoff.

For the race, the harness stages two reviewed synthetic drafts with real private objects and writes a local coordination JSON containing the run ID and draft IDs. In the isolated project, set `kan7_fixture.run_id`, `kan7_fixture.confirm_first`, and `kan7_fixture.revoke_first` from that file in the same database session, then run [the race fixture SQL](kan7-ac7-race-fixture.sql). The fixture adds a private wrapper and restrictive read policies for those two tagged drafts. The wrapper locks the fixture grant and delegates authorized writes to the existing confirmation RPC.

In two independent connections, run `select kan7_ac7_fixture.race(DRAFT_UUID, 'confirm', 8);` and `select kan7_ac7_fixture.race(DRAFT_UUID, 'revoke', 0);` for the confirmation-first draft. Start confirmation first. For the second draft start revocation with an eight-second hold, followed by confirmation with no hold. Verify distinct backend PIDs and that each second transaction requested the lock before the first finished and acquired it afterwards. Verify one confirmation, zero confirmations on the revoked-first draft, and denied subsequent reads as the synthetic owner. Create the coordination `.verify` marker once both revocations commit so the waiting harness can check live REST and Storage access.

After evidence capture, drop policy `kan7_ac7_fixture_image` on `storage.objects` and policy `kan7_ac7_fixture_prescription` on `public.prescriptions`, then drop the two fixture functions, the grant table, and schema `kan7_ac7_fixture` in one transaction. These policies and the wrapper are isolated fixtures. M1-09 must supply the actual grant check and shared locking contract before this criterion can pass against the production route.

The PowerShell launcher can collect both accounts interactively and open the generated report. It masks the inputs and passes the credentials to the Node child process only.

```powershell
.\tests\run-prescription-integration.ps1
```

## V3 API handoff

All requests use a patient access token. On Supabase, prefix these routes with `/functions/v1`.

| Method and route | Body or header | Result |
|---|---|---|
| `POST /v1/patients/{patientId}/drafts` | Send a fresh `Idempotency-Key` per logical draft | `201` with the same draft ID and initial version on replay |
| `PUT /v1/drafts/{draftId}/image` | Raw PNG, JPEG, or static WebP bytes with matching `Content-Type` | `201` when staged, `200` when identical bytes already exist, `422` for invalid media |
| `GET /v1/drafts/{draftId}` | No body | Draft ID, status, version, review state, current details, and medicine rows |
| `PATCH /v1/drafts/{draftId}` | `{"version":1,"doctor_name":"Synthetic Doctor","medicines":[{"name":"Synthetic Medicine","morning":false}]}` | Replaces the editable details and medicine list, increments version, and clears review. Omitted clinical fields become null. |
| `POST /v1/drafts/{draftId}/review` | `{"version":2}` | Marks that version reviewed |
| `POST /v1/drafts/{draftId}/confirm` | `{"version":2}` and an `Idempotency-Key` | Returns the prescription ID and saved medicine rows. Conflicting keys, stale versions, unreviewed drafts, and missing images receive `409`. Invalid stored media receives `422`. |

Uploads are limited to 5 MiB, 4,096 pixels on either axis, and 8 million total pixels. The scoped Storage insert policy from migration 002 stays in place. For staging-time content checks, use the Edge image route. Confirmation also validates bytes from Storage, including images uploaded directly. Storage objects are immutable for patients. After an interrupted upload, retry the same bytes on the same draft. Use a new draft if a legacy direct upload already occupies the reserved path with different or invalid bytes.

## V3 oversized upload regression

The original combined staging check hid the failing request. The instrumented run showed that truncated, corrupted, MIME-mismatched, and unsupported inputs returned HTTP 422. The 5 MiB + 1 byte PUT hit the original 10-second client timeout without an HTTP response. In the standalone live rerun, Node reported body sent at 13,620 ms and received HTTP 413 at 13,833 ms. The Edge invocation and handler log confirm the rejection. The fixture took longer to send than the original client deadline, so that deadline could expire during transmission. A later 30-second attempt timed out before the client reported the full body sent. The 7 December sprint recorded a valid HTTP 413 after 57.45 seconds, with client body-send at 53.14 seconds. The harness now allows 75 seconds for this oversized fixture only. A local stream with a cancellation promise that never resolves reproduced the validator's stalled rejection. Supabase also documents reports of gateway stalls when functions leave incoming upload bodies unread.

The 5 MiB acceptance limit is unchanged. For an incoming request with a declared size just over the limit, the validator streams and discards the upload, with at most 64 KiB of discard headroom and a 10-second deadline. It neither decodes nor stores those bytes. The handler returns HTTP 413 when it detects an oversized upload, including when the actual stream crosses the limit with absent or understated Content-Length. Larger declared sizes are rejected without awaiting cancellation. A timeout or disconnect before the handler replies remains a transport failure, not evidence of a rejection.

The HTML report lists allowlisted routes, fixture labels, HTTP statuses or transport failures, and public error details. It reports asserted outcomes without including raw responses, account IDs, tokens, stored records or image bytes. The suite exercises PNG, JPEG and WebP staging, confirmation, and private download. The confirmation retry test drops the first successful upstream response at a loopback proxy, verifies that a single row committed, then retries with the same key. Run local HTTP regressions with `node --test tests/prescription-api.test.mjs`.

## Phase 1 verification

Use Node 24 or later. To exercise the SQL on embedded PostgreSQL, install `@electric-sql/pglite` into a temporary directory, set `KAN7_SQL_TEST_MODULES` to that directory, and run `node --test tests/prescription-api.test.mjs tests/prescription-sql.test.mjs`. The database tests replay the migration chain on a clean schema and on an upgrade with synthetic oversized legacy data. The Storage and Auth schemas in this test are fixtures. The test checks database policy, metadata locking and RPC behavior. Real Supabase Storage, the gateway, and the auth provider require the HTTP harness.

Use `node tests/prescription-integration.mjs --phase1` after local migration, bucket configuration, and function setup. The same test takes `--isolated-kan7` only after the matching candidate and bucket configuration are approved and applied. It tests direct upload boundaries at 5242879, 5242880 and 5242881 bytes, attempts direct RPC confirmation and stale upserts, and compares the downloaded confirmed bytes. It also refreshes a synthetic second patient's session, checks cross-patient denial, signs out only that test session, verifies refresh revocation, and records the actual response to the issued access JWT after sign-out. Supabase can continue accepting an issued access token until expiry. Use a short test JWT lifetime or provide a genuine already-expired second-patient token in `KAN7_TEST_EXPIRED_ACCESS_TOKEN` for the expiry check. Keep credentials and tokens in the process environment.

The race fixture remains synthetic. It supplies the Storage metadata matching its prepared image to the new RPC. Passing that fixture does not establish production-path grant revocation.

References: [Supabase Edge Function limits](https://supabase.com/docs/guides/functions/limits), [Edge Runtime unread-body issue](https://github.com/supabase/supabase/issues/39287), and [Supabase changelog](https://supabase.com/changelog).

Run `tests/run-prescription-integration.ps1 -OversizedOnly` to use just the confirmed owner account for a standalone oversized probe. The standard launcher runs the same isolated probe before the rest of the V3 suite. Both modes use the feature worktree as the terminal and Node working directory. The report includes the oversized fixture's exact byte count, client-side body-send milestone, and elapsed time. The body-send milestone reflects the client transport and does not by itself prove that the gateway received the full request.
