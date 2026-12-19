import test from 'node:test';
import assert from 'node:assert/strict';
import { FixtureProvider } from '../supabase/workers/ocr-fixture.ts';
import { runOcrOnce } from '../supabase/workers/ocr-worker.ts';
import { sha256Hex } from '../supabase/functions/_shared/sha256.ts';
import { readable } from './fixtures/ocr-fixtures.mjs';
import { visionResponse } from './fixtures/vision-response.mjs';

const bytes = new Uint8Array([1, 2, 3]);
const sha256 = await sha256Hex(bytes);
const imagePath = '10000000-0000-4000-8000-000000000001/20000000-0000-4000-8000-000000000001';
const origin = 'https://private.invalid';
const signed = origin + '/storage/v1/object/sign/prescription-images-v1/' + imagePath + '?token=synthetic';

function setup() {
  const calls = [];
  const claim = { jobId: 'job', leaseFence: 'fence', leaseExpiresAt: new Date(Date.now() + 60000).toISOString(),
    imagePath, imageProof: { sha256, mime: 'image/png', size: bytes.length } };
  const db = { async query(sql, args) {
    calls.push([sql, args]);
    if (sql.includes('current_user')) return { rows: [{ role: 'kan10_worker' }] };
    if (sql.includes('claim_ocr')) return { rows: [{ value: claim }] };
    return { rows: [{ value: sql.includes('complete_ocr') ? 'draft_ready' : args[2] }] };
  } };
  const options = {
    env: { KAN10_OCR_PROVIDER: 'google-vision' },
    fixture: new FixtureProvider(new Map([[sha256, { image: { bytes, mime: 'image/png' }, output: readable[0] }]])),
    storage: { origin, signedUrl: async lease => { calls.push(['issue', lease]); return signed; },
      transport: async (url, init) => {
        calls.push(['download', url, init]);
        return new Response(bytes, { headers: { 'Content-Type': 'image/png' } });
      } },
    vision: { accessToken: async () => { calls.push(['token']); return 'mock-token'; },
      transport: async () => Response.json(visionResponse('Medicine: Synthetic')) },
  };
  return { calls, claim, db, options };
}

test('unset worker flag uses only fixtures and preserves the completion fence', async () => {
  const { db, options, calls } = setup();
  options.env = {};
  assert.equal(await runOcrOnce(db, options), 'draft_ready');
  assert.equal(calls.length, 3);
  assert.deepEqual(calls.at(-1)[1].slice(0, 3), ['job', 'fence', sha256]);
});

test('invalid configuration fails before claim and never falls back to fixtures', async () => {
  const { db, options, calls } = setup();
  for (const override of [{ storage: undefined }, { vision: undefined }, { env: { KAN10_OCR_PROVIDER: 'other' } }]) {
    await assert.rejects(runOcrOnce(db, { ...options, ...override }));
  }
  assert.equal(calls.length, 0);
});

test('Vision binds the download to the lease and sends no OAuth header to Storage', async () => {
  const { db, options, calls } = setup();
  assert.equal(await runOcrOnce(db, options), 'draft_ready');
  assert.deepEqual(calls[2], ['issue', { jobId: 'job', leaseFence: 'fence' }]);
  assert.equal(calls[3][1], signed);
  assert.equal(calls[3][2].redirect, 'error');
  assert.equal(calls[3][2].headers, undefined);
  assert.equal(calls[4][0], 'token');
  assert.equal(calls.at(-1)[1][3].rows[0].name.value, 'Synthetic');
});

test('cross-origin, wrong patient and unsigned URLs cannot reach a transport', async () => {
  for (const url of [signed.replace('private.', 'other.'), signed.replace('/1000', '/9000'), signed.split('?')[0]]) {
    const { db, options, calls } = setup();
    options.storage.signedUrl = async () => url;
    assert.equal(await runOcrOnce(db, options), 'IMAGE_CHANGED');
    assert.equal(calls.length, 3);
  }
});

test('expired lease, changed metadata and storage errors never reach Google', async () => {
  for (const [code, response] of [
    ['TIMEOUT', null], ['TIMEOUT', () => new Response(null, { status: 504 })],
    ['UNREADABLE_IMAGE', () => new Response(null, { status: 404 })],
    ['PROVIDER_ERROR', () => { throw new Error('sensitive URL'); }],
    ['IMAGE_CHANGED', () => new Response(bytes, { headers: { 'content-type': 'image/jpeg' } })],
    ['IMAGE_CHANGED', () => new Response(new Uint8Array(4), { headers: { 'content-type': 'image/png' } })],
    ['IMAGE_CHANGED', () => new Response(new Uint8Array(3), { headers: { 'content-type': 'image/png' } })],
  ]) {
    const { db, options, calls, claim } = setup();
    if (response) options.storage.transport = response;
    else claim.leaseExpiresAt = new Date(0).toISOString();
    assert.equal(await runOcrOnce(db, options), code);
    assert.deepEqual(calls.at(-1)[1], ['job', 'fence', code]);
    assert.ok(!calls.some(([op]) => op === 'token'));
  }
});

test('terminal Vision HTTP failures are distinct from transient failures', async () => {
  for (const [status, storedCode] of [[400, 'PROVIDER_REJECTED'], [401, 'PROVIDER_REJECTED'],
    [403, 'PROVIDER_REJECTED'], [429, 'PROVIDER_ERROR'], [500, 'PROVIDER_ERROR']]) {
    const { db, options, calls } = setup();
    options.vision.transport = async () => new Response('private provider diagnostic', { status });
    assert.equal(await runOcrOnce(db, options), storedCode);
    assert.deepEqual(calls.at(-1)[1], ['job', 'fence', storedCode]);
  }
});