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
