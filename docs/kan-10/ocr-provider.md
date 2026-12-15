# KAN-10 OCR provider configuration

| Variable | Behavior |
|---|---|
| `KAN10_OCR_PROVIDER` | Unset, empty, or `fixture` uses the existing fixture provider. Set exactly `google-vision` to opt in. Other values reject configuration. |

Pass the value of the variable, the existing fixture adapter, and the optional Vision dependencies to `selectOcrProvider`. Explicit Vision selection requires both an injected HTTP transport and a callback that supplies a short-lived Google OAuth access token. Missing dependencies reject configuration. Invalid token output fails before transport. No credential environment variable, key file, or default credential discovery is used by this adapter. The current scheduled or hosted worker is outside this change. The fixture runner continues to use its existing fixture registry.

The adapter sends a bounded inline image to the fixed Vision v1 endpoint with `DOCUMENT_TEXT_DETECTION` and refuses redirects. It keeps image bytes, credentials, and raw responses out of logs and persistence. The only returned text is bounded evidence on candidate fields. The shared OCR deadline cancels the request. HTTP timeouts, rate limits, and transient failures return retryable safe codes. Terminal upstream errors, invalid output, unsupported language, and unreadable images keep manual entry available.

Vision is a text recognizer. This adapter extracts only explicitly labeled fields on the same OCR line, separated by vertical bars when multiple fields occur. It recognizes the configured English, Telugu, Hindi, and Kannada medicine, dose, and duration labels. It preserves spelling and printed dose text and converts only unambiguous explicit positive day counts. Structured Vision words must reproduce the printed line with at least 0.9 confidence on every word for a non-null value. Mixed or undetected languages, uncertain text, and conflicting labels preserve evidence with null values. Unstructured results require manual entry. The confidence threshold and supported layouts need validation before live use.

Before enabling Vision in a worker, agree on approved project and region, token acquisition, quota and privacy policy, job-scoped image access, and representative synthetic image quality gates. Run CI with fixture mode and mocked transport only.
