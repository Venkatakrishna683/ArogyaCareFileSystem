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

Newman executed both isolated Postman CORS requests and passed all five assertions. Fresh authenticated Node and Postman lifecycle evidence is pending the confirmed synthetic-account run.
