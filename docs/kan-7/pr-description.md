# KAN-7 ? Prescription core and secure upload lifecycle

Designated reviewer **rameshn3**.

## Scope

- Create private patient-scoped drafts, stage validated PNG, JPEG and WebP files, edit and review versioned rows, and confirm prescriptions and medicines atomically.
- Honor Idempotency-Key on create and confirm, enforce bearer and patient scope, and allow exact-origin browser preflight.
- Publish OpenAPI, Postman, synthetic fixtures and a repeatable isolated test guide.

## Verification

21 mocked tests passed. All 24 distinct isolated live checks have passing evidence across two reports. The full authenticated run passed 23 of 24; the oversized-only retry passed the remaining check with HTTP 413, no stored object, no confirmed prescription and an open draft.

Authenticated Newman completed all 27 expected HTTP responses and passed 37 of 38 assertions on its first run. The only failure was a one-medicine fixture paired with a two-position assertion. After correcting the fixture, the focused live rerun returned 200 for ordered medicine read-back and passed 7 of 7 requests and 9 of 9 assertions. The suite used confirmed synthetic accounts and no credentials or tokens are included in the evidence.

The rollback-only AC7 fixture passed for prescription and medicine reads. See the [acceptance report](docs/kan-7/acceptance-report.md), [API contract](docs/kan-7/kan-7.openapi.json) and [Postman guide](docs/kan-7/postman-guide.md).

## Dependencies

M1-01/M1-02 must supply the actual Flutter OTP-to-Supabase session handoff. Full AC7 requires M1-09 patient grant revocation at confirmation commit and on later reads, including Storage. AC8 still needs actual Android, iOS and browser app evidence. The isolated synthetic format tests and authenticated origin-bearing upload verify the backend contract. M1-05 owns independent duplicate detection.

## Targeted AC7 and AC8 follow-up

AC7 remains open. The isolated fixture serialized both orderings around the grant row. Confirmation-first committed one prescription and two medicines, then revocation committed. Revocation-first committed first, the waiting confirmation was denied, and zero prescriptions were saved. In both runs the second backend requested the lock before the first finished and acquired it afterwards. SQL RLS returned zero prescriptions, medicines and Storage object rows to the revoked owner. Live REST returned HTTP 200 with an empty prescription array, but a previously readable private image URL still returned HTTP 200. The harness stopped at that first Storage failure. The reason for the SQL/HTTP discrepancy was not established. In a separate rollback-only check the unchanged production confirmation RPC still accepted the revoked-first draft, demonstrating the missing M1-09 grant check. No production code changed. The fixture schema, functions and restrictive policies were removed and their absence was verified.

AC8 platform-contract fixture coverage passed 3 of 3 on isolated version 5. The Android case used a camera-style JPEG with EXIF orientation, iOS used a synthetic portrait screenshot PNG, and web used a distinct landscape PNG with browser-origin preflight. Each performed private staging, versioned editing, review, confirmation and same-key replay. All returned identical record and medicine schemas, one confirmed row, and identical replay payloads. The owner read matching bytes (200); the second patient and public image route were denied (400). Web upload preflight returned 204. These are representative HTTP fixtures. Native Android and iOS application runs, and platform runs through Flutter phone OTP, remain unverified.
