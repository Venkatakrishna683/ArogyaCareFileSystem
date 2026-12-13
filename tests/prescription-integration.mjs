import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { channel } from 'node:diagnostics_channel';
import { access, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { deflateSync } from 'node:zlib';
import { setTimeout as delay } from 'node:timers/promises';
import { pngAtSize } from './prescription-image-fixture.mjs';
import { dropConfirmationResponse } from './prescription-dropped-response.mjs';
import { evidenceError, evidenceRoute } from './prescription-evidence.mjs';

// A synthetic 1×1 PNG. Keep the same bytes for upload, download and preview.
const image = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAAD0lEQVR4AQEEAPv/AAB/fwGBAP/h+Gp/AAAAAElFTkSuQmCC',
  'base64',
);
// Synthetic 1x1 versions of the PNG fixture, encoded with pinned Photon 0.4.0.
const alternateImages = [
  [
    "image/jpeg",
    "/9j/4AAQSkZJRgABAgAAAQABAAD/wAARCAABAAEDAREAAhEBAxEB/9sAQwADAgIDAgIDAwMDBAMDBAUIBQUEBAUKBwcGCAwKDAwLCgsLDQ4SEA0OEQ4LCxAWEBETFBUVFQwPFxgWFBgSFBUU/9sAQwEDBAQFBAUJBQUJFA0LDRQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQU/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDxevuD+VD/2Q=="
  ],
  [
    "image/webp",
    "UklGRhwAAABXRUJQVlA4TBAAAAAvAAAAEM1VICIC/WtgRAIA"
  ]
];
const runId = randomUUID();
const reportPath = join(tmpdir(), `kan-7-integration-${runId}.html`);
const cloud = process.argv.includes('--isolated-kan7');
const base = cloud ? 'https://amnjhasquvkascwdjkqf.supabase.co' : 'http://127.0.0.1:54321';
const target = cloud ? 'Isolated project amnjhasquvkascwdjkqf' : 'Local Supabase';
const keyName = cloud ? 'KAN7_ISOLATED_PUBLIC_KEY' : 'KAN7_LOCAL_ANON_KEY';
const isolatedWriter = process.argv.includes('--isolated-writer');
if (isolatedWriter && !cloud) throw new Error('--isolated-writer requires --isolated-kan7');
const edge = isolatedWriter ? '/functions/v1/kan7-signed-writer' : '/functions/v1/v1';
const bucket = 'prescription-images-v1';
const details = {
  doctor_name: 'Synthetic Doctor',
  hospital_name: 'Demo Clinic',
  issue_date: '2026-01-15',
  medicines: [
    { name: 'Synthetic Medicine A', dose: 'Demo dose A', duration_days: 3, morning: true },
    { name: 'Synthetic Medicine B', dose: 'Demo dose B', duration_days: 5, morning: false },
  ],
};
const oversizedOnly = process.argv.includes('--oversized-only');
const platformOnly = process.argv.includes('--platform-fixtures-only');
const raceFixtures = process.argv.includes('--race-fixtures');
const phase1 = process.argv.includes('--phase1');
const results = [];
const requests = [];
const responseDetails = new WeakMap();
let saved;
let verifiedImageBytes;
let current = 'Test configuration';

class EvidenceFailure extends Error {}

async function step(label, action) {
  current = label;
  const result = await action();
  results.push([label, 'PASS']);
  console.log(`PASS ${label}`);
  return result;
}

async function request(path, { method = 'GET', token, body, mime, key, fixture, origin, preflight, upsert = false } = {}) {
  const headers = preflight ? {
    'Access-Control-Request-Method': preflight,
    'Access-Control-Request-Headers': 'authorization, apikey, content-type',
  } : { apikey: process.env[keyName] };
  if (origin) headers.Origin = origin;
  if (token) headers.Authorization = `Bearer ${token}`;
  if (key) headers['Idempotency-Key'] = key;
  if (mime) {
    headers['Content-Type'] = mime;
    headers['x-upsert'] = String(upsert);
  } else if (body !== undefined) {
    headers['Content-Type'] = 'application/json';
  }
  const route = evidenceRoute(path);
  const entry = { check: current, request: method + " " + route, fixture, status: "", detail: "" };
  requests.push(entry);
  const started = performance.now();
  const sent = channel('undici:request:bodySent');
  const traceUpload = mime && body.length > 5 * 1024 * 1024;
  let sentAt;
  const markSent = ({ request }) => { if (request.path === path && request.method === method) sentAt = performance.now(); };
  if (traceUpload) sent.subscribe(markSent);
  let response;
  try {
    response = await fetch(base + path, {
      method, headers, body: mime ? body : JSON.stringify(body),
      redirect: 'error', signal: AbortSignal.timeout(mime && body.length >= 5242879 ? 75000 : 10000),
    });
  } catch (error) {
    const reason = error.name === "TimeoutError" ? "TimeoutError" : error.cause?.code;
    entry.status = "No HTTP response";
    entry.detail = /^(?:TimeoutError|ECONNRESET|ETIMEDOUT|ENOTFOUND|UND_ERR_[A-Z_]+|EPIPE)$/.test(reason) ? reason : "Transport failure";
    throw new EvidenceFailure([entry.request, fixture, entry.status, entry.detail].filter(Boolean).join(" ? "));
  } finally {
    if (traceUpload) {
      sent.unsubscribe(markSent);
      const elapsed = Math.round(performance.now() - started);
      entry.transport = body.length + ' bytes; body sent ' + (sentAt ? 'at ' + Math.round(sentAt - started) + ' ms' : 'not observed') + '; request ended at ' + elapsed + ' ms';
    }
  }
  entry.status = response.status;
  if (!response.ok) {
    const error = await response.clone().json().catch(() => ({}));
    entry.detail = evidenceError(error);
  }
  responseDetails.set(response, entry);
  return response;
}

function expectStatus(response, expected) {
  if (!expected.includes(response.status)) {
    const { request, fixture, detail } = responseDetails.get(response);
    throw new EvidenceFailure([request, fixture, "Expected HTTP " + expected.join(" or ") + ", got " + response.status, detail].filter(Boolean).join(" ? "));
  }
}

async function json(path, options, expected = [200]) {
  const response = await request(path, options);
  if (!expected.includes(response.status) && path.startsWith('/auth/')) {
    const error = await response.json().catch(() => ({}));
    const code = error.error_code ?? error.code;
    const suffix = ['invalid_credentials', 'email_not_confirmed', 'over_request_rate_limit'].includes(code) ? ` (${code})` : '';
    throw new EvidenceFailure(`${path.split('?')[0]} returned HTTP ${response.status}${suffix}`);
  }
  expectStatus(response, expected);
  return response.json();
}

async function signIn(label) {
  const prefix = `KAN7_${label.toUpperCase()}`;
  const credentials = cloud ? {
    email: process.env[`${prefix}_EMAIL`],
    password: process.env[`${prefix}_PASSWORD`],
  } : {
    email: `kan7-${label}-${runId}@kan7.example.com`,
    password: `${randomUUID()}Aa1!`,
  };
  if (!cloud) {
    await json('/auth/v1/signup', { method: 'POST', body: credentials });
  }
  const session = await json('/auth/v1/token?grant_type=password', {
    method: 'POST', body: credentials,
  });
  assert.equal(session.user.email.toLowerCase(), credentials.email.toLowerCase());
  assert.equal(session.user.role, 'authenticated');
  assert.ok(session.user.id && session.access_token);
  return { id: session.user.id, token: session.access_token, refresh: session.refresh_token };
}

const escapeHtml = (value) => String(value).replace(/[&<>"']/g, (char) => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
})[char]);

try {
  await step('Test configuration', () => {
    if (!process.env[keyName]) {
      throw new EvidenceFailure(`Set ${keyName} to the test project's public API key`);
    }
    if (cloud) {
      const names = ['KAN7_OWNER_EMAIL', 'KAN7_OWNER_PASSWORD', 'KAN7_OTHER_EMAIL', 'KAN7_OTHER_PASSWORD'];
      const missing = (oversizedOnly ? names.slice(0, 2) : names).filter((name) => !process.env[name]);
      if (missing.length) throw new EvidenceFailure(`Missing environment variables: ${missing.join(', ')}`);
      if (!oversizedOnly && process.env.KAN7_OWNER_EMAIL.toLowerCase() === process.env.KAN7_OTHER_EMAIL.toLowerCase()) {
        throw new EvidenceFailure('Provide two distinct synthetic users');
      }
    }
  });
  const owner = await step('Authenticate the test patient', () => signIn('owner'));
  const create = (key) => json(`${edge}/patients/${owner.id}/drafts`, {
    method: 'POST', token: owner.token, key,
  }, [201]);
  if (platformOnly) {
    const other = await step('Authenticate second synthetic patient for platform fixtures', () => signIn('other'));
    assert.notEqual(owner.id, other.id);
    const signature = image.subarray(0, 8);
    const crc32 = (bytes) => {
      let crc = 0xffffffff;
      for (const byte of bytes) {
        crc ^= byte;
        for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
      }
      return (crc ^ 0xffffffff) >>> 0;
    };
    const chunk = (type, data) => {
      const content = Buffer.concat([Buffer.from(type), data]);
      const out = Buffer.alloc(12 + data.length);
      out.writeUInt32BE(data.length);
      content.copy(out, 4);
      out.writeUInt32BE(crc32(content), out.length - 4);
      return out;
    };
    const screenshot = (width, height, intensity) => {
      const header = Buffer.alloc(13);
      header.writeUInt32BE(width);
      header.writeUInt32BE(height, 4);
      header.set([8, 2], 8);
      const rows = Buffer.alloc((width * 3 + 1) * height, intensity);
      for (let y = 0; y < height; y++) rows[y * (width * 3 + 1)] = 0;
      return Buffer.concat([signature, chunk('IHDR', header), chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0))]);
    };
    const jpeg = Buffer.from(alternateImages[0][1], 'base64');
    // A camera-style JPEG with an independent EXIF orientation segment.
    const exif = Buffer.from('ffe100224578696600004d4d002a00000008000101120003000000010001000000000000','hex');
    const browser = process.env.KAN7_TEST_BROWSER_ORIGIN;
    assert(browser, 'Set KAN7_TEST_BROWSER_ORIGIN to the configured browser origin');
    const fixtures = [
      {name:'Android camera JPEG', mime:'image/jpeg', bytes:Buffer.concat([jpeg.subarray(0,2),exif,jpeg.subarray(2)]), origin:undefined},
      {name:'iOS photo-library PNG screenshot', mime:'image/png', bytes:screenshot(24,48,100), origin:undefined},
      {name:'Web file-picker PNG', mime:'image/png', bytes:screenshot(48,24,180), origin:browser},
    ];
    const schema = (value) => Object.fromEntries(Object.entries(value).sort(([a],[b])=>a.localeCompare(b)).map(([k,v])=>[k,v===null?'null':Array.isArray(v)?v.map(schema):typeof v]));
    let commonSchema;
    async function prepare(f, label, detail) {
      const draft = await create(runId+'-'+label);
      const path = edge+'/drafts/'+draft.id;
      if(f.origin) {
        const preflight=await request(path+'/image',{method:'OPTIONS',preflight:'PUT',origin:f.origin});
        expectStatus(preflight,[204]);
        assert.equal(preflight.headers.get('access-control-allow-origin'),f.origin);
      }
      const upload = await request(path+'/image',{method:'PUT',...owner,body:f.bytes,mime:f.mime,origin:f.origin,fixture:f.name});
      expectStatus(upload,[201]);
      if(f.origin) assert.equal(upload.headers.get('access-control-allow-origin'),f.origin);
      const edited=await json(path,{method:'PATCH',...owner,body:{version:draft.version,...detail}});
      const reviewed=await json(path+'/review',{method:'POST',...owner,body:{version:edited.version}});
      assert.equal(reviewed.reviewed_version,edited.version);
      return {draft,path,version:reviewed.version};
    }
    function imageRoute(draft, visibility='authenticated') {
      return '/storage/v1/object/'+visibility+'/'+bucket+'/'+draft.image_path;
    }
    for(const [i,f] of fixtures.entries()) {
      await step(f.name+' staging, confirmation, schema, private image and replay', async () => {
        const {draft,path,version}=await prepare(f,'platform-'+i,{...details, hospital_name:'Synthetic '+f.name});
        const opts={method:'POST',...owner,key:runId+'-platform-confirm-'+i,body:{version},origin:f.origin};
        const saved=await json(path+'/confirm',opts);
        assert.deepEqual(await json(path+'/confirm',opts),saved);
        assert.equal(saved.draft_id,draft.id);
        assert.equal(saved.patient_id,owner.id);
        assert.equal(saved.uploader_id,owner.id);
        assert.equal(saved.image_content_type,f.mime);
        assert.equal(saved.image_size_bytes,f.bytes.length);
        assert.equal(saved.medicines.length,2);
        const shape=schema(saved);
        if(commonSchema) assert.deepEqual(shape,commonSchema);
        commonSchema=shape;
        const read=await request(imageRoute(draft),owner);
        expectStatus(read,[200]);
        assert.deepEqual(Buffer.from(await read.arrayBuffer()),f.bytes);
        expectStatus(await request(imageRoute(draft),other),[400,401,403,404]);
        expectStatus(await request(imageRoute(draft,'public')),[400,401,403,404]);
        assert.equal((await json('/rest/v1/prescriptions?draft_id=eq.'+draft.id,owner)).length,1);
        assert.deepEqual(await json('/rest/v1/prescriptions?draft_id=eq.'+draft.id,other),[]);
      });
    }
    if (raceFixtures) {
      if (!cloud) throw Error('AC7 race inputs require the isolated project');
      const staged=[];
      for (const order of ['confirmation-first','revocation-first']) {
        const entry=await step('Stage real private image for AC7 '+order, () => prepare(fixtures[2],order,{...details,hospital_name:'KAN7 AC7 '+runId}));
        staged.push({order,draftId:entry.draft.id,actor:owner.id,version:entry.version,imagePath:entry.draft.image_path});
        const before=await request(imageRoute(entry.draft),owner);
        expectStatus(before,[200]);
        await before.body.cancel();
      }
      const ready=join(tmpdir(),'kan7-ac7-'+runId+'.json');
      const signal=join(tmpdir(),'kan7-ac7-'+runId+'.verify');
      await writeFile(ready,JSON.stringify({runId,staged}),{flag:'wx'});
      console.log('AC7 runtime coordination: '+ready);
      const deadline=Date.now()+6*60*1000;
      while(Date.now()<deadline) {
        try { await access(signal); break; } catch { await delay(1000); }
      }
      await step('Verify live REST and private image denial after AC7 fixture revocation',async()=>{
        await access(signal);
        for(const row of staged){
          const params='?draft_id=eq.'+row.draftId;
          assert.deepEqual(await json('/rest/v1/prescriptions'+params,owner),[]);
          expectStatus(await request(imageRoute({image_path:row.imagePath}),owner),[400,401,403,404]);
        }
      });
    }
  } else {
  try {
    await step('Independent oversized PUT rejects 5 MiB + 1 byte and leaves Storage empty', async () => {
      const sample = await create(runId + '-oversize');
      let uploadError;
      try {
        const response = await request(edge + '/drafts/' + sample.id + '/image', {
          method: 'PUT', token: owner.token, mime: 'image/png',
          body: Buffer.alloc(5 * 1024 * 1024 + 1), fixture: 'oversized upload',
        });
        expectStatus(response, [413]);
        assert.equal((await response.json()).error, 'Prescription image exceeds 5 MiB');
      } catch (error) {
        uploadError = error;
      }
      expectStatus(await request('/storage/v1/object/authenticated/' + bucket + '/' + sample.image_path, owner), [400, 404]);
      assert.deepEqual(await json('/rest/v1/prescriptions?draft_id=eq.' + sample.id, owner), []);
      assert.equal((await json(edge + '/drafts/' + sample.id, owner)).status, 'draft');
      if (uploadError) throw uploadError;
    });
  } catch (error) {
    if (oversizedOnly) throw error;
    const reason = error instanceof assert.AssertionError ? 'Oversized response assertion failed' : error.message;
    results.push([current, 'FAIL | ' + reason]);
    console.error('FAIL ' + current + ': ' + reason);
    process.exitCode = 1;
  }
  if (!oversizedOnly) {
    const draft = await step('Create and replay a draft concurrently with one key', async () => {
      const [row, retry] = await Promise.all([create(runId), create(runId)]);
      assert.deepEqual(retry, row);
      assert.match(row.id, /^[0-9a-f-]{36}$/i);
      assert.equal(row.patient_id, owner.id);
      assert.equal(row.uploader_id, owner.id);
      assert.equal(row.status, 'draft');
      assert.equal(row.version, 1);
      assert.equal(row.review_state, 'editing');
      assert.equal(row.image_bucket, bucket);
      assert.equal(row.image_path, `${owner.id}/${row.id}`);
      return row;
    });
    const objectPath = `${bucket}/${draft.image_path}`;
    const draftPath = `${edge}/drafts/${draft.id}`;
    await step('Reject missing and invalid bearer tokens on valid routes', async () => {
      expectStatus(await request(draftPath), [401]);
      expectStatus(await request(draftPath, { token: 'invalid-synthetic-token' }), [401]);
    });
    const confirmationKey = `${runId}-confirm`;
    const confirmOptions = (version) => ({
      method: 'POST', token: owner.token, key: confirmationKey, body: { version },
    });
    const confirm = (version) => json(`${draftPath}/confirm`, confirmOptions(version));
    const edit = (version) => json(draftPath, {
      method: 'PATCH', token: owner.token, body: { version, ...details },
    });
    const review = (version) => json(`${draftPath}/review`, {
      method: 'POST', token: owner.token, body: { version },
    });
    const upload = (body, mime = 'image/png', fixture = 'valid PNG') => request(`${draftPath}/image`, {
      method: 'PUT', token: owner.token, body, mime, fixture,
    });
    const browserOrigin = process.env.KAN7_TEST_BROWSER_ORIGIN;
    if (browserOrigin) {
      await step('Check the deployed browser preflight allowlist', async () => {
        const path = `${draftPath}/image`;
        const preflight = { method: 'OPTIONS', preflight: 'PUT' };
        const allowed = await request(path, { ...preflight, origin: browserOrigin });
        expectStatus(allowed, [204]);
        assert.equal(allowed.headers.get('access-control-allow-origin'), browserOrigin);
        const denied = await request(path, { ...preflight, origin: 'https://kan7-denied.invalid' });
        expectStatus(denied, [403]);
        assert.equal(denied.headers.get('access-control-allow-origin'), null);
      });
    }
    const current = await step('Edit, review, and reject a stale or unreviewed version', async () => {
      const edited = await edit(draft.version);
      assert.equal(edited.version, draft.version + 1);
      assert.equal((await review(edited.version)).review_state, 'reviewed');
      const next = await edit(edited.version);
      assert.equal(next.review_state, 'editing');
      assert.equal(next.reviewed_version, null);
      for (const version of [edited.version, next.version]) {
        expectStatus(await request(`${draftPath}/confirm`, confirmOptions(version)), [409]);
      }
      assert.equal((await review(next.version)).review_state, 'reviewed');
      return next.version;
    });
    const corrupted = Buffer.from(image);
    corrupted[corrupted.length - 18] ^= 1;
    for (const [fixture, bytes, mime] of [
      ["truncated PNG", image.subarray(0, -1), "image/png"],
      ["corrupted PNG", corrupted, "image/png"],
      ["MIME mismatch", image, "image/jpeg"],
      ["unsupported MIME", image, "image/gif"],
    ]) {
      await step("Reject " + fixture + " at staging", async () => {
        expectStatus(await upload(bytes, mime, fixture), [422]);
      });
    }
    await step("A missing upload leaves the reviewed draft unconfirmed", async () => {
      expectStatus(await request(`${draftPath}/confirm`, confirmOptions(current)), [409]);
      assert.deepEqual(await json(`/rest/v1/prescriptions?draft_id=eq.${draft.id}`, owner), []);
    });
    await step('Upload the sample PNG to the reserved private path', async () => {
      const response = browserOrigin ? await request(`${draftPath}/image`, {
        method: 'PUT', token: owner.token, body: image, mime: 'image/png', origin: browserOrigin,
      }) : await upload(image);
      expectStatus(response, [201]);
      if (browserOrigin) assert.equal(response.headers.get('access-control-allow-origin'), browserOrigin);
      expectStatus(await upload(image), [200]);
    });
    await step('Retrieve the owner’s open draft', async () => {
      const row = await json(draftPath, owner);
      assert.equal(row.id, draft.id);
      assert.equal(row.version, current);
      assert.equal(row.review_state, 'reviewed');
      assert.equal(row.medicines.length, 2);
    });
    const confirmed = await step('Drop the confirmation response at the transport and retry with the same key', async () => {
      await dropConfirmationResponse(async () => {
        const upstream = await request(`${draftPath}/confirm`, confirmOptions(current));
        expectStatus(upstream, [200]);
        await upstream.body?.cancel();
      });
      const committed = await json(`/rest/v1/prescriptions?draft_id=eq.${draft.id}&select=id`, owner);
      assert.equal(committed.length, 1);
      const [row, retry] = await Promise.all([confirm(current), confirm(current)]);
      assert.deepEqual(retry, row);
      assert.equal(row.id, committed[0].id);
      assert.match(row.id, /^[0-9a-f-]{36}$/i);
      assert.equal(row.draft_id, draft.id);
      assert.equal(row.status, 'active');
      assert.equal(row.medicines.length, details.medicines.length);
      return row;
    });
    const prescriptionPath = `/rest/v1/prescriptions?draft_id=eq.${draft.id}`;
    const medicinesPath = `/rest/v1/prescription_medicines?prescription_id=eq.${confirmed.id}&order=position.asc`;
    await step('Verify saved prescription, medicines and confirmed draft', async () => {
      const rows = await json(prescriptionPath, owner);
      assert.equal(rows.length, 1);
      const [row] = rows;
      for (const [field, value] of Object.entries({
        id: confirmed.id, draft_id: draft.id, patient_id: owner.id, uploader_id: owner.id,
        image_path: draft.image_path, image_content_type: 'image/png', image_size_bytes: image.length,
        status: 'active', doctor_name: details.doctor_name, hospital_name: details.hospital_name,
        issue_date: details.issue_date,
      })) assert.equal(row[field], value, field);
      const medicines = await json(medicinesPath, owner);
      assert.equal(medicines.length, details.medicines.length);
      for (const [index, expected] of details.medicines.entries()) {
        assert.equal(medicines[index].position, index + 1);
        for (const [field, value] of Object.entries(expected)) {
          assert.equal(medicines[index][field], value, field);
        }
        for (const field of ['frequency', 'afternoon', 'night']) assert.equal(medicines[index][field], null);
      }
      assert.equal((await json(draftPath, owner)).status, 'confirmed');
      saved = { ...row, medicines };
    });
    await step('Retry confirmation and verify a single prescription and unchanged medicines', async () => {
      assert.deepEqual(await confirm(current), confirmed);
      const conflict = await request(`${draftPath}/confirm`, confirmOptions(current + 1));
      expectStatus(conflict, [409]);
      assert.equal((await conflict.json()).error, 'Idempotency key conflict');
      assert.deepEqual(await json(prescriptionPath, owner), [Object.fromEntries(
        Object.entries(saved).filter(([field]) => field !== 'medicines'),
      )]);
      assert.deepEqual(await json(medicinesPath, owner), saved.medicines);
    });
    const downloadPath = `/storage/v1/object/authenticated/${objectPath}`;
    await step('Download the image as owner and verify the exact bytes', async () => {
      const response = await request(downloadPath, owner);
      expectStatus(response, [200]);
      assert.deepEqual(Buffer.from(await response.arrayBuffer()), image);
      verifiedImageBytes = image.length;
    });
    await step('Reject truncated and MIME-mismatched objects uploaded directly to Storage', async () => {
      for (const [name, bytes, mime] of [
        ['truncated', image.subarray(0, -1), 'image/png'], ['mismatch', image, 'image/jpeg'],
      ]) {
        const bad = await create(`${runId}-${name}`);
        const badPath = `${edge}/drafts/${bad.id}`;
        const staged = await request(`/storage/v1/object/${bucket}/${bad.image_path}`, {
          method: 'POST', token: owner.token, body: bytes, mime,
        });
        expectStatus(staged, [200, 201]);
        await json(`${badPath}/review`, {
          method: 'POST', token: owner.token, body: { version: bad.version },
        });
        expectStatus(await request(`${badPath}/confirm`, {
          ...confirmOptions(bad.version), key: `${runId}-bad-${name}`,
        }), [422]);
        assert.equal((await json(badPath, owner)).status, 'draft');
        assert.deepEqual(await json(`/rest/v1/prescriptions?draft_id=eq.${bad.id}`, owner), []);
      }
    });
    for (const [mime, encoded] of alternateImages) {
      await step("Stage, confirm and privately download valid " + mime, async () => {
        const bytes = Buffer.from(encoded, 'base64');
        const sample = await create(runId + "-" + mime.split('/')[1]);
        const samplePath = edge + "/drafts/" + sample.id;
        expectStatus(await request(samplePath + "/image", {
          method: "PUT", token: owner.token, body: bytes, mime, fixture: mime,
        }), [201]);
        await json(samplePath + "/review", {
          method: "POST", token: owner.token, body: { version: sample.version },
        });
        const record = await json(samplePath + "/confirm", {
          ...confirmOptions(sample.version), key: runId + "-confirm-" + mime.split('/')[1],
        });
        assert.equal(record.draft_id, sample.id);
        assert.equal(record.image_content_type, mime);
        assert.equal(record.image_size_bytes, bytes.length);
        const response = await request("/storage/v1/object/authenticated/" + bucket + "/" + sample.image_path, owner);
        expectStatus(response, [200]);
        assert.deepEqual(Buffer.from(await response.arrayBuffer()), bytes);
      });
    }
    const other = await step('Authenticate a distinct second patient', async () => {
      const patient = await signIn('other');
      assert.notEqual(patient.id, owner.id);
      return patient;
    });
    await step('Reject cross-patient draft creation and staging', async () => {
      expectStatus(await request(edge + '/patients/' + owner.id + '/drafts', {
        method: 'POST', token: other.token, key: runId + '-denied',
      }), [403]);
      expectStatus(await request(draftPath + '/image', {
        method: 'PUT', token: other.token, body: image, mime: 'image/png', fixture: 'valid PNG, wrong owner',
      }), [404]);
    });
    await step('Verify the second patient cannot read the draft, prescription, medicines or image', async () => {
      assert.deepEqual(await json(prescriptionPath, other), []);
      assert.deepEqual(await json(medicinesPath, other), []);
      expectStatus(await request(draftPath, other), [404]);
      expectStatus(await request(downloadPath, other), [400, 401, 403, 404]);
      expectStatus(await request(`/storage/v1/object/public/${objectPath}`), [400, 401, 403, 404]);
    });
    if (phase1) {
      await step('Exercise direct Storage and HTTP confirmation at the three size boundaries', async () => {
        for (const size of [5242879, 5242880, 5242881]) {
          const candidate = await create(runId + '-boundary-' + size);
          const path = edge + '/drafts/' + candidate.id;
          const object = '/storage/v1/object/' + bucket + '/' + candidate.image_path;
          const staged = await request(object, {
            method: 'POST', token: owner.token, mime: 'image/png', body: pngAtSize(image, size),
            fixture: size + ' bytes',
          });
          expectStatus(staged, size > 5242880 ? [400, 413] : [200, 201]);
          await json(path + '/review', { method: 'POST', token: owner.token, body: { version: candidate.version } });
          const result = await request(path + '/confirm', {
            ...confirmOptions(candidate.version), key: runId + '-confirm-boundary-' + size,
          });
          expectStatus(result, size > 5242880 ? [409] : [200]);
          if (size > 5242880) {
            assert.equal((await json(path, owner)).status, 'draft');
            assert.deepEqual(await json('/rest/v1/prescriptions?draft_id=eq.' + candidate.id, owner), []);
          } else {
            assert.equal((await result.json()).image_size_bytes, size);
          }
        }
      });
      await step('Deny direct confirmation as an authenticated patient', async () => {
        expectStatus(await request('/rest/v1/rpc/kan7_write', {
          method: 'POST', token: owner.token, body: {
            p_request: JSON.stringify({
              aud: 'kan7-write-v1', actor: owner.id, issued_at: Math.floor(Date.now() / 1000),
              operation: 'confirm', key: runId + '-bypass', payload: { draft_id: draft.id, version: draft.version },
            }),
            p_signature: '0'.repeat(64),
          },
        }), [401, 403, 404]);
        expectStatus(await request('/rest/v1/rpc/prescription_write_v3', {
          method: 'POST', token: owner.token, body: {
            p_actor_id: owner.id, p_operation: 'confirm', p_request_key: runId + '-bypass',
            p_payload: { draft_id: draft.id, version: draft.version },
          },
        }), [401, 403, 404]);
      });
      await step('Deny stale Storage writes and verify the confirmed bytes', async () => {
        for (const method of ['POST', 'PUT']) {
          const staleWrite = await request('/storage/v1/object/' + objectPath, {
            method, token: owner.token, body: pngAtSize(image, 256), mime: 'image/png', upsert: true,
          });
          const intact = await request(downloadPath, owner);
          expectStatus(intact, [200]);
          assert.deepEqual(Buffer.from(await intact.arrayBuffer()), image);
          expectStatus(staleWrite, [400, 401, 403, 404, 409]);
        }
      });
      await step('Use a genuine refreshed session and retain cross-patient denial', async () => {
        const refresh = (token) => json('/auth/v1/token?grant_type=refresh_token', {
          method: 'POST', body: { refresh_token: token },
        });
        let refreshed = await refresh(other.refresh);
        assert.equal(refreshed.user.id, other.id);
        assert(refreshed.access_token && refreshed.refresh_token);
        const ownDraft = await json(edge + '/patients/' + other.id + '/drafts', {
          method: 'POST', token: refreshed.access_token, key: runId + '-refreshed',
        }, [201]);
        expectStatus(await request(draftPath, { token: refreshed.access_token }), [404]);

        const claims = JSON.parse(Buffer.from(refreshed.access_token.split('.')[1], 'base64url'));
        const remaining = claims.exp * 1000 - Date.now();
        const ownPath = edge + '/drafts/' + ownDraft.id;
        if (remaining <= 30000) {
          await delay(Math.max(0, claims.exp * 1000 - Date.now()) + 1100);
          expectStatus(await request(ownPath, { token: refreshed.access_token }), [401, 403]);
          refreshed = await refresh(refreshed.refresh_token);
          expectStatus(await request(ownPath, { token: refreshed.access_token }), [200]);
        } else {
          const expired = process.env.KAN7_TEST_EXPIRED_ACCESS_TOKEN;
          if (expired) {
            const expiredClaims = JSON.parse(Buffer.from(expired.split('.')[1], 'base64url'));
            assert.equal(expiredClaims.sub, other.id);
            assert.equal(expiredClaims.iss, claims.iss);
            assert(expiredClaims.exp * 1000 < Date.now());
            expectStatus(await request(ownPath, { token: expired }), [401, 403]);
          } else {
            results.push(['Genuine expired access token', 'SKIP · Test JWT lifetime exceeds 30 seconds and no expired token was supplied']);
          }
        }
        expectStatus(await request('/auth/v1/logout?scope=local', {
          method: 'POST', token: refreshed.access_token,
        }), [204]);
        expectStatus(await request('/auth/v1/token?grant_type=refresh_token', {
          method: 'POST', body: { refresh_token: refreshed.refresh_token },
        }), [400, 401, 403]);
        const afterLogout = await request(ownPath, { token: refreshed.access_token });
        expectStatus(afterLogout, [200, 401, 403]);
        results.push(['Issued JWT immediately after local sign-out', 'OBSERVED HTTP ' + afterLogout.status]);
        console.log('JWT used after local sign-out returned HTTP ' + afterLogout.status +
          ' for self-access. Refresh of the revoked session was denied.');
      });
    }
  }
  }
} catch (error) {
  const reason = error instanceof assert.AssertionError
    ? 'Response did not match the expected synthetic data'
    : error instanceof SyntaxError ? 'Expected a JSON response'
    : error instanceof EvidenceFailure ? error.message : 'Unexpected test runner failure';
  results.push([current, `FAIL · ${reason}`]);
  console.error(`FAIL ${current}: ${reason}`);
  process.exitCode = 1;
}

const rows = results.map(([label, outcome]) =>
  `<tr><td>${escapeHtml(label)}</td><td>${escapeHtml(outcome)}</td></tr>`).join('');
const requestRows = requests.map(({check, request, fixture, status, detail, transport}) =>
  "<tr>" + [check, request, fixture ?? "", status, detail, transport ?? ""].map(value => "<td>" + escapeHtml(value) + "</td>").join("") + "</tr>"
).join("");
await writeFile(reportPath, `<!doctype html>
<html lang="en"><meta charset="utf-8"><title>KAN-7 integration report</title>
<style>
body { font: 16px system-ui; max-width: 58rem; margin: 3rem auto; padding: 0 1rem; color: #192a36; }
table { border-collapse: collapse; width: 100%; }
th, td { padding: .7rem; text-align: left; border-bottom: 1px solid #ccd8df; }
pre { background: #f2f6f8; padding: 1rem; overflow: auto; }
img { width: 64px; height: 64px; image-rendering: pixelated; border: 1px solid #ccd8df; }
</style>
<h1>KAN-7 integration report</h1>
<p>${process.exitCode ? 'Incomplete · steps after the failure were skipped' : 'Passed'} ·
${oversizedOnly ? "Oversized probe only" : "Complete V3 suite"} | Live requests · ${target} · ${new Date().toISOString()}</p>
<table><thead><tr><th>Check</th><th>Result</th></tr></thead><tbody>${rows}</tbody></table>
<h2>HTTP request evidence</h2>
<table><thead><tr><th>Check</th><th>Request</th><th>Fixture</th><th>Status</th><th>Details</th><th>Client transport</th></tr></thead><tbody>${requestRows}</tbody></table>
${saved ? '<p>Verified one saved prescription and its ordered medicine rows.</p>' : ''}
${verifiedImageBytes !== undefined ? '<p>Verified authenticated image download (' + Number(verifiedImageBytes) + ' bytes).</p>' : ''}
</html>`, { flag: 'wx' });
console.log(`HTML report: ${reportPath}`);
