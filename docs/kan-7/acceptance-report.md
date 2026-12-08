# KAN-7 acceptance evidence

| AC | Evidence | Pending |
| --- | --- | --- |
| 1 | Prior isolated run created drafts under real Auth UUIDs and staged private images. | Fresh isolated run. |
| 2 | Mocked near-limit and streaming requests reject oversized uploads with 413 before decoding or storing. Prior isolated runs recorded both a 413 and a transport timeout. | Fresh isolated 5 MiB + 1 byte check, including absence of stored data. |
| 3 | Prior isolated run covered versioned draft review and atomic persistence of ordered medicines and nullable fields. | Fresh isolated regression. |
| 4 | Mocked authentication coverage and isolated unauthenticated HTTP 401. | Fresh live invalid-token and cross-user checks. |
| 5 | Mocked confirmation replay reuses the same write payload. The live harness discards the first HTTP response body, checks the committed row, retries, and verifies a single prescription and unchanged medicines. | Fresh isolated replay and cross-user RLS and Storage checks. |
| 6 | Prior isolated and current mocked coverage for corrupt and MIME-mismatched images. | Fresh isolated regression. |
| 7 | The isolated rollback-only SQL fixture passed for prescription and dependent medicine read denial. The temporary policy was absent after rollback. | Image access and confirmation races depend on the M1-09 grant and revocation contract. |
| 8 | Mocked exact-origin preflight, isolated gateway 204 and 403, and tokenless PUT 401. Previous isolated tests staged PNG, JPEG and WebP synthetic bytes. | An authenticated browser upload and actual browser, Android and iOS application evidence. |

## Candidate verification

The KAN-7 worktree was fast-forwarded to recovered official main at `91043af`. The candidate Edge Function was deployed only to `arogyafile-kan7-test` as `v1` version 5 with gateway JWT verification enabled. The isolated deployment used `http://127.0.0.1:4173` as its test origin. The repository entrypoint reads the allowlist from `KAN7_ALLOWED_ORIGINS`.

- The deployed gateway returned 204 for an allowlisted PUT preflight and included the exact origin and allowed headers. It returned 403 without an allow-origin header for the denied origin, and 401 for a PUT without a bearer token.
- The isolated database reports RLS enabled on all four KAN-7 tables and a private prescription image bucket with scoped read and insert policies. The authenticated role cannot read idempotency results or execute the write RPC.

See the [Postman guide](postman-guide.md) for evidence capture and the [authentication proposal](auth-integration-proposal.md) for the M1-01/M1-02 handoff.

Newman 6.2.1 executed both credential-free Postman CORS requests against isolated version 5. Both requests and all five assertions passed. The authenticated Node and Postman lifecycle require the two confirmed synthetic accounts. The secure runner has not produced a fresh authenticated report.
