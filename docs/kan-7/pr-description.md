# KAN-7 V3 prescription core and secure upload lifecycle

Designated reviewer **rameshn3**.

## Summary

- Stage private images with byte, size and MIME validation.
- Edit and review versioned drafts, then save prescriptions and medicine rows atomically.
- Replay idempotent create/confirm requests and deny cross-patient access.
- Exercise confirmation replay after discarding the first HTTP response body and support exact-origin browser preflight.
- Include OpenAPI, importable Postman assets, synthetic files and a manual demonstration.

## Verification

All 21 mocked tests passed. Isolated Edge Function version 5 returned 204 for an allowlisted PUT preflight, 403 for an unapproved origin, and 401 for a tokenless PUT. The isolated rollback-only fixture confirmed that a simulated revocation hid a synthetic prescription and its medicine rows. The prior authenticated baseline passed 21 checks. Other historical runs captured HTTP 413 and all three image formats, an oversized transport timeout, and a second-account authentication failure. See the [acceptance report](acceptance-report.md) and [Postman guide](postman-guide.md) for current evidence and remaining checks.

## Dependencies before final integration

M1-01 and M1-02 own the OTP-to-session handoff. M1-09 owns the AC7 grant/revocation contract. The isolated SQL fixture covers read denial only. M1-05 owns independent duplicate detection. AC8 needs actual Android, iOS and browser upload evidence. See the [authentication proposal](auth-integration-proposal.md).

Newman executed both isolated Postman CORS requests and passed all five assertions. The authenticated Node suite passed 23 of 24 checks. The oversized upload timed out before a response. The database showed no stored object or confirmed prescription for the failed attempt. A targeted authenticated retry returned HTTP 413, corroborated by function and gateway logs, with an open draft, no stored image and no confirmed prescription. The authenticated Postman run received all 27 expected HTTP statuses. One fixture assertion failed and the collection now submits the two medicines it expects to read back. Actual Flutter OTP, the M1-09 grant and revocation contract, and platform-specific AC8 evidence remain open.

Targeted authenticated read-back of the corrected Postman fixture is pending.
