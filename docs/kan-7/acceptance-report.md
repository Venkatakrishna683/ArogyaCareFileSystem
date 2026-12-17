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

### December 10 authenticated immutability evidence

The synthetic patient signed in, uploaded a private image and confirmed the prescription. With that patient's bearer, the suite attempted both a stale POST upsert and a PUT replacement directly against Storage. Both writes were denied. A fresh authenticated download after each attempt matched the original bytes. This is end-user evidence for the [`01492e1` baseline](https://github.com/rameshn3/ArogyaCareFileSystem/commit/01492e1). The earlier privileged probe is separate, and the experimental signed writer still needs its own authenticated run.

The isolated CORS preflight returned 204 for `http://127.0.0.1:4173` with its exact allow-origin header. The localhost alias, a different port, the opaque `null` origin, and an unapproved HTTPS origin returned 403 without that header. Local production-mode checks cover unsafe settings and denied requests. Actual production CORS configuration and M1-01/M1-02 session handoff remain release checks.

The targeted check using harness commit `a47aa98` passed on isolated project `amnjhasquvkascwdjkqf`. A 5,242,881-byte chunked upload without Content-Length returned HTTP 413, with no Storage object or prescription created. The same genuine bearer that previously authenticated returned HTTP 401 after natural expiry. This provides the expiry evidence that the earlier hosted suite skipped. The current Postman Desktop Local Vault run remains pending. See the [Confluence-ready evidence summary](confluence-evidence.md). The narrower writer identity, actor binding, administrative cleanup authority, and legacy result retention require reviewer decisions.

## Review dispositions, 11 December 2026

GitHub did not return PR #7 metadata or live review threads for this session. The following dispositions apply to the last available review snapshot and the checks recorded in this repository. Confirm the current thread state and reviewer acceptance criteria before marking any thread resolved.

| Review item | Evidence | Remaining action and merge impact |
| --- | --- | --- |
| [RPC privileges](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4869046305) and [database actor binding](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4869070020) | The local signed writer limits table access and binds the actor and image proof to Edge's assertion. Embedded PostgreSQL verifies authorization, legacy upgrade and retry behavior. | Treat both as merge blockers if the reviewer requires the narrower writer for KAN-7. Confirm that verified Edge attestation meets the requirement, approve an isolated cutover, and verify live privileges, Storage locking, writes, retries and denials. See the [writer evaluation](writer-hardening-proposal.md). |
| [Chunked oversized upload](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4869019706) | The isolated baseline returned 413 for exactly 5 MiB + 1 without Content-Length. No Storage object or prescription was created. | Ready for reviewer verification on the baseline. Rerun against the writer candidate during isolated acceptance. |
| [Session integration](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4852943992) | Genuine isolated access and refresh passed. The same access token returned 401 after natural expiry. | The KAN-7 expiry check is satisfied on the baseline. Real M1-01/M1-02 session handoff remains a release dependency. Record ownership for that check before closing the combined thread. |
| [Production CORS](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4852934510) | Local production-mode tests reject unsafe configurations. Isolated preflight accepts its configured origin and rejects other origins. | Verify the actual deployed allowlist and permitted and denied preflights during the authorized production release check. |
| [Postman Local Vault](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4869091648) | Automated checks cover the blank export and Vault-backed authentication headers. | Run the updated collection in Postman Desktop with isolated synthetic credentials and record sanitized results. Merge impact depends on whether Desktop acceptance is required for PR #7. |
| [Administrative image cleanup](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4869042694) | The image immutability guard remains active. | A follow-up can define operator authority, eligible records, retention rules, object disposition and auditing. Keep the guard in force. |
| [Historical replay retention](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7#discussion_r4869060193) | New confirmations store a reference and object proof. The upgrade test preserves historical responses and exercises their retry path. | A follow-up can define the retry window, treatment of historical responses and tests for expiry and replay. Obtain the retention decision before changing historical data. |

## Signed-writer isolated preflight, 11 December 2026

Ramesh approved trying the signed writer on the isolated project. Read-only checks confirmed the target name `arogyafile-kan7-test` and ref `amnjhasquvkascwdjkqf`, healthy status, PostgreSQL 17.12, and active Edge `v1` version 7 with gateway JWT verification enabled. Migrations through `20261210101924` and both old public write RPCs are present. The new writer migration, wrapper, role and key table are absent. The database inspection identity was `postgres`. It has CREATEROLE, the required HMAC function is available, and the exact zero-row Storage metadata locking probe succeeded. The baseline contains 68 drafts and 37 prescriptions.

Retrieved the deployed Edge source and the definitions, owners and grants of the affected functions, tables and private schema for rollback preparation. During an approved isolated cutover, pause writes before switching RPCs and Edge together. If verification fails, restore the previous RPC definitions and privileges, remove the candidate entry point and policies, redeploy the captured Edge bundle with gateway JWT verification, and verify the baseline path before reopening writes. Preserve prescription, replay and Storage records. Hosted rollback execution remains pending.

The Supabase connector cannot set Edge secrets. The CLI secret listing requires an authenticated Management API session, which is absent, so `KAN7_WRITER_KEY` configuration could not be verified or provisioned. The two isolated synthetic test logins also were unavailable to the test harness. No hosted mutation or candidate HTTP test was attempted. The local Node and embedded PostgreSQL rerun passed all 35 checks. Previous hosted baseline results remain baseline evidence.

## Isolated writer migration and recovery rehearsal, 11 December 2026

The active `v1` had advanced to version 9. Its bundle hash, source files, entry point and JWT setting matched captured version 8. Redeploying the three captured source files under `kan7-v8-recovery` succeeded. The recovered copy returned HTTP 401 without a JWT and HTTP 403 for a denied preflight origin. Live `v1` was left in place. Authenticated recovery and a committed database reversal were outside this rehearsal.

The first migration attempt failed with PostgreSQL `42501` on the function-level `kan7.verified_actor` setting. The transaction rolled back and preserved the baseline RPC. The revised wrapper sets the verified actor transaction-locally and restores the preceding setting on success. Embedded clean-install and upgrade tests verified that caller state cannot override the signed actor. All 35 checks passed.

The revised migration applied to isolated project `amnjhasquvkascwdjkqf` as `20261211072400`. Catalog read-back showed that the old RPC was removed, the new RPC grants execution to `service_role` and denies `anon` and `authenticated`, and the writer role has neither login nor RLS bypass. Existing data counts remained 68 drafts and 37 prescriptions. The private key table contains zero rows at the provisioning handoff. Isolated writes through the prior Edge bundle are paused by the cutover until provisioning and the signed-writer deployment are complete. Candidate HTTP verification remains pending.

## Isolated signed-writer endpoint verification, 11 December 2026

The isolated database has one format-valid singleton key row. Migration `20261211072400` and the writer RPC are present. The public and patient roles lack execute access. The current baseline `v1` version 10 source, hash and JWT setting were captured before deployment and verified unchanged afterward. The `kan7-v8-recovery` copy retains the same baseline hash. The signed-writer candidate is active at `/functions/v1/kan7-signed-writer` version 1 with gateway JWT verification enabled. Its deployment sets the handler's function slug to match the experimental route.

| Layer | Observed result |
| --- | --- |
| Hosted HTTP gateway | Missing bearer returned 401, malformed bearer returned 401, and a denied-origin preflight returned 403. |
| Hosted database signature verifier | In a database session using the transport role, the wrapper rejected an altered actor, an altered image proof, an incorrect signature, an expired assertion, and a validly signed cross-patient create. The assertion key and signatures remained in the database. |
| Hosted database transaction fixture | A signed synthetic create, edit, review and confirmation passed. Repeated create and confirmation returned identical results and exactly one prescription was present before rollback. Confirmation used synthetic Storage metadata. The fixture account, draft and metadata were verified absent after rollback. The first attempt reached replay and then failed on an ambiguous column in the fixture's final assertion. The corrected fixture passed. |
| Authenticated hosted HTTP | Pending. Two confirmed synthetic logins were unavailable and the isolated Auth endpoint requires email confirmation. No account sign-ups or Auth configuration changes were made. A valid JWT through Edge, Edge-to-database key consistency, actual Storage bytes and image decoding, cross-patient HTTP access, concurrent confirmation, and HTTP replay still require the authenticated run. |

Use `node tests/prescription-integration.mjs --isolated-kan7 --isolated-writer --phase1` with the two existing isolated test accounts and the isolated publishable key in the local environment. The targeted chunked-upload and natural-expiry runner accepts `--isolated-writer` with `--isolated-kan7`.

## Eight follow-up review comments, 11 December 2026

The eight items below come from the supplied PR conversation export. The GitHub connector could not verify live thread status. Repeated isolated probes returned 401 for missing and malformed JWTs and 403 for a denied preflight. The hosted database confirmation and replay fixture passed again and rolled back. Earlier authenticated immutability, cross-patient and token-expiry results remain evidence for the pre-writer baseline. The signed-writer authenticated HTTP run and Desktop Vault run need two confirmed isolated synthetic accounts.

### Experimental endpoint routing follow-up

The authenticated run against `kan7-signed-writer` version 1 recorded Auth HTTP 200 followed by draft creation HTTP 404. Isolated function-edge logs confirmed the failed route without exposing identifiers. Credential-free preflight requests to both the harness URL and the URL with an extra `/v1` returned HTTP 404 with `Route not found`. The deployed handler normalized the full gateway path but missed the runtime path starting with `/kan7-signed-writer/`. The harness URL remains `/functions/v1/kan7-signed-writer/patients/{id}/drafts`.

The route regression exercises both full gateway and runtime paths and rejects a duplicate API prefix. All 36 local checks passed. Only the isolated experimental function was redeployed. Version 2 returned 204 for an allowed-origin preflight on the harness URL, 404 for the extra-prefix variant, and 401 for a tokenless POST. Live `v1` remains version 10 and its recovery bundle is unchanged. The authenticated version 2 rerun is pending because the masked synthetic logins were only present in the previous child process. Oversized upload, cross-patient denial, confirmation, replay and concurrency remain unverified over authenticated HTTP on version 2.

### Authenticated version 2 draft-create failure

The 09:42 UTC run reached the corrected route. Sanitized logs show three calls to Auth `/user` returning 200, three writer RPC calls returning 403, and three Edge draft-create responses returning 502. PostgreSQL recorded `PT403` at line 25 of the deployed verifier, the HMAC comparison branch. This rules out the format and assertion-time branches for those failures. The logs do not disclose the running Edge secret or the serialized RPC parameters, so they cannot establish which input differed.

A minimal no-write hosted verifier probe accepted an assertion signed with the stored database key and reached operation dispatch. Changing one signature character triggered `PT403`. The local regression now runs the actual Edge WebCrypto signer against PostgreSQL on both migration paths. Matching fixture keys returned 201. Different format-valid keys reproduced 502 and created no replay record. All 36 local checks passed. The next step is an authorized comparison of the deployed experimental secret with the database provisioning source, then the authenticated rerun. No application deployment, database migration or key was changed in this investigation.

The deployed signer serializes the assertion once and sends that exact UTF-8 text as `p_request`. PostgreSQL applies HMAC to the received text before parsing it as JSON. The signer and verifier both decode the 64-character hexadecimal key to raw bytes. The local helper's `--compare-edge` mode gets the Management API SHA-256 digest of the configured secret text, compares it to the digest of the private database row in a read-only transaction, and reports only match or mismatch. Local fixtures passed for match, mismatch and denied metadata access. The actual isolated comparison still requires a Management API token with Edge secret read access and a verified TLS database connection. No live key comparison result or new authenticated suite result was recorded.

The isolated operator subsequently reported a confirmed mismatch. A coordinated rotation helper is prepared for `amnjhasquvkascwdjkqf`. It generates one key, retains a Windows user-encrypted local recovery copy, and checks both stores before allowing the authenticated rerun. The isolated rotation and hosted suite remain pending local credential entry. The original `v1` and recovery deployments were preserved.

### Signed-writer review handoff

The isolated operator verified the coordinated key rotation. The 11 December 2026 sanitized hosted report for `kan7-signed-writer` on `amnjhasquvkascwdjkqf` records passing authenticated confirmation, concurrent same-key draft create, transport-loss replay, one prescription with unchanged medicines, cross-patient denial, refreshed self-access, 5 MiB boundary checks, image validation, direct RPC denial, and stale Storage write rejection with unchanged bytes. The issued JWT returned 401 immediately after sign-out in this run. Genuine natural expiry was skipped because the test JWT lifetime exceeded the suite's short wait and no expired token was supplied. Earlier natural-expiry evidence applies to the baseline. All 36 local regression tests passed.

The transport role previously had direct KAN-7 table grants and accepted an actor supplied as an RPC argument. The candidate grants the transport role access to the writer wrapper and removes its direct KAN-7 table grants. The wrapper verifies a short-lived HMAC over the exact Edge assertion before using the actor and image proof. A no-login writer without RLS bypass performs the write with limited grants. The design trusts Edge to verify the Supabase session and decode the image, and PostgreSQL compares the asserted proof with locked Storage metadata. PostgreSQL independently verifies the assertion's integrity and origin within the shared-key trust boundary.

Before production approval, name the operator responsible for environment-specific key custody, coordinating write pauses, rotating both stores, and rehearsing rollback with the saved Edge bundle and database definitions and grants. Confirm the authorized cleanup operator, eligible records, disposition and audit trail. Approve the retry window and legacy response retention and migration rules. M1-01/M1-02 own the genuine Flutter OTP session handoff. The release owner must verify production JWT, CORS and private Storage configuration and coordinate migration and Edge deployment with authenticated smoke tests. KAN-7 remains self-only.

**Proposed PR #7 changes**

- `docs/kan-7/acceptance-report.md` — isolated evidence and release gates.
- `docs/kan-7/auth-integration-proposal.md` — production session contract and ownership.
- `docs/kan-7/implementation.md` — self-only scope and AC7 handoff.
- `docs/kan-7/writer-hardening-proposal.md` — writer design and trust assumptions.
- `supabase/functions/v1/handler.ts` — signed writes and Edge route normalization.
- `supabase/functions/v1/index.ts` — writer secret binding.
- `supabase/migrations/20261210132551_kan7_restricted_writer.sql` — writer role, authorization wrapper and direct-grant changes. The isolated migration was recorded as `20261211072400`. Reconcile migration history for any environment that already applied it before running the proposed file.
- `tests/prescription-api.test.mjs` — Edge, route and Vault checks.
- `tests/prescription-sql.test.mjs` — writer authorization, rollback and retry checks.
- `tests/prescription-evidence.mjs` — sanitized route and error reporting.

**Isolated experiment and verification files**

- `docs/kan-7/kan-7.postman_collection.json` — Vault-backed collection targeting the experimental endpoint through an allowlisted slug.
- `docs/kan-7/kan-7.postman_environment.json` — blank isolated environment template.
- `docs/kan-7/postman-guide.md` — isolated Desktop and runner steps.
- `tests/prescription-integration.mjs` — isolated signed-writer suite.
- `tests/prescription-targeted-hosted.mjs` — separate chunked upload and natural-expiry probe.
- `tests/run-prescription-integration.ps1` — masked isolated test runner.
- `tests/provision-isolated-kan7-writer-key.cjs` — isolated provisioning and digest comparison.
- `tests/rotate-isolated-kan7-writer-key.ps1` — isolated rotation and encrypted recovery helper.
- `supabase/.temp/cli-latest` and `supabase/.temp/linked-project.json` — local CLI state, exclude from PR #7.

| Review location and request | Evidence and remaining work |
| --- | --- |
| Self-only migration, coordinated cutover | Keep confirmation traffic paused while switching the migration and matching Edge bundle. The isolated candidate is active separately, the v1 recovery bundle is preserved, and production approval requires a rehearsed cutover and hosted smoke tests. |
| Implementation, OTP handoff and writer decisions | The signed writer restricts the transport role to the RPC, verifies the Edge actor and image proof, and uses a no-login writer subject to RLS. Hosted SQL rejected tampering and cross-patient writes. M1-01/M1-02 own the live OTP-to-session handoff. Ramesh still owns the cleanup decision. |
| Acceptance, AC7 and production configuration | KAN-7 is self-patient only. Delegated grant authorization and private image revocation remain with M1-09 / KAN-13. Production Edge JWT verification, the exact CORS allowlist, and the private bucket configuration need authorized read-back and smoke tests before enablement. |
| Storage denial migration, end-user immutability | The authenticated isolated baseline at `01492e1` denied both stale Storage writes and confirmed matching image bytes after each. Repeat on the signed writer using real Storage bytes. |
| Authentication proposal, demo authentication | Production must issue genuine Supabase sessions and derive identity from the verified Auth UUID. M1-01/M1-02 own OTP changes and their production test. |
| Integration suite, genuine expiry and cross-patient denial | The isolated baseline exercised refresh, sign-out and cross-patient rejection. The later targeted run at `a47aa98` confirmed a previously valid bearer returned 401 after natural expiry. Repeat the authenticated workflow, image validation, retry and concurrency checks on the signed writer. |
| Review follow-up migration, retention | Ramesh needs to approve the retry lifetime, handling and migration of legacy cached responses, evidence-retention rules, and the authorized operator, eligible records, disposition and audit trail for cleanup. Keep reference-only confirmation results for new writes and preserve legacy data pending that decision. |
| Postman collection, Desktop Local Vault | The blank export points at the isolated experimental endpoint, and automated checks verify Vault-backed credentials and deny other targets. Desktop evidence still needs two sign-ins and the protected owner/cross-patient checks. Keep only sanitized statuses and assertions. |

### Closure and release gates

The December 10 authenticated evidence answers the confirmed-image immutability comment for the self-only baseline. It is ready for reviewer resolution on that scope. Keep the other combined comments open for their remaining release checks, owner handoffs, or policy decisions.

The baseline forward migrations and matching Edge version 7 were verified together in isolation. For a production cutover, pause confirmations and writes affected by the RPC change, capture the previous Edge bundle and database definitions and grants, apply the migration and matching Edge release together, then verify the gateway JWT setting, exact production CORS allowlist and preflights, and the private Storage bucket's 5 MiB cap and JPEG, PNG and WebP allowlist. Run authenticated create, upload, review, confirmation, replay and cross-patient denial before reopening traffic. Use the captured bundle and database definitions for recovery if a gate fails.

Ramesh's policy decisions:

- What retry lifetime should clients be able to rely on for confirmation, and what response should they receive after it expires?
- May legacy cached clinical responses be migrated to prescription references? Which records must be retained as written, and what audit evidence is required before migration?
- Who may authorize and perform confirmed-image cleanup, which records are eligible, and what disposition and audit trail are required for the image and linked records?

## Isolated hosted run · 10 December 2026

After the isolated rollout of candidate `75abcc7`, the authenticated Phase 1 run passed the direct Storage and confirmation byte-boundary checks, cross-patient denial, and lost-response replay against the real confirmation route. The three platform fixtures all passed separately. The Phase 1 run stopped when Storage returned HTTP 500 on a stale upsert against a confirmed object. The isolated PostgreSQL log recorded the confirmed-image immutability guard's denial. The original harness stopped before downloading and comparing the bytes and before testing refreshed, expired, or revoked sessions.

The isolated project applied only `20261210101924_kan7_storage_denial_status.sql`. Comparing the previous hosted function body to the replacement confirmed that the confirmed-image branch changed from `PT409` to `42501`, with its conditions and locking intact. The trigger remains enabled. On the known 72-byte synthetic PNG from the earlier run, a privileged Storage probe received HTTP 400 with the Storage error class `Unauthorized` for both POST and PUT. A fresh download after each attempt matched the original SHA-256. The revised harness compares bytes after each stale mutation attempt and still fails on an unexpected status. The combined local suite passed all 33 tests. An end-user bearer rerun and its session checks are separate from this privileged Storage probe.
