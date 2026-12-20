# KAN-10 OCR provider configuration

| Variable | Behavior |
|---|---|
| `KAN10_OCR_PROVIDER` | Unset, empty, or `fixture` uses the existing fixture provider. Set exactly `google-vision` to opt in. Other values reject configuration. |

The worker calls `selectOcrProvider` before claiming a job. Explicit Vision selection requires both an injected HTTP transport and a callback that supplies a short-lived Google OAuth access token. Missing dependencies reject configuration. Invalid token output fails before transport. No credential environment variable, key file, or default credential discovery is used by this adapter. The current scheduled or hosted worker is outside this change. The fixture runner continues to use its existing fixture registry.

The adapter sends a bounded inline image to the fixed Vision v1 endpoint with `DOCUMENT_TEXT_DETECTION` and refuses redirects. It keeps image bytes, credentials, and raw responses out of logs and persistence. The only returned text is bounded evidence on candidate fields. The shared OCR deadline cancels the request. HTTP timeouts, rate limits, and transient failures return retryable safe codes. Terminal upstream errors, invalid output, unsupported language, and unreadable images keep manual entry available.

Vision is a text recognizer. This adapter extracts only explicitly labeled fields on the same OCR line, separated by vertical bars when multiple fields occur. It recognizes the configured English, Telugu, Hindi, and Kannada medicine, dose, and duration labels. It preserves spelling and printed dose text and converts only unambiguous explicit positive day counts. Structured Vision words must reproduce the printed line with at least 0.9 confidence on every word for a non-null value. Mixed or undetected languages, uncertain text, and conflicting labels preserve evidence with null values. Unstructured results require manual entry. The confidence threshold and supported layouts need validation before live use.

Before enabling Vision in staging, agree on approved project and region, token acquisition, quota and privacy policy, job-scoped image access, and representative synthetic image quality gates. Run CI with fixture mode and mocked transport only.

## Running a single job on a trusted server

The host passes the server environment flag into `runOcrOnce` from
`supabase/workers/ocr-worker.ts`. Use a dedicated connection already running as
`kan10_worker`. Never take these options from an HTTP request or a job payload.
The compatibility entry point `runFixtureOcrOnce` always uses fixtures.

```ts
const flag = Deno.env.get("KAN10_OCR_PROVIDER");
await runOcrOnce(db, {
  env: { KAN10_OCR_PROVIDER: flag },
  fixture: new FixtureProvider(fixtures),
  ...(flag === "google-vision" && {
    vision: { transport: fetch, accessToken: getShortLivedVisionToken },
    storage: {
      origin: trustedSupabaseOrigin,
      signedUrl: issueDownloadForLease,
    },
  }),
});
```

The two callbacks are host dependencies. No scheduler, signing service or
cloud identity is provisioned here. Use an approved server workload identity
for `getShortLivedVisionToken(signal)`. Return a fresh OAuth access token and
honor cancellation. Keep keys, signed URLs, headers, image bytes and extracted
text out of telemetry, including HTTP tracing. Do not expose these dependencies
to clients or put a Supabase service key on the OCR worker.

### Private image access

Implement `issueDownloadForLease({ jobId, leaseFence }, signal)` on a trusted
server boundary. Authenticate the worker. Resolve the path independently from
the active, unexpired processing lease. Reject superseded generations, changed
draft versions, confirmed drafts, mismatched owner/uploader, or changed object
proof. Issue a short-lived read-only Supabase signed URL for just that object
in `prescription-images-v1`, expiring within the remaining lease lifetime.
Never accept an arbitrary bucket or path. Do not grant the worker direct
access to Storage tables or the private job table.

Set the origin to the exact HTTPS project origin without a trailing slash.
The worker checks the signed path and blocks redirects. It limits the streamed
download to the claimed size (maximum 5 MiB), verifies MIME and SHA-256, then
invokes Vision. Downloads and provider calls each have a 10-second deadline.
SQL remains authoritative for fencing and retries. TIMEOUT and PROVIDER_ERROR
allow three total attempts. After exhaustion, a new retry request is allowed.
Terminal provider failures persist as PROVIDER_REJECTED and require manual
entry immediately. GET exposes PROVIDER_ERROR with canRetry=false for these
failures, preserving the public error enum. Replaying the same request key returns the original job.

### Local checks

Run `node --test tests/ocr-worker.test.mjs tests/ocr-google-vision.test.mjs`
without cloud credentials. The SQL suite also exercises both providers with
signed HTTP requests and mocked network traffic. It needs the existing SQL
test dependencies and the M1-05 synthetic Auth prerequisite. For isolated
staging, verify the issuer, restricted role, approved Google project, privacy
settings and real token source first. Use synthetic images only.
