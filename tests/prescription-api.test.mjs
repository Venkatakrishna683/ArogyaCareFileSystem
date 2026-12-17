// Local synthetic HTTP fixtures. Run with Node 24 or later:
// node --test tests/prescription-api.test.mjs
import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import test from "node:test";
import { pngAtSize } from "./prescription-image-fixture.mjs";
import { dropConfirmationResponse } from "./prescription-dropped-response.mjs";
import { evidenceError, evidenceRoute } from "./prescription-evidence.mjs";
import { readFile } from "node:fs/promises";
import { createHandler } from "../supabase/functions/v1/handler.ts";
import { maxImageBytes, validateImage } from "../supabase/functions/v1/image-validation.ts";

const userId = "cc000000-0000-4000-8000-000000000001";
const otherUserId = "cc000000-0000-4000-8000-000000000002";
const draftId = "dd000000-0000-4000-8000-000000000001";
const token = "synthetic-user-token";
const writerKey = "ab".repeat(32);
const draft = {
  id: draftId,
  patient_id: userId,
  uploader_id: userId,
  image_path: userId + "/" + draftId,
  status: "draft",
};

function fakeService(replies = [], decode, allowedOrigins, corsMode, signingKey = writerKey) {
  const calls = [];
  const handler = createHandler({
    url: "https://fixture.invalid",
    anonKey: "synthetic-public-key",
    serviceKey: "synthetic-server-key",
    writerKey: signingKey,
    allowedOrigins,
    corsMode,
  }, async (url, options) => {
    calls.push({ path: new URL(url).pathname, url, ...options });
    assert.ok(replies.length, "Unexpected upstream call");
    const [data, status] = replies.shift();
    return Response.json(data, { status });
  }, decode);
  return { handler, calls };
}

function signedWrite(body) {
  const { p_request, p_signature } = JSON.parse(body);
  assert.equal(p_signature, createHmac("sha256", Buffer.from(writerKey, "hex")).update(p_request).digest("hex"));
  const { issued_at, aud, ...write } = JSON.parse(p_request);
  assert.equal(aud, "kan7-write-v1");
  assert.ok(Math.abs(Math.floor(Date.now() / 1000) - issued_at) <= 2);
  return write;
}

function request(path, method, { body, auth = token, key } = {}) {
  return new Request("https://fixture.invalid" + path, {
    method,
    headers: { ...(auth ? { Authorization: "Bearer " + auth } : {}),
      ...(key ? { "Idempotency-Key": key } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
}

const user = { id: userId, role: "authenticated", is_anonymous: false };
const createPath = "/v1/patients/" + userId + "/drafts";

test("routes experimental draft creation at the gateway and hosted runtime paths", async () => {
  const slug = "kan7-signed-writer";
  const origin = "https://kan7.example.test";
  const handler = createHandler({ functionSlug: slug, allowedOrigins: origin }, async () => {
    assert.fail("Preflight must not call Auth or PostgreSQL");
  });
  const preflight = (path) => handler(new Request("https://fixture.invalid" + path, {
    method: "OPTIONS",
    headers: { Origin: origin, "Access-Control-Request-Method": "POST" },
  }));
  const draftPath = createPath.slice("/v1".length);
  assert.equal((await preflight("/functions/v1/" + slug + draftPath)).status, 204);
  assert.equal((await preflight("/" + slug + draftPath)).status, 204);
  assert.equal((await preflight("/functions/v1/" + slug + "/v1" + draftPath)).status, 404);
  assert.equal((await preflight("/" + slug + "/v1" + draftPath)).status, 404);
});

test("allows configured browser preflight without relaxing authorization", async () => {
  const origin = "https://kan7.example.test";
  const { handler, calls } = fakeService([], undefined, origin);
  const url = "https://fixture.invalid" + createPath;
  const preflight = (site, headers = "authorization, apikey, idempotency-key") =>
    handler(new Request(url, { method: "OPTIONS", headers: {
      Origin: site, "Access-Control-Request-Method": "POST",
      "Access-Control-Request-Headers": headers,
    } }));
  const allowed = await preflight(origin);
  assert.equal(allowed.status, 204);
  assert.equal(allowed.headers.get("Access-Control-Allow-Origin"), origin);
  assert.equal(allowed.headers.get("Access-Control-Allow-Credentials"), null);
  assert.match(allowed.headers.get("Vary"), /Access-Control-Request-Headers/i);
  for (const response of [await preflight("https://other.example.test"), await preflight(origin, "x-admin")]) {
    assert.equal(response.status, 403);
  }
  const unauthorized = await handler(new Request(url, { method: "POST", headers: { Origin: origin } }));
  assert.equal(unauthorized.status, 401);
  assert.equal(unauthorized.headers.get("Access-Control-Allow-Origin"), origin);
  assert.equal(calls.length, 0);
});

test("rejects unsafe production CORS config and blocks denied requests before upstream work", async () => {
  for (const origin of ["", "*", "null", "https://*.example.test", "https://a.example.test,",
    "https://localhost:4173", "http://127.0.0.2:4173", "https://[::1]", "https://[::ffff:7f00:1]",
    "https://0.0.0.0", "https://[::]", "http://remote.example.test", "https://a.example.test/path"]) {
    assert.throws(() => fakeService([], undefined, origin), /KAN7_ALLOWED_ORIGINS/);
  }
  assert.throws(() => fakeService([], undefined, undefined, "typo"), /KAN7_CORS_MODE/);
  const dev = "http://127.0.0.1:4173";
  const { handler, calls } = fakeService([], undefined, dev, "development");
  for (const origin of ["", "null", "https://unlisted.example.test"]) {
    const denied = await handler(new Request("https://fixture.invalid" + createPath, {
      method: "POST", headers: { Origin: origin, Authorization: "Bearer " + token },
    }));
    assert.equal(denied.status, 403);
    assert.equal(denied.headers.get("Access-Control-Allow-Origin"), null);
  }
  const allowed = await handler(new Request("https://fixture.invalid" + createPath, {
    method: "POST", headers: { Origin: dev },
  }));
  assert.equal(allowed.status, 401);
  assert.equal(allowed.headers.get("Access-Control-Allow-Origin"), dev);
  assert.equal(calls.length, 0);
});

test("CORS requires canonical ASCII HTTP origins and rejects loopback aliases in production", async () => {
  for (const origin of ["https://example.test.", "https://example.test:443", "https://bücher.example",
    "https://%65xample.test", "https://%zz.example", "https://[::ffff:127.0.0.1]",
    "https://[::ffff:7fff:ffff]", "https://127.1", "https://0x7f000001"]) {
    assert.throws(() => fakeService([], undefined, origin), /KAN7_ALLOWED_ORIGINS/);
  }
  for (const [origin, corsMode] of [["https://xn--bcher-kva.example", "production"],
    ["http://[::ffff:7f00:1]:4173", "development"]]) {
    const { handler } = fakeService([], undefined, origin, corsMode);
    const response = await handler(new Request("https://fixture.invalid" + createPath, {
      method: "OPTIONS", headers: { Origin: origin, "Access-Control-Request-Method": "POST" },
    }));
    assert.equal(response.status, 204);
    assert.equal(response.headers.get("Access-Control-Allow-Origin"), origin);
  }
});

test("Postman export template contains no credentials and auth headers use Local Vault", async () => {
  const directory = new URL("../docs/kan-7/", import.meta.url);
  const source = await readFile(new URL("kan-7.postman_collection.json", directory), "utf8");
  const environment = JSON.parse(await readFile(new URL("kan-7.postman_environment.json", directory), "utf8"));
  for (const variable of environment.values) {
    assert(!/(password|token|secret|key)/i.test(variable.key) || variable.value === "" && /^(create|confirm)_key$/.test(variable.key));
    if (variable.key === "base_url") assert.equal(variable.value, "https://amnjhasquvkascwdjkqf.supabase.co");
    else if (variable.key === "function_slug") assert.equal(variable.value, "kan7-signed-writer");
    else assert.equal(variable.value, "");
  }
  const collection = JSON.parse(source);
  const requests = collection.item.flatMap((folder) => folder.item);
  for (const item of requests) {
    for (const header of item.request.header) {
      if (header.key.toLowerCase() === "apikey") assert.equal(header.value, "{{vault:kan7-public-key}}");
      if (header.key.toLowerCase() === "authorization" && item.name !== "Reject invalid bearer") {
        assert.match(header.value, /^Bearer \{\{vault:kan7-(owner|other)-token\}\}$/);
      }
    }
  }
  assert.match(source, /await pm\.vault\.set\('kan7-owner-token'/);
  assert.match(source, /await pm\.vault\.set\('kan7-other-token'/);
  const guard = new Function("pm", collection.event.find((event) => event.listen === "prerequest").script.exec.join("\n"));
  const checkTarget = (url) => guard({
    variables: { replaceIn: (value) => value },
    request: { url },
    execution: { skipRequest: () => {} },
  });
  const target = "https://amnjhasquvkascwdjkqf.supabase.co";
  assert.doesNotThrow(() => checkTarget(target + "/functions/v1/kan7-signed-writer/drafts/test"));
  assert.throws(() => checkTarget(target + "/functions/v1/unrecognized/drafts/test"), /recognized isolated/);
  assert.throws(() => checkTarget("https://fixture.invalid/functions/v1/kan7-signed-writer/drafts/test"), /isolated KAN-7/);
});

test("confirmation retry succeeds after a client socket loses the first committed response", async () => {
  let commits = 0;
  let outcome;
  const confirm = () => {
    if (!outcome) outcome = { id: ++commits };
    return outcome;
  };
  await dropConfirmationResponse(() => { confirm(); });
  assert.deepEqual(confirm(), { id: 1 });
  assert.equal(commits, 1);
});

test("report diagnostics allowlist public errors and omit unexpected response fields", () => {
  assert.equal(evidenceError({ code: "PT409", details: "synthetic sensitive value" }), "PT409");
  assert.equal(evidenceError({ error: "Draft not found", access_token: "synthetic secret" }), "Draft not found");
  assert.equal(evidenceError({ error: "private clinical note", code: "unknown" }), "");
  assert.equal(evidenceRoute("/storage/v1/object/authenticated/sensitive-name/path?token=secret"),
    "/storage/v1/object/authenticated/{bucket}/{object}");
  assert.equal(evidenceRoute("/rest/v1/prescriptions?name=private"), "/rest/v1/prescriptions");
  assert.equal(evidenceRoute("/functions/v1/kan7-signed-writer/drafts/private/confirm"),
    "/functions/v1/kan7-signed-writer/drafts/{id}/confirm");
  assert.equal(evidenceRoute("/unrecognized/private"), "{route omitted}");
});
const readPath = "/v1/drafts/" + draftId;
const confirmPath = readPath + "/confirm";

test("staging and confirmation enforce exact byte boundaries and pass Storage proof", async () => {
  for (const size of [5242879, 5242880, 5242881]) {
    const bytes = pngAtSize(png, size);
    for (const confirm of [false, true]) {
      const paths = [];
      const oversized = size > 5242880;
      const handler = createHandler({
        url: "https://fixture.invalid", anonKey: "test", serviceKey: "test", writerKey,
      }, async (url, options) => {
        const path = new URL(url).pathname;
        paths.push(path);
        if (path === "/auth/v1/user") return Response.json(user);
        if (path === "/rest/v1/prescription_drafts") {
          return Response.json([{ ...draft, version: 1, reviewed_version: 1 }]);
        }
        if (confirm && path.startsWith("/storage/v1/object/authenticated/")) {
          return new Response(bytes, { headers: { "Content-Type": "image/png", ETag: '"fixture"' } });
        }
        assert(!oversized, "Oversized image reached a write");
        if (confirm) {
          assert.equal(path, "/rest/v1/rpc/kan7_write");
          assert.deepEqual(signedWrite(options.body).payload.image_proof,
            { etag: '"fixture"', size, mime: "image/png" });
        } else {
          assert.equal(options.body.length, size);
          assert.equal(options.headers["x-upsert"], "false");
        }
        return Response.json({});
      }, () => ({ width: 1, height: 1 }));
      const response = await handler(confirm
        ? request(confirmPath, "POST", { body: { version: 1 }, key: "test" })
        : new Request("https://fixture.invalid" + readPath + "/image", {
          method: "PUT", headers: { Authorization: "Bearer " + token, "Content-Type": "image/png" },
          body: bytes,
        }));
      assert.equal(response.status, confirm ? oversized ? 422 : 200 : oversized ? 413 : 201);
      assert.equal(paths.length, confirm ? oversized ? 3 : 4 : oversized ? 2 : 3);
    }
  }
});

test("confirmation rejects a complete image response missing a strong ETag", async () => {
  for (const etag of [null, 'W/"fixture"']) {
    let calls = 0;
    const handler = createHandler({
      url: "https://fixture.invalid", anonKey: "test", serviceKey: "test",
    }, async () => {
      calls++;
      if (calls === 1) return Response.json(user);
      if (calls === 2) return Response.json([{ ...draft, version: 1, reviewed_version: 1 }]);
      assert.equal(calls, 3);
      return new Response(png, { headers: { "Content-Type": "image/png", ...(etag ? { ETag: etag } : {}) } });
    }, () => ({ width: 1, height: 1 }));
    assert.equal((await handler(request(confirmPath, "POST", { body: { version: 1 }, key: "test" }))).status, 409);
    assert.equal(calls, 3);
  }
});

test("stored MIME mismatch stops confirmation before decoding or SQL", async () => {
  let calls = 0;
  let decoded = false;
  const handler = createHandler({
    url: "https://fixture.invalid", anonKey: "test", serviceKey: "test",
  }, async () => {
    calls++;
    if (calls === 1) return Response.json(user);
    if (calls === 2) return Response.json([{ ...draft, version: 1, reviewed_version: 1 }]);
    assert.equal(calls, 3);
    return new Response(png, { headers: { "Content-Type": "image/jpeg", ETag: '"fixture"' } });
  }, () => { decoded = true; return { width: 1, height: 1 }; });
  assert.equal((await handler(request(confirmPath, "POST", { body: { version: 1 }, key: "test" }))).status, 422);
  assert.equal(calls, 3);
  assert.equal(decoded, false);
});

test("stream byte accounting rejects an understated length beyond the cap", async () => {
  let cancelled = false;
  const body = new ReadableStream({
    start(controller) {
      controller.enqueue(new Uint8Array(maxImageBytes));
      controller.enqueue(Uint8Array.of(0));
    },
    cancel() { cancelled = true; },
  });
  const response = new Response(body, { headers: { "Content-Type": "image/png", "Content-Length": "1" } });
  await assert.rejects(validateImage(response, () => assert.fail("Oversized image must never decode")),
    /exceeds 5 MiB/);
  assert.equal(cancelled, true);
});

test("requires a bearer token before calling Supabase", async () => {
  const { handler, calls } = fakeService();
  assert.equal((await handler(request(createPath, "POST", { auth: null }))).status, 401);
  assert.equal(calls.length, 0);
});

test("rejects invalid tokens and anonymous sign-ins", async () => {
  for (const reply of [[{}, 401], [{ ...user, is_anonymous: true }, 200]]) {
    const { handler, calls } = fakeService([reply]);
    assert.equal((await handler(request(readPath, "GET"))).status, 401);
    assert.equal(calls.length, 1);
  }
});

test("rejects draft creation for another patient before writing", async () => {
  const { handler, calls } = fakeService([[user, 200]]);
  const result = await handler(request("/v1/patients/" + otherUserId + "/drafts", "POST"));
  assert.equal(result.status, 403);
  assert.equal(calls.length, 1);
});

test("a mixed-patient draft cannot trigger a confirmation download", async () => {
  const { handler, calls } = fakeService([
    [user, 200], [[{ ...draft, patient_id: otherUserId, version: 1, reviewed_version: 1 }], 200],
  ], () => { assert.fail("Image decoding was reached"); });
  assert.equal((await handler(request(confirmPath, "POST", { body: { version: 1 }, key: "denied" }))).status, 404);
  assert.equal(calls.length, 2);
});

test("creates a draft and returns the private bucket and reserved object path", async () => {
  const { handler, calls } = fakeService([[user, 200], [draft, 200]]);
  const result = await handler(request("/functions/v1" + createPath, "POST", {
    body: { uploader_id: otherUserId },
  }));
  assert.equal(result.status, 201);
  assert.deepEqual(await result.json(), { ...draft, image_bucket: "prescription-images-v1" });
  assert.equal(calls[0].path, "/auth/v1/user");
  assert.equal(calls[0].headers.Authorization, "Bearer " + token);
  assert.equal(calls[1].path, "/rest/v1/rpc/kan7_write");
  const { payload, ...write } = signedWrite(calls[1].body);
  assert.deepEqual(write, { actor: userId, operation: "create_unkeyed", key: null });
  assert.match(payload.draft_id, /^[a-f0-9-]{36}$/);
});

test("writes fail closed when the Edge signing key is unavailable", async () => {
  const { handler, calls } = fakeService([[user, 200]], undefined, undefined, undefined, "");
  assert.equal((await handler(request(createPath, "POST"))).status, 503);
  assert.equal(calls.length, 1);
});

test("reads with the caller's token and maps an invisible draft to 404", async () => {
  for (const [rows, status] of [[[draft], 200], [[], 404],
    [[{ ...draft, patient_id: otherUserId }], 404], [[{ ...draft, uploader_id: otherUserId }], 404]]) {
    const { handler, calls } = fakeService([[user, 200], [rows, 200]]);
    const result = await handler(request(readPath, "GET"));
    assert.equal(result.status, status);
    assert.equal(calls[1].headers.Authorization, "Bearer " + token);
    assert.equal(new URL(calls[1].url).searchParams.get("id"), "eq." + draftId);
  }
});

test("passes validated draft edits to one RPC and preserves null and false", async () => {
  const { handler, calls } = fakeService([[user, 200], [{ status: "active" }, 200]]);
  const result = await handler(request(readPath, "PATCH", {
    body: {
      version: 1,
      doctor_name: " Synthetic Doctor ",
      issue_date: "2024-02-29",
      medicines: [{ name: "Synthetic Medicine", morning: false }],
      uploader_id: otherUserId,
    },
  }));
  assert.equal(result.status, 200);
  assert.equal((await result.json()).status, "active");
  assert.equal(calls.length, 2);
  assert.equal(calls[1].path, "/rest/v1/rpc/kan7_write");
  assert.deepEqual(signedWrite(calls[1].body), {
    actor: userId, operation: "edit", key: null,
    payload: {
      draft_id: draftId, version: 1,
      details: { doctor_name: "Synthetic Doctor", hospital_name: null, issue_date: "2024-02-29" },
      medicines: [{
        name: "Synthetic Medicine", dose: null, duration_days: null,
        frequency: null, morning: false, afternoon: null, night: null,
      }],
    },
  });
});

test("rejects invalid dates and medicine values before writing", async () => {
  const invalidBodies = [
    { issue_date: "2023-02-29" },
    { medicines: [{ duration_days: 0 }] },
    { medicines: [{ morning: "false" }] },
  ];
  for (const body of invalidBodies) {
    const { handler, calls } = fakeService([[user, 200]]);
    assert.equal((await handler(request(readPath, "PATCH", { body: { version: 1, ...body } }))).status, 400);
    assert.equal(calls.length, 1);
  }
});

test("maps rejected confirmations without returning internal database messages", async () => {
  for (const [code, status] of [["PT404", 404], ["PT409", 409], ["PGRST202", 404]]) {
    const { handler } = fakeService([[user, 200], [[{ ...draft, status: "confirmed" }], 200],
      [{ code, message: "synthetic internal detail" }, status]], () => ({ width: 1, height: 1 }));
    const result = await handler(request(confirmPath, "POST", { body: { version: 1 }, key: "test" }));
    assert.equal(result.status, code === "PGRST202" ? 502 : status);
    assert.doesNotMatch(await result.text(), /internal detail/);
  }
});

test("rejects unknown routes, wrong methods, and malformed IDs", async () => {
  const { handler, calls } = fakeService([[user, 200]]);
  assert.equal((await handler(request("/v1/missing", "GET"))).status, 404);
  const wrongMethod = await handler(request(readPath, "POST"));
  assert.equal(wrongMethod.status, 405);
  assert.equal(wrongMethod.headers.get("Allow"), "GET, PATCH");
  assert.equal((await handler(request("/v1/drafts/not-a-uuid", "GET"))).status, 400);
  assert.equal(calls.length, 1);
});

const png = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAB/fwGBAP/h+Gp/AAAAAElFTkSuQmCC",
  "base64",
);
const imageResponse = (data, mime = "image/png") =>
  new Response(data, { headers: { "Content-Type": mime } });

test("validates image structure and invokes the decoder for intact media", async () => {
  let decoded = false;
  await validateImage(imageResponse(png), (bytes) => {
    assert.deepEqual(Buffer.from(bytes), png);
    decoded = true;
    return { width: 1, height: 1 };
  });
  assert.ok(decoded);
});

test("rejects unsupported, mismatched, truncated and streaming-oversized images", async () => {
  const cases = [
    imageResponse(png, "image/gif"),
    imageResponse(png, "image/jpeg"),
    imageResponse(png.subarray(0, -1)),
    imageResponse(new Uint8Array(maxImageBytes + 1)),
  ];
  for (const image of cases) {
    let decoded = false;
    await assert.rejects(validateImage(image, () => { decoded = true; }), /image/i);
    assert.equal(decoded, false);
  }
});

test("corrupted image cannot reach the confirmation RPC", async () => {
  const calls = [];
  const handler = createHandler({
    url: "https://fixture.invalid", anonKey: "synthetic", serviceKey: "synthetic",
  }, async (url) => {
    const path = new URL(url).pathname;
    calls.push(path);
    if (path === "/auth/v1/user") return Response.json(user);
    if (path === "/rest/v1/prescription_drafts") {
      return Response.json([{ ...draft, version: 1, reviewed_version: 1 }]);
    }
    if (path.startsWith("/storage/v1/object/authenticated/")) return imageResponse(png);
    throw new Error("Unexpected upstream call");
  }, () => { throw new Error("Synthetic decoder rejection"); });
  const result = await handler(request(confirmPath, "POST", { body: { version: 1 }, key: "test" }));
  assert.equal(result.status, 422);
  assert.equal(calls.length, 3);
  assert.ok(calls[2].endsWith(draft.image_path));
});

test("keyed draft creation scopes an idempotency key to the authenticated actor", async () => {
  const { handler, calls } = fakeService([[user, 200], [draft, 200]]);
  const incoming = request(createPath, "POST");
  incoming.headers.set("Idempotency-Key", "synthetic-create");
  assert.equal((await handler(incoming)).status, 201);
  assert.equal(calls[1].path, "/rest/v1/rpc/kan7_write");
  assert.deepEqual(signedWrite(calls[1].body), {
    actor: userId,
    operation: "create",
    key: "synthetic-create",
    payload: { patient_id: userId },
  });
});

test("keyed confirmation reports a payload conflict", async () => {
  const { handler, calls } = fakeService([[user, 200], [[{ ...draft, status: "confirmed" }], 200], [{
    code: "PT409", message: "Idempotency key already used for a different request",
  }, 409]], () => ({ width: 1, height: 1 }));
  const incoming = request(confirmPath, "POST", { body: { version: 2 }, key: "synthetic-confirm" });
  const result = await handler(incoming);
  assert.equal(result.status, 409);
  assert.equal((await result.json()).error, "Idempotency key conflict");
  assert.equal(calls[2].path, "/rest/v1/rpc/kan7_write");
});

test("a discarded confirmation response can be replayed with the identical write key", async () => {
  const confirmed = { id: draftId, draft_id: draftId, status: "active" };
  const replies = [[user, 200], [[{ ...draft, status: "confirmed" }], 200], [confirmed, 200]];
  const { handler, calls } = fakeService([...replies, ...replies], () => ({ width: 1, height: 1 }));
  const send = () => handler(request(confirmPath, "POST", {
    body: { version: 2 }, key: "synthetic-lost-response",
  }));
  const lost = await send();
  assert.equal(lost.status, 200);
  await lost.body.cancel();
  const replay = await send();
  assert.equal(replay.status, 200);
  assert.equal((await replay.json()).id, confirmed.id);
  assert.deepEqual(signedWrite(calls[2].body), signedWrite(calls[5].body));
});

test("rejects unreviewed or stale versions before downloading an image", async () => {
  for (const reviewedVersion of [null, 1]) {
    const { handler, calls } = fakeService([[user, 200], [[{
      ...draft, version: 2, reviewed_version: reviewedVersion,
    }], 200]], () => ({ width: 1, height: 1 }));
    const response = await handler(request(confirmPath, "POST", {
      body: { version: 1 }, key: "test",
    }));
    assert.equal(response.status, 409);
    assert.equal(calls.length, 2);
  }
});

test("drains a near-limit oversized upload before returning 413 without decoding or storing it", async () => {
  let sent = 0;
  let ended = false;
  const length = maxImageBytes + 1;
  const body = new ReadableStream({
    pull(controller) {
      if (sent === length) {
        ended = true;
        controller.close();
        return;
      }
      const size = Math.min(length - sent, 64 * 1024);
      sent += size;
      controller.enqueue(new Uint8Array(size));
    },
    cancel() { return new Promise(() => {}); },
  });
  const { handler, calls } = fakeService([[user, 200], [[draft], 200]], () => {
    assert.fail("Oversized bytes must not be decoded");
  });
  const response = await handler(new Request("https://fixture.invalid" + readPath + "/image", {
    method: "PUT",
    headers: { Authorization: "Bearer " + token, "Content-Type": "image/png", "Content-Length": String(length) },
    body, duplex: "half",
  }));
  assert.equal(response.status, 413);
  assert.equal(ended, true);
  assert.equal(sent, length);
  assert.equal(calls.length, 2);
});

test("enforces the streamed byte limit without a declared length", async () => {
  const { handler, calls } = fakeService([[user, 200], [[draft], 200]], () => {
    assert.fail("Oversized bytes must not be decoded");
  });
  const request = new Request("https://fixture.invalid" + readPath + "/image", {
    method: "PUT",
    headers: { Authorization: "Bearer " + token, "Content-Type": "image/png" },
    body: new Uint8Array(maxImageBytes + 1),
  });
  assert.equal((await handler(request)).status, 413);
  assert.equal(calls.length, 2);
});

test("rejects far-oversized input without waiting on stream cancellation", { timeout: 1000 }, async () => {
  const body = new ReadableStream({ cancel() { return new Promise(() => {}); } });
  const input = new Request("https://fixture.invalid", {
    method: "PUT", body, duplex: "half",
    headers: { "Content-Length": String(maxImageBytes * 2) },
  });
  await assert.rejects(validateImage(input, () => assert.fail("Decoded oversized input")), /exceeds 5 MiB/i);
});

test("rejects invalid media at staging before attempting a Storage write", async () => {
  const { handler, calls } = fakeService([[user, 200], [[draft], 200]],
    () => ({ width: 1, height: 1 }));
  const response = await handler(new Request("https://fixture.invalid" + readPath + "/image", {
    method: "PUT",
    headers: { Authorization: "Bearer " + token, "Content-Type": "image/jpeg" },
    body: png,
  }));
  assert.equal(response.status, 422);
  assert.deepEqual(calls.map((call) => call.path), ["/auth/v1/user", "/rest/v1/prescription_drafts"]);
});
