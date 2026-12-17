// Read-only by default. Apply only to a local stack or the authorized isolated project.
import assert from 'node:assert/strict';
import { maxImageBytes } from '../supabase/functions/v1/image-validation.ts';

const args = process.argv.slice(2);
assert(args.every((arg) => ['--apply', '--isolated-kan7'].includes(arg)), 'Unknown option');
const isolated = args.includes('--isolated-kan7');
const base = isolated ? 'https://amnjhasquvkascwdjkqf.supabase.co' : 'http://127.0.0.1:54321';
const keyName = isolated ? 'KAN7_ISOLATED_SERVICE_ROLE_KEY' : 'KAN7_LOCAL_SERVICE_ROLE_KEY';
const key = process.env[keyName];
assert(key, 'Set ' + keyName);
const bucket = 'prescription-images-v1';
const expectedTypes = ['image/jpeg', 'image/png', 'image/webp'];
const expected = { public: false, file_size_limit: maxImageBytes, allowed_mime_types: expectedTypes };

async function request(method, body) {
  const response = await fetch(base + '/storage/v1/bucket/' + bucket, {
    method, headers: {
      apikey: key, Authorization: 'Bearer ' + key, 'Content-Type': 'application/json',
    }, body: JSON.stringify(body), redirect: 'error', signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error('Bucket ' + method + ' returned HTTP ' + response.status);
  return response.json();
}

function matches(actual) {
  return actual.public === false && actual.file_size_limit === maxImageBytes &&
    JSON.stringify([...(actual.allowed_mime_types ?? [])].sort()) === JSON.stringify(expectedTypes);
}

let actual = await request('GET');
if (args.includes('--apply') && !matches(actual)) {
  await request('PUT', expected);
  actual = await request('GET');
}
console.log(JSON.stringify({
  target: base, bucket, private: actual.public === false,
  file_size_limit: actual.file_size_limit, allowed_mime_types: actual.allowed_mime_types,
}));
assert(matches(actual), 'Bucket settings differ from KAN-7 expectations');
