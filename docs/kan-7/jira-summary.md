# KAN-7 status update for review

V3 supports self-upload using Supabase Auth UUIDs, private Storage, validated PNG/JPEG/WebP bytes, versioned draft review, atomic confirmation, and idempotent retry. The oversized fixture now returns HTTP 413 in the isolated project. Postman, OpenAPI, synthetic fixtures, and manual run steps are prepared.

The isolated rollback-only AC7 fixture passed for prescription and medicine read denial. Full AC7 remains blocked on trusted patient grants and revocation. AC8 has backend fixture coverage and still needs Android, iOS, and web client evidence. The merged M1-01 Supabase implementation needs a verified OTP-to-session flow before client integration. M1-05 owns separate duplicate-prescription detection.

19 mocked tests passed. The prior 21-check live baseline passed. The latest sprint regression passed 18 checks but remains incomplete because of the oversized-request transport timeout and the rejected second synthetic test account. A separate sprint run verified HTTP 413. Attach the archived HTML evidence before posting. Keep KAN-7 open until the outstanding criteria have evidence.
