# KAN-7 (M1-03) implementation and verification

KAN-7 implements the self-patient prescription lifecycle: create a draft, stage a private image, edit and review a version, confirm atomically, and read the saved prescription and ordered medicines. Same-key retries preserve the original result. Ramesh moved delegated access, grant authorization and revocation (AC7) to [M1-09 / KAN-13](https://arogyafilesystem.atlassian.net/browse/KAN-13). See the [implementation](implementation.md), [OpenAPI contract](kan-7.openapi.json) and [PR #7](https://github.com/rameshn3/ArogyaCareFileSystem/pull/7).

## API and security

The `v1` Edge Function checks the Supabase bearer and derives the actor from Auth. Draft creation and image staging return 201. Draft read, edit, review and confirmation return 200. Missing or invalid credentials return 401. Cross-patient creation returns 403, and inaccessible draft routes return 404. Confirmation rejects a stale or unreviewed draft with 409. Oversized images return 413 and malformed or mismatched images return 422.

The API, database and private Storage bucket enforce a 5,242,880-byte limit. Staging and confirmation validate JPEG, PNG and WebP. RLS scopes prescription and medicine access to the patient. Confirmation uses a restricted database write path, verifies the staged object, and commits the prescription, medicines and draft transition together. Confirmed images are guarded against replacement. Production-mode CORS rejects loopback and unsafe origins.

## Verified evidence

| Scope | Evidence |
| --- | --- |
| Automated local | The combined suite passed 33 tests. A later focused run passed seven checks, including exact chunked request framing. |
| AC1–AC2 | Authenticated isolated staging and access denials passed. The targeted upload sent 5,242,881 bytes with chunked framing and no Content-Length. It returned 413 and created neither a Storage object nor a prescription. |
| AC3–AC4 | Versioned review, atomic confirmation, ordered medicines and lost-response replay passed on the isolated project. Replay left one confirmed prescription. |
| AC5–AC6 | Cross-patient denial, private reads and malformed-image rejection passed. Stale writes were denied and confirmed-image bytes remained identical. |
| Session behavior | Refresh, cross-patient denial and refresh rejection after sign-out passed. Reuse of the issued JWT after sign-out returned 401 in that run. The separate targeted test reused a previously valid genuine bearer after natural expiry and received 401, completing the isolated check skipped in the earlier suite. |
| AC8 | The isolated Android JPEG, iOS PNG and web PNG contract fixtures passed. Actual client runs through Flutter phone OTP remain pending. |

The targeted results came from the synthetic-account run against isolated Supabase project `amnjhasquvkascwdjkqf`, using harness commit `a47aa98`. See the [acceptance report](acceptance-report.md) for earlier suite results and rollout history.

## Pending release and review checks

- Verify the actual production CORS allowlist and the M1-01/M1-02 production session handoff.
- Run the current collection through Postman Desktop Local Vault. Earlier Newman results cover the earlier collection.
- Obtain decisions on administrative cleanup authority, confirmation writer privileges, database actor binding and historical replay retention.

## Manual Postman screenshot placeholders

Follow the [Postman guide](postman-guide.md). Capture request names, HTTP statuses and sanitized Test Results.

- [Insert owner and second synthetic user sign-in results, both HTTP 200.]
- [Insert draft creation HTTP 201, owner read HTTP 200 and second-user draft read HTTP 404.]
- [Insert confirmation and same-key replay, both HTTP 200, if captured.]
