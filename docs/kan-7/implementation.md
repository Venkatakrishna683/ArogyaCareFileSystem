# KAN-7 V3 implementation and verification

## Scope and integration contract

KAN-7 release scope is the self-patient prescription lifecycle. The patient and uploader must both match the authenticated Supabase user. Delegated uploads, grant-based access and post-revocation image access belong to AC7 under [M1-09 / KAN-13](https://arogyafilesystem.atlassian.net/browse/KAN-13) and remain incomplete. Production clients need an access token from a genuine Supabase Auth session. M1-01/M1-02 own the Flutter phone OTP implementation and session handoff.

KAN-7 runs on Supabase Auth, an Edge Function and PostgreSQL with a private Storage bucket. The deployed Edge Function slug is `v1`. Clients use `/functions/v1/v1/...`, a public project API key and an authenticated Supabase access token. The verified isolated deployment uses two preconfirmed synthetic users and password sign-in. The access token yields the canonical `auth.users.id` UUID. The current API supports self-uploads only, with separate patient and uploader columns that both reference Auth. No application profile, role selected in the UI, or caller-supplied identity can grant access.

The feature branch includes recovered official main `91043af9c1266ce4f828730218cd0b42b0628841`, whose tree matches the pre-incident baseline. M1-01's `getMe` and `updatePreferences` validate the token over Auth and use a `public.users` profile keyed by the Auth ID as text. KAN-7 uses the underlying Auth UUID and has no FK to that profile table. The profile DDL and KAN-7 migrations name distinct tables. This is a source-level compatibility check, not a replay of the merged migration chain. The isolated project does not have the M1-01 profile/OTP tables installed.

Merged Flutter auth still uses its previous MSG91 and profiles flow. The merged demo OTP endpoint does not establish a Supabase Auth session and depends on demo OTP storage absent from the merged migration. The checked-in M1-01 profile migration grants anon and authenticated CRUD and does not enable RLS in that migration. Treat role/approval values as untrusted until their owner publishes server-controlled grants with RLS, a session-producing OTP flow, and revocation semantics. KAN-7 does not consume those fields. The Flutter profile session_revoked_at update is separate from Supabase Auth session revocation. No merged patient-grant schema connects that update to prescription confirmation or Storage reads. KAN-5 remains the integration dependency for real OTP and session issuance.

## Data and security

- `auth.users` owns stable UUID identities. `prescription_drafts` holds the requested patient, uploader, draft version, reviewed version, clinical details and ordered medicine inputs. The reserved immutable object path derives from uploader and draft UUIDs.
- `prescriptions.draft_id` is unique. `prescription_medicines.prescription_id` references the confirmed record, with cascading deletion and unique position per prescription. Unknown clinical values are explicit nulls. Confirmation locks the draft and commits record and medicine rows together.
- `prescription_request_results` keys successful responses by actor, operation and idempotency key. A repeated logical request returns its saved outcome. A key reused with a different payload is rejected. The table and write RPCs are service-only.
- The private `prescription-images-v1` bucket uses scoped owner Storage RLS. Supabase documents hosted AES-256 encryption at rest and TLS in transit. No public URLs are returned. Downloads use the authenticated object endpoint and a patient JWT.
- PUT validates actual bytes and MIME with a 5 MiB cap, 4096-pixel dimension caps and an 8-megapixel limit. An oversized request received by the handler returns HTTP 413. Other invalid images return HTTP 422. Confirmation validates the stored bytes again, including legacy direct uploads. The 5 MiB + 1 byte fixture previously outlasted a 10-second client deadline. The test now allows 75 seconds only for this fixture.
- If upload failed before an object was committed, retry on the same draft. If the upload committed, re-sending identical bytes returns HTTP 200. A lost successful confirmation can be replayed with the same key and version. A corrupt object already committed through direct Storage keeps its draft unconfirmed. Start a new draft with a new key for that case. A failed or abandoned staging object stays in private draft Storage and outside the confirmed vault. There is no automatic cleanup job.
- Isolated metadata confirms the bucket is private, the two scoped Storage policies exist, RLS is enabled on the four KAN-7 tables, and authenticated users cannot read idempotency data or execute the write RPC.

## AC traceability

| AC | Evidence and status |
|---|---|
| 1 | Isolated direct Supabase Auth session with concurrent draft creation, stable IDs and private PNG/JPEG/WebP staging. Verified baseline. |
| 2 | Oversized 413; corrupt, truncated, unsupported and MIME mismatch 422; no confirmed row. Mocked unauthorized creation, added live unauthorized create and staging assertions. |
| 3 | Versioned draft editing and review, transactional confirmation, two ordered medicines and unknown fields read back explicitly as null. Verified isolated baseline. |
| 4 | Missing-image denial and recovery, identical upload replay, concurrent same-key confirmation, stable successful replay, changed-payload key conflict and one record. The retry test repeats the request after commit; it does not inject a network timeout. Independent image deduplication is M1-05. |
| 5 | Distinct authenticated patient receives draft 404 and Storage denial, with no prescription or medicine rows through RLS. Verified isolated baseline. |
| 6 | Truncated and MIME-mismatched objects introduced through direct Storage remain draft-only after confirmation returns 422. Verified isolated baseline. |
| 7 | Blocked pending the authoritative M1-09 grant model and revocation operations, plus M1-01 trusted identity/session contract. Self-only checks and static RLS do not prove a grant-revocation race. Final integration needs the same grant and lock ordering on confirmation/revocation and live authorization on database and image reads. |
| 8 | Shared synthetic PNG/JPEG/WebP byte fixtures verify the backend contract. Android, iOS and browser-originated end-to-end proofs remain pending. These fixtures were not captured on devices and do not verify CORS or the Flutter OTP session handoff. The handler now implements an exact-origin preflight contract. Live gateway and browser evidence for this revision is pending. |

M1-05 / KAN-9 is In Progress and owns independent duplicate image/normalized-ID detection. M1-09 / KAN-13 is To Do and owns grants and revocation. Keep the idempotency lookup ahead of any future duplicate check. Keep patient scope live on every read and check grants under transaction locks when cross-patient upload is added.

## Setup and repeatable manual Postman demonstration

1. Import [collection](kan-7.postman_collection.json) and [environment template](kan-7.postman_environment.json). Select the environment, enter the isolated project's publishable key and synthetic emails locally, and store passwords in Postman Vault as described in the [step-by-step guide](postman-guide.md). Leave shared/exported values blank. Never use a service-role key.
2. Run both sign-in requests. Run Create draft twice without changing the key and compare IDs. Requests capture the returned draft ID, path and version.
3. While the draft is open, attach `fixtures/truncated.png` as Binary under Reject truncated PNG and expect 422. Use `fixtures/valid.png` for MIME mismatch with the JPEG header and expect 422. For a size probe, generate a disposable file using `node -e "require('node:fs').writeFileSync('oversized.png',Buffer.alloc(5242881),{flag:'wx'})"`, attach it and expect 413 with a Postman timeout over 75 seconds. A transport timeout fails the check.
4. Stage `fixtures/valid.png` using PUT and expect 201. Send the same file again and expect 200. Read the draft, edit it, try confirmation before review and expect 409, then review the returned version. Confirm twice using the same key and version. Both return 200 and the collection checks the same prescription ID. The binary requests are manual because Postman imports no machine-specific file paths.
5. Download the private object as owner, then run the other patient's draft, image and prescription checks. The other patient's prescription query returns an empty array. Repeat with a fresh draft/key for each alternate format using `image/jpeg` with `fixtures/valid.jpeg` and `image/webp` with `fixtures/valid.webp`. Re-run owner sign-in to start a fresh key set.
6. API details and representative request/response bodies are in [OpenAPI](kan-7.openapi.json) and [synthetic examples](synthetic-examples.json). Clean up local temporary fixtures and clear local secrets after the demonstration.

Automated commands and the secure launcher are documented in [the test guide](../../tests/prescription-integration.md). Run Node's mocked suite and the isolated live test separately. The HTML lists checks, sanitized routes, status codes, fixture labels and transport timing. Previous verified results were 19 mocked checks and 21 live checks.

Advisor review on the isolated project found an intentional no-policy notice for the service-only request results table, four informational unindexed patient/uploader FKs, and a project-wide leaked-password protection warning. Review the two performance indexes per table based on production query patterns. Leave Auth settings and other modules to the project owner.

Sources: [KAN-7](https://arogyafilesystem.atlassian.net/browse/KAN-7), [M1-01](https://arogyafilesystem.atlassian.net/browse/KAN-5), [M1-05](https://arogyafilesystem.atlassian.net/browse/KAN-9), [M1-09](https://arogyafilesystem.atlassian.net/browse/KAN-13), [Storage access control](https://supabase.com/docs/guides/storage/security/access-control), [Auth sessions](https://supabase.com/docs/guides/auth/sessions), [Supabase encryption](https://supabase.com/security).

## December 7 regression result

- Mocked suite: 19 passed, zero failures or skips.
- Prior verified baseline: 21 live checks passed, including cross-patient reads.
- Intermediate sprint run: 19 passed, owner-side oversized PUT returned 413 in 57.45 seconds, and the second synthetic account returned HTTP 400 invalid_credentials.
- Latest sprint run: 18 passed, two failed, and two cross-patient assertions were not reached. The 5 MiB + 1 byte fixture had no client body-send milestone before the 75-second timeout. Other invalid-media, recovery, versioning, confirmation, and all three image format checks passed. The second account again returned HTTP 400 invalid_credentials.
- Archived report: kan-7-integration-5f2cb9ec-7a11-4ff7-b6fd-046337643b9d.html, in the durable sprint-evidence backup. The transport timeout and credential failure are separate. Neither counts as a passing check.

The Postman assets passed local structural checks, including all request scripts and rendered JSON bodies. Authenticated collection requests were executed by Newman using an in-memory credential adapter for the desktop Vault steps. The Node harness supplied the isolated HTTP evidence.

See the [acceptance report](acceptance-report.md) for current evidence and [authentication proposal](auth-integration-proposal.md) for the M1-01/M1-02 OTP handoff.

## Browser configuration and fresh verification

Set `KAN7_CORS_MODE=production` in production, or omit it to use the production default. Set `KAN7_ALLOWED_ORIGINS` to a comma-separated list of exact HTTPS origins. Use `KAN7_CORS_MODE=development` explicitly for local and isolated browser runs that allow a configured loopback origin. Leave the allowlist unset for an originless-only API. Empty entries, wildcard, `null`, non-origin URLs and production loopback fail configuration. A disallowed Origin-bearing request returns 403 before Auth, Storage or database calls. Preflight validates route methods and headers and returns 204 without a bearer. Business operations still require Auth. Gateway-generated responses can have different CORS headers.

The authenticated isolated run completed 23 of 24 checks on 8 December 2026. The 5,242,881-byte PUT timed out after 75,016 ms and the client did not observe body-send completion. The isolated function and gateway logs had no matching PUT or oversized-rejection marker for that draft. The database showed the draft still open with no stored object or confirmed prescription. Server receipt and HTTP 413 remain unverified for this attempt. The targeted runner now verifies Storage, prescription rows and draft status even when the upload fails.

The oversized-only authenticated retry passed against the same deployment. The 5,242,881-byte PUT returned HTTP 413 with ?Prescription image exceeds 5 MiB?. The client recorded body-send completion at 25,446 ms and completion at 26,822 ms. At 16:35:27 UTC the isolated function logged its 413 rejection and the gateway logged the PUT as 413. The Storage lookup returned HTTP 400, the prescription query returned an empty array, and an independent database check confirmed the draft remained open with neither a stored object nor a confirmed prescription. No backend change was needed to obtain this result.

## Final isolated evidence

All 24 distinct isolated live checks have passing evidence across two reports. The full authenticated run passed 23 of 24; the oversized-only retry passed the remaining check with HTTP 413, no stored object, no confirmed prescription and an open draft.

Authenticated Newman completed all 27 expected HTTP responses and passed 37 of 38 assertions on its first run. The only failure was a one-medicine fixture paired with a two-position assertion. After correcting the fixture, the focused live rerun returned 200 for ordered medicine read-back and passed 7 of 7 requests and 9 of 9 assertions. The suite used confirmed synthetic accounts and no credentials or tokens are included in the evidence.

M1-01/M1-02 must supply the actual Flutter OTP-to-Supabase session handoff. Full AC7 requires M1-09 patient grant revocation at confirmation commit and on later reads, including Storage. AC8 still needs actual Android, iOS and browser app evidence. The isolated synthetic format tests and authenticated origin-bearing upload verify the backend contract.

## Integration readiness

The latest authentication refs introduce no Git conflicts with PR #7. Successful Flutter OTP on the available source still issues no Supabase Auth session, bearer or authenticated UUID. The genuine-token contract remains unchanged. See the [auth handoff](auth-integration-proposal.md) and [AC7/AC8 evidence](acceptance-report.md).

The three platform-contract fixtures passed the isolated lifecycle. In the historical AC7 fixture, the private image URL still returned 200 after revocation. This evidence was handed off to M1-09 with the relocated criterion. See the [targeted acceptance evidence](acceptance-report.md#ac7-and-ac8-targeted-isolated-run).

## Phase 1 rollout

The Phase 1 migration preserves previously applied migrations. It adds a `NOT VALID` check on new prescription writes at 5,242,880 bytes and replaces the old confirmation functions with a private implementation reached through the service-role-only keyed RPC. Draft reads and Storage insertion require the patient and uploader to match the authenticated caller. Medicine reads inherit the parent prescription's RLS via the existing `EXISTS` policy. The service-role confirmation path checks the reviewed version and compares the downloaded strong ETag, observed byte count and detected MIME against locked Storage metadata. The Storage trigger serializes mutations with confirmation and rejects updates, deletes, moves and reinserts involving confirmed images. Cleanup of confirmed images requires a separately approved data lifecycle procedure.

For both a fresh database and an upgrade, provision the bucket, migration and Edge code together before admitting writes. The older Edge handler omits the image proof for new confirmations. During the cutover, keep confirmation traffic closed until the forward migration and candidate Edge function are both active. The bucket setting is managed through Storage rather than by changing the historical migration.

1. Inventory existing rows and objects in a read-only transaction.

   ```sql
   begin read only;
   select count(*) as oversized_prescriptions from public.prescriptions
     where image_size_bytes > 5242880;
   select count(*) filter (where case when (metadata->>'size') ~ '^[0-9]{1,20}$'
     then (metadata->>'size')::numeric > 5242880 else false end) as oversized_objects,
     count(*) filter (where coalesce(metadata->>'size', '') !~ '^[0-9]{1,20}$') as unknown_sizes
   from storage.objects where bucket_id = 'prescription-images-v1';
   commit;
   ```

2. Run `node tests/configure-prescription-bucket.mjs` to verify private status, MIME allowlist and the exact byte cap on the local stack. Add `--isolated-kan7` for the authorized isolated project. The runner reads the service-role key from `KAN7_LOCAL_SERVICE_ROLE_KEY` or `KAN7_ISOLATED_SERVICE_ROLE_KEY`, respectively. With separate approval for hosted changes, add `--apply`. The runner updates only when the settings differ and reads them back. Verify that the project-wide Storage limit permits 5,242,880 bytes.
3. Apply the forward migration, then deploy the matching Edge candidate with the intended CORS mode. Hosted migration, bucket configuration and deployment each require approval. Once legacy oversize counts are confirmed clear, validate the new check with `ALTER TABLE public.prescriptions VALIDATE CONSTRAINT prescription_image_size_5_mib` through the approved migration procedure. If legacy data exists, leave it intact and obtain an explicit disposition before remediation or validation.
4. Run the Phase 1 integration checks in the [test guide](../../tests/prescription-integration.md) and verify current ETag behavior, the exact bucket limit, end-to-end image immutability and idempotent retries before opening writes.

AC7 moved to M1-09 / KAN-13. The KAN-7 path remains self-only. Keep delegated uploads and grant-based confirmation or image access disabled until the M1-09 contract is implemented and verified.

## Review follow-up

- Staging and confirmation detect the image format from its signature, require the declared type to match, and validate and decode the detected format. The Edge reader bounds accumulated bytes and enforces a read deadline even with absent or misleading length. The near-limit discard remains separately bounded. Gateway buffering and direct Storage limits require an isolated hosted run.
- Only create and confirm support idempotency keys. After an uncertain PATCH or review response, read the draft. If the requested state is present, continue. If the old version remains current, retry with that version. If the draft changed, reconcile the edit or review against the current version. Stale requests return 409.
- The follow-up migration adds indexes on draft and prescription patient/uploader foreign keys. It validates the cap when no existing oversized row is found. If legacy rows remain, the check continues to enforce new writes. Review their disposition and run `VALIDATE CONSTRAINT prescription_image_size_5_mib` after approved remediation.
- New confirmation outcomes retain a scoped reference and their validated proof instead of duplicating the clinical response. A supplied mismatched proof conflicts, while an ordinary proof-free replay reads the self-owned prescription and medicine rows. Historical cached responses stay available for compatibility. Confirmed records are stable in the current lifecycle. Agree on replay lifetime and behavior before a later module adds edits or purges.
- The current Edge service role remains the trusted writer. The keyed entry point rejects missing actors and unexpected payloads and checks self-ownership. A dedicated database write identity and a retention or incident-recovery exception to confirmed-image immutability require reviewer agreement. The mutation guard stays in place.
