# KAN-7 acceptance evidence

| AC | Evidence | Remaining dependency |
| --- | --- | --- |
| 1 | Authorized staging created a private draft with a stable ID and Auth UUID. | App OTP handoff. |
| 2 | Invalid and cross-patient staging was denied. Targeted oversized PUT returned 413 with no stored or confirmed data. | None for the isolated checks. |
| 3 | Draft version, review, atomic confirmation, ordered medicines and explicit null fields passed. | None for the isolated checks. |
| 4 | A discarded confirmation response was replayed with the same key. One prescription and unchanged medicine rows remained. Failed staging stayed outside the vault. | None for the isolated checks. |
| 5 | Second-user draft, prescription, medicines and Storage denial passed. Missing and invalid bearer returned 401. | None for the isolated checks. |
| 6 | Truncated and mismatched images could not be confirmed and remained draft-only. | None for the isolated checks. |
| 7 | Historical fixture evidence. Both synthetic lock orderings passed and a private-image request still returned 200 after fixture revocation. | Relocated to M1-09 / KAN-13. Delegated grant enforcement and image revocation remain unverified. |
| 8 | Three distinct platform contract fixtures passed complete staging, confirmation, replay and access checks. | Actual Android, iOS and Flutter phone OTP platform evidence. |

## Candidate verification

The KAN-7 worktree was fast-forwarded to recovered official main at `91043af`. The candidate Edge Function was deployed only to `arogyafile-kan7-test` as `v1` version 5 with gateway JWT verification enabled. The isolated deployment used `http://127.0.0.1:4173` as its test origin. The repository entrypoint reads the allowlist from `KAN7_ALLOWED_ORIGINS`.

- The deployed gateway returned 204 for an allowlisted PUT preflight and included the exact origin and allowed headers. It returned 403 without an allow-origin header for the denied origin, and 401 for a PUT without a bearer token.
- The isolated database reports RLS enabled on all four KAN-7 tables and a private prescription image bucket with scoped read and insert policies. The authenticated role cannot read idempotency results or execute the write RPC.

See the [Postman guide](postman-guide.md) for evidence capture and the [authentication proposal](auth-integration-proposal.md) for the M1-01/M1-02 handoff.

Newman 6.2.1 executed both credential-free Postman CORS requests against isolated version 5. Both requests and all five assertions passed.

The authenticated isolated run completed 23 of 24 checks on 8 December 2026. The 5,242,881-byte PUT timed out after 75,016 ms and the client did not observe body-send completion. The isolated function and gateway logs had no matching PUT or oversized-rejection marker for that draft. The database showed the draft still open with no stored object or confirmed prescription. Server receipt and HTTP 413 remain unverified for this attempt.

The oversized-only authenticated retry passed against the same deployment. The 5,242,881-byte PUT returned HTTP 413 with ?Prescription image exceeds 5 MiB?. The client recorded body-send completion at 25,446 ms and completion at 26,822 ms. At 16:35:27 UTC the isolated function logged its 413 rejection and the gateway logged the PUT as 413. The Storage lookup returned HTTP 400, the prescription query returned an empty array, and an independent database check confirmed the draft remained open with neither a stored object nor a confirmed prescription. No backend change was needed to obtain this result.

The authenticated Newman run on 8 December 2026 used both confirmed synthetic users. All 27 requests completed with their expected HTTP statuses and 37 of 38 assertions passed. Response evidence includes Auth 200 for both users, oversized PUT 413, corrupt and MIME-mismatched PUTs 422, successful stage 201, confirmation and replay 200, missing and invalid bearer 401, second-user create 403 and draft or staging 404, and preflight 204/403. The failing medicine-order assertion expected positions 1 and 2, but the edit fixture submitted one medicine and the isolated database confirmed position 1 only. The collection now submits two synthetic medicines.

All 24 distinct isolated live checks have passing evidence across two reports. The full authenticated run passed 23 of 24; the oversized-only retry passed the remaining check with HTTP 413, no stored object, no confirmed prescription and an open draft.

Authenticated Newman completed all 27 expected HTTP responses and passed 37 of 38 assertions on its first run. The only failure was a one-medicine fixture paired with a two-position assertion. After correcting the fixture, the focused live rerun returned 200 for ordered medicine read-back and passed 7 of 7 requests and 9 of 9 assertions. The suite used confirmed synthetic accounts and no credentials or tokens are included in the evidence.

## Integration recheck

Scratch merge simulation passed for PR #7 against main and the current M1-01/M1-02 refs. Functional compatibility is blocked by the Flutter OTP-to-Supabase session handoff. See the [minimal integration proposal](auth-integration-proposal.md).

- AC7. The isolated confirmation RPC locks the draft. The isolated public schema has only the four KAN-7 tables and contains no patient-grant model. The temporary read-denial policy from the passing fixture was absent. An actual concurrent confirmation and grant revocation test requires M1-09's transaction-time grant check and Storage revocation contract.
- AC8. Repository PNG (72 bytes), JPEG (631 bytes) and WebP (36 bytes) fixtures matched the successful isolated harness bytes. Both focused image tests passed. The existing isolated authenticated Origin-bearing upload and preflight establish the server contract. The workspace did not have Flutter, adb or xcrun on PATH. Actual Android, iOS and browser app uploads with Flutter-issued tokens remain unverified.

## AC7 and AC8 targeted isolated run

AC7 remains open. The isolated fixture serialized both orderings around the grant row. Confirmation-first committed one prescription and two medicines, then revocation committed. Revocation-first committed first, the waiting confirmation was denied, and zero prescriptions were saved. In both runs the second backend requested the lock before the first transaction released it and acquired it afterwards. SQL RLS returned zero prescriptions, medicines and Storage object rows to the revoked owner. Live REST returned HTTP 200 with an empty prescription array, but a previously readable private image URL still returned HTTP 200. The harness stopped at that first Storage failure. The reason for the SQL/HTTP discrepancy was not established. In a separate rollback-only check the unchanged production confirmation RPC still accepted the revoked-first draft, demonstrating the missing M1-09 grant check. No production code changed. The fixture schema, functions and restrictive policies were removed and their absence was verified.

AC8 platform-contract fixture coverage passed 3 of 3 on isolated version 5. The Android case used a camera-style JPEG with EXIF orientation, iOS used a synthetic portrait screenshot PNG, and web used a distinct landscape PNG with browser-origin preflight. Each performed private staging, versioned editing, review, confirmation and same-key replay. All returned identical record and medicine schemas, one confirmed row, and identical replay payloads. The owner read matching bytes (200); the second patient and public image route were denied (400). Web upload preflight returned 204. These are representative HTTP fixtures. Native Android and iOS application runs, and platform runs through Flutter phone OTP, remain unverified.

Observed AC7 waits were about 5.44 seconds for revocation after confirmation and 20.25 seconds for confirmation after revocation. The first revocation-first attempt ran sequentially, so the ordering was repeated with an explicit transaction hold to prove overlap. The 9 December 2026 targeted report recorded eight passing checks and one failing HTTP revocation check.
## Phase 1 hosted preflight · 9 December 2026

The isolated project `arogyafile-kan7-test` (`amnjhasquvkascwdjkqf`) was active and healthy on PostgreSQL 17. The hosted migration history contained `20261205174517 prescription_core_v1`, `20261206110759 prescription_idempotency`, `20261206110803 prescription_draft_review`, and `20261208185815 auth_profile_experiment`. The Phase 1 constraint and migration were absent. The existing experimental migration is outside this rollout.

- Edge `v1` was active at version 5 with gateway JWT verification enabled. The previously tested browser origin was `http://127.0.0.1:4173`. The current environment value was not independently read.
- The `prescription-images-v1` bucket was private, with a 10,485,760-byte cap and JPEG, PNG, and WebP allowed. Read-only inventory found zero prescriptions and zero objects over 5,242,880 bytes.
- The migration connection had `TRIGGER` privilege on `storage.objects` and the service role had the privilege required to lock its metadata rows. The candidate defines its restricted trigger function in an application schema, uses a supported trigger and policy on `storage.objects`, and configures the bucket via Storage rather than direct metadata writes. [Managed schema changes](https://supabase.com/changelog/34270-restricting-access-on-auth-storage-and-realtime-schemas-on-april-21-2025) · [Bucket configuration](https://supabase.com/docs/guides/storage/buckets/creating-buckets)
- Baseline security advisors reported RLS with no client policy on the service-only request-results table, callable `SECURITY DEFINER` function `public.ensure_my_profile()` from the existing auth experiment, and disabled leaked-password protection. [RLS advisor](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy) · [Function advisor](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable) · [Password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection)

**Stopped before migration, bucket update, or deployment.** The project has two confirmed accounts, but the existing synthetic users' sign-in credentials were unavailable. This report records live preflight observations. Authenticated Phase 1 evidence, session behavior, and post-deployment advisor results remain pending. The earlier 27 local tests still apply. AC7 remains incomplete.

### Rollback procedure for the isolated cutover

1. Before any hosted write, confirm the isolated ref and both existing synthetic sign-ins. Capture the deployed version 5 bundle and JWT setting, the current CORS settings, and the live KAN-7 RPC bodies, execution grants, and policy definitions. Record the bucket settings above again. Keep confirmation traffic paused while the database and Edge function are on different revisions.
2. A failed forward SQL transaction rolls back its schema changes. If Phase 1 has committed and must be reverted, apply an inspected compensating migration in the isolated project. Restore the captured legacy RPC definitions, grants, and RLS policies in one transaction and remove the Phase 1 Storage trigger and its private routines in dependency order. Preserve prescription, medicine, object, and idempotency data and migration history. Prefer keeping the 5 MiB limit during recovery. Obtain approval before weakening a guard or changing any data.
3. Redeploy the captured version 5 bundle with gateway JWT verification enabled and restore the captured CORS settings. If bucket configuration must be reverted, use the supported Storage API and verify privacy and MIME settings on read-back. Run synthetic confirmation, replay, and denial checks before reopening confirmation traffic.

## PR review follow-up · 10 December 2026

The combined local Node and embedded PostgreSQL suite passed **33 tests**. It covers signature-first MIME validation, missing and understated upload length, exact size boundaries, CORS canonical origins, clean and legacy SQL upgrade paths, service-only writes, confirmation proof conflicts, reference-based confirmation replay, create rollback and retry, Postman export checks, and sanitized diagnostics. A local loopback test verified that the retrying client can lose the response at the socket. The authenticated integration harness now uses that transport mechanism against the real confirmation route when run. Embedded PostgreSQL shares one connection, so overlapping database transactions and real hosted transport replay remain pending.

No new authenticated hosted or manual Postman run was performed. Read-only isolated checks confirmed that both candidate migrations are still absent, Edge v1 is still version 5 with JWT verification enabled, the private bucket still has a 10 MiB limit and the same MIME allowlist, and security advisors returned the three baseline findings above. The updated Postman collection uses Local Vault for the publishable key, passwords and issued access tokens. The new HTML report records allowlisted diagnostics and assertion summaries without embedding response records or image bytes.

Ramesh moved AC7 to [M1-09 / KAN-13](https://arogyafilesystem.atlassian.net/browse/KAN-13). KAN-7 covers the self-patient flow. On 10 December 2026, both authenticated hosted suites passed against candidate `01492e1` on isolated project `amnjhasquvkascwdjkqf`. Evidence includes the validated size constraint, Storage boundaries, confirmed-image byte comparisons, safe retries, refreshed self-access, cross-patient denial, and refresh rejection after sign-out. Reuse of the issued JWT after sign-out returned 401 in that run. Genuine natural expiry was skipped.

The isolated CORS preflight returned 204 for `http://127.0.0.1:4173` with its exact allow-origin header. The localhost alias, a different port, the opaque `null` origin, and an unapproved HTTPS origin returned 403 without that header. Local production-mode checks cover unsafe settings and denied requests. Actual production CORS configuration and M1-01/M1-02 session handoff remain release checks.

The targeted check using harness commit `a47aa98` passed on isolated project `amnjhasquvkascwdjkqf`. A 5,242,881-byte chunked upload without Content-Length returned HTTP 413, with no Storage object or prescription created. The same genuine bearer that previously authenticated returned HTTP 401 after natural expiry. This provides the expiry evidence that the earlier hosted suite skipped. The current Postman Desktop Local Vault run remains pending. See the [Confluence-ready evidence summary](confluence-evidence.md). The narrower writer identity, actor binding, administrative cleanup authority, and legacy result retention require reviewer decisions.

## Isolated hosted run · 10 December 2026

After the isolated rollout of candidate `75abcc7`, the authenticated Phase 1 run passed the direct Storage and confirmation byte-boundary checks, cross-patient denial, and lost-response replay against the real confirmation route. The three platform fixtures all passed separately. The Phase 1 run stopped when Storage returned HTTP 500 on a stale upsert against a confirmed object. The isolated PostgreSQL log recorded the confirmed-image immutability guard's denial. The original harness stopped before downloading and comparing the bytes and before testing refreshed, expired, or revoked sessions.

The isolated project applied only `20261210101924_kan7_storage_denial_status.sql`. Comparing the previous hosted function body to the replacement confirmed that the confirmed-image branch changed from `PT409` to `42501`, with its conditions and locking intact. The trigger remains enabled. On the known 72-byte synthetic PNG from the earlier run, a privileged Storage probe received HTTP 400 with the Storage error class `Unauthorized` for both POST and PUT. A fresh download after each attempt matched the original SHA-256. The revised harness compares bytes after each stale mutation attempt and still fails on an unexpected status. The combined local suite passed all 33 tests. An end-user bearer rerun and its session checks are separate from this privileged Storage probe.
