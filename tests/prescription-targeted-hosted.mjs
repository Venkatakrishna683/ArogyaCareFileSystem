import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { request as httpsRequest } from 'node:https';
import { setTimeout as delay } from 'node:timers/promises';

const origin = 'https://amnjhasquvkascwdjkqf.supabase.co';
const api = origin + (process.argv.includes('--isolated-writer')
  ? '/functions/v1/kan7-signed-writer' : '/functions/v1/v1');
const maxImageBytes = 5242880;
const key = process.env.KAN7_ISOLATED_PUBLIC_KEY;

function writeOversizedChunks(req) {
  const chunk = Buffer.alloc(65536);
  let remaining = maxImageBytes + 1;
  function writeNext() {
    while (remaining && !req.destroyed) {
      const bytes = chunk.subarray(0, Math.min(chunk.length, remaining));
      remaining -= bytes.length;
      if (!req.write(bytes)) {
        req.once('drain', writeNext);
        return;
      }
    }
    if (!req.destroyed) req.end();
  }
  writeNext();
}

const headers = (token) => ({ apikey: key, ...(token ? { Authorization: 'Bearer ' + token } : {}) });
const fetchChecked = (url, options = {}) =>
  fetch(url, { ...options, redirect: 'error', signal: AbortSignal.timeout(20000) });

export function streamedUpload(url, token, makeRequest = httpsRequest) {
  return new Promise((resolve, reject) => {
    const req = makeRequest(url, {
      method: 'PUT',
      headers: { ...headers(token), 'Content-Type': 'image/png', 'Transfer-Encoding': 'chunked' },
      signal: AbortSignal.timeout(120000),
    }, (response) => {
      response.once('end', () => resolve(response.statusCode));
      response.once('error', reject);
      response.resume();
    });
    req.once('error', reject);
    writeOversizedChunks(req);
  });
}

async function checkGateway(draftUrl, draft, token) {
  const status = await streamedUpload(draftUrl + '/image', token);
  const image = await fetchChecked(origin + '/storage/v1/object/authenticated/' +
    draft.image_bucket + '/' + draft.image_path, { headers: headers(token) });
  await image.body?.cancel();
  assert.ok([400, 404].includes(image.status), 'The rejected upload left no readable Storage object');
  const after = await fetchChecked(draftUrl, { headers: headers(token) });
  assert.equal(after.status, 200);
  assert.equal((await after.json()).status, 'draft');
  const saved = await fetchChecked(origin + '/rest/v1/prescriptions?draft_id=eq.' + draft.id,
    { headers: headers(token) });
  assert.equal(saved.status, 200);
  assert.deepEqual(await saved.json(), []);
  assert.ok(status === 413, 'Expected HTTP 413 for chunked upload, received ' + status);
  console.log('PASS isolated gateway: 5242881 bytes with chunked transfer and no Content-Length returned 413; no object or prescription.');
}

function fail(label, error) {
  console.error('FAIL ' + label + ': ' + (error instanceof assert.AssertionError
    ? error.message.split('\n')[0] : 'transport or configuration error'));
  process.exitCode = 1;
}

async function run() {
  assert.match(key ?? '', /^sb_publishable_[A-Za-z0-9_-]+$/, 'Use the isolated publishable key');
  const credentials = {
    email: process.env.KAN7_OWNER_EMAIL,
    password: process.env.KAN7_OWNER_PASSWORD,
  };
  assert.ok(credentials.email && credentials.password, 'Set the existing synthetic owner credentials');
  const auth = await fetchChecked(origin + '/auth/v1/token?grant_type=password', {
    method: 'POST', headers: { ...headers(), 'Content-Type': 'application/json' },
    body: JSON.stringify(credentials),
  });
  assert.equal(auth.status, 200, 'Synthetic sign-in HTTP status');
  const { user, access_token: token } = await auth.json();
  assert.ok(token && user?.role === 'authenticated' && !user.is_anonymous, 'Expected a real synthetic session');
  assert.match(user.id, /^[0-9a-f-]{36}$/i);
  const create = await fetchChecked(api + '/patients/' + user.id + '/drafts', {
    method: 'POST', headers: { ...headers(token), 'Idempotency-Key': randomUUID() },
  });
  assert.equal(create.status, 201, 'Synthetic draft HTTP status');
  const draft = await create.json();
  assert.match(draft.id, /^[0-9a-f-]{36}$/i);
  const draftUrl = api + '/drafts/' + draft.id;
  assert.equal(draft.image_bucket, 'prescription-images-v1');
  assert.equal(draft.image_path, user.id + '/' + draft.id);
  const live = await fetchChecked(draftUrl, { headers: headers(token) });
  assert.equal(live.status, 200, 'The issued bearer worked before expiry');
  await live.body?.cancel();

  try {
    await checkGateway(draftUrl, draft, token);
  } catch (error) {
    fail('isolated gateway', error);
  }

  const claims = JSON.parse(Buffer.from(token.split('.')[1], 'base64url'));
  assert.equal(claims.sub, user.id);
  assert.ok(Number.isSafeInteger(claims.exp), 'Expected expiry on the issued bearer');
  // Allow for JWT verifier clock tolerance without changing the isolated Auth configuration.
  const waitMs = Math.max(0, claims.exp * 1000 - Date.now()) + 65000;
  console.log('Waiting ' + Math.ceil(waitMs / 60000) + ' minute(s) for genuine expiry. Leave this terminal open.');
  await delay(waitMs);
  const expired = await fetchChecked(draftUrl, { headers: headers(token) });
  assert.ok([401, 403].includes(expired.status), 'Expected the same genuinely expired bearer to be denied');
  await expired.body?.cancel();
  console.log('PASS genuine expiry: same previously valid bearer returned HTTP ' + expired.status + ' after natural expiry.');
}

if (process.argv.includes('--isolated-kan7')) {
  try { await run(); } catch (error) {
    // Assertion messages contain no token, request body, account ID, or URL.
    fail('targeted isolated verification', error);
  }
}
