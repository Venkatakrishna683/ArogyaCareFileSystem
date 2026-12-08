# KAN-7 acceptance evidence

| AC | Evidence | Pending |
| --- | --- | --- |
| 1 | Prior isolated run created drafts under real Auth UUIDs and staged private images. | Authenticated isolated run passed. |
| 2 | Mocked near-limit and streaming requests reject oversized uploads with 413 before decoding or storing. Prior isolated runs recorded both a 413 and a transport timeout. | Targeted isolated retry passed with HTTP 413 and no stored or confirmed data. |
| 3 | Prior isolated run covered versioned draft review and atomic persistence of ordered medicines and nullable fields. | Authenticated isolated run passed. |
| 4 | Mocked authentication coverage and isolated unauthenticated HTTP 401. | Authenticated isolated run passed invalid-token and cross-user checks. |
| 5 | Mocked confirmation replay reuses the same write payload. The live harness discards the first HTTP response body, checks the committed row, retries, and verifies a single prescription and unchanged medicines. | Authenticated isolated run passed replay and cross-user RLS and Storage checks. |
| 6 | Prior isolated and current mocked coverage for corrupt and MIME-mismatched images. | Fresh isolated regression. |
| 7 | The isolated rollback-only SQL fixture passed for prescription and dependent medicine read denial. The temporary policy was absent after rollback. | Image access and confirmation races depend on the M1-09 grant and revocation contract. |
| 8 | Mocked exact-origin preflight, isolated gateway 204 and 403, and tokenless PUT 401. Previous isolated tests staged PNG, JPEG and WebP synthetic bytes. | An authenticated browser upload and actual browser, Android and iOS application evidence. |

## Candidate verification

The KAN-7 worktree was fast-forwarded to recovered official main at `91043af`. The candidate Edge Function was deployed only to `arogyafile-kan7-test` as `v1` version 5 with gateway JWT verification enabled. The isolated deployment used `http://127.0.0.1:4173` as its test origin. The repository entrypoint reads the allowlist from `KAN7_ALLOWED_ORIGINS`.

- The deployed gateway returned 204 for an allowlisted PUT preflight and included the exact origin and allowed headers. It returned 403 without an allow-origin header for the denied origin, and 401 for a PUT without a bearer token.
- The isolated database reports RLS enabled on all four KAN-7 tables and a private prescription image bucket with scoped read and insert policies. The authenticated role cannot read idempotency results or execute the write RPC.

See the [Postman guide](postman-guide.md) for evidence capture and the [authentication proposal](auth-integration-proposal.md) for the M1-01/M1-02 handoff.

Newman 6.2.1 executed both credential-free Postman CORS requests against isolated version 5. Both requests and all five assertions passed.

The authenticated isolated run completed 23 of 24 checks on 8 December 2026. The 5,242,881-byte PUT timed out after 75,016 ms and the client did not observe body-send completion. The isolated function and gateway logs had no matching PUT or oversized-rejection marker for that draft. The database showed the draft still open with no stored object or confirmed prescription. Server receipt and HTTP 413 remain unverified for this attempt.

The oversized-only authenticated retry passed against the same deployment. The 5,242,881-byte PUT returned HTTP 413 with ?Prescription image exceeds 5 MiB?. The client recorded body-send completion at 25,446 ms and completion at 26,822 ms. At 16:35:27 UTC the isolated function logged its 413 rejection and the gateway logged the PUT as 413. The Storage lookup returned HTTP 400, the prescription query returned an empty array, and an independent database check confirmed the draft remained open with neither a stored object nor a confirmed prescription. No backend change was needed to obtain this result.

The authenticated Newman run on 8 December 2026 used both confirmed synthetic users. All 27 requests completed with their expected HTTP statuses and 37 of 38 assertions passed. Response evidence includes Auth 200 for both users, oversized PUT 413, corrupt and MIME-mismatched PUTs 422, successful stage 201, confirmation and replay 200, missing and invalid bearer 401, second-user create 403 and draft or staging 404, and preflight 204/403. The failing medicine-order assertion expected positions 1 and 2, but the edit fixture submitted one medicine and the isolated database confirmed position 1 only. The collection now submits two synthetic medicines.

Targeted authenticated read-back of the corrected Postman fixture is pending.
