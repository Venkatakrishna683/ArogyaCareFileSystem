import { visionResponse } from './fixtures/vision-response.mjs';
import { runOcrOnce } from '../supabase/workers/ocr-worker.ts';
import assert from 'node:assert/strict';
import { createHash, createHmac, randomBytes } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { normalizeOcrOutput } from '../supabase/functions/_shared/ocr.ts';
import { readable, malformed, missing, mixedScript, unreadable } from './fixtures/ocr-fixtures.mjs';
import { pngAtSize } from './prescription-image-fixture.mjs';
import { createHandler } from '../supabase/functions/v1/handler.ts';
import { FixtureProvider, runFixtureOcrOnce } from '../supabase/workers/ocr-fixture.ts';

const modules = process.env.KAN7_SQL_TEST_MODULES;
const port = process.env.KAN10_LOCAL_PG_PORT;
const migrations = new URL('../supabase/migrations/', import.meta.url);
const files = (await readdir(migrations)).filter((name) => name.endsWith('.sql')).sort();
const phase = files.findIndex((name) => name.endsWith('_kan10_ocr_database_foundation.sql'));
const terminal = files.indexOf('20261219000000_kan10_terminal_provider_error.sql');
assert.ok(phase > 0 && terminal > phase);
assert.equal(files[terminal - 1], '20261218000000_kan10_retry_eligibility.sql');
const actor = '10000000-0000-4000-8000-000000000001';
const other = '10000000-0000-4000-8000-000000000002';
const key = randomBytes(32);
const proof = { etag: '"fixture"', size: 100, mime: 'image/png', sha256: 'ab'.repeat(32) };
const result = normalizeOcrOutput(readable[0]).result;

function signed(operation, owner, requestKey, payload, offset = 0) {
  const body = JSON.stringify({
    aud: 'kan7-write-v1', actor: owner, issued_at: Math.floor(Date.now() / 1000) + offset,
    operation, key: requestKey, payload,
  });
  return [body, createHmac('sha256', key).update(body).digest('hex')];
}

async function open() {
  const require = createRequire(resolve(modules, 'package.json'));
  if (port) {
    const { Client } = require('pg');
    const db = new Client({ host: '127.0.0.1', port: Number(port), user: 'postgres',
      database: 'kan10_ocr_test', password: process.env.PGPASSWORD, connectionTimeoutMillis: 5000 });
    await db.connect();
    return { query: db.query.bind(db), close: db.end.bind(db) };
  }
  const { PGlite } = require('@electric-sql/pglite');
  const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');
  const db = new PGlite({ extensions: { pgcrypto } });
  return { query: (sql, args) => args ? db.query(sql, args) : db.exec(sql).then((rows) => rows.at(-1)),
    close: db.close.bind(db) };
}

for (const mode of port ? [process.env.KAN10_TEST_UPGRADE === '1' ? 'upgrade' : 'clean'] : ['clean', 'upgrade']) {
  test('OCR SQL integration: ' + mode, { skip: !modules && 'Set KAN7_SQL_TEST_MODULES' }, async (t) => {
    const db = await open();
    t.after(() => db.close());
    const sql = db.query;
    const scalar = async (query, args, client = db) => (await client.query(query, args)).rows[0]?.value;
    const as = async (role, action) => {
      await sql('set role ' + role);
      try { return await action(); } finally { await sql('reset role'); }
    };
    await sql(`
      create role anon;
      create role authenticated;
      create role service_role bypassrls;
      create schema auth;
      create table auth.users (id uuid primary key);
      create function auth.uid() returns uuid stable language sql as
        'select nullif(current_setting(''request.jwt.claim.sub'', true), '''')::uuid';
      grant usage on schema auth to anon, authenticated;
      create schema storage;
      create table storage.buckets (id text primary key, name text, public boolean,
        file_size_limit bigint, allowed_mime_types text[]);
      create table storage.objects (bucket_id text references storage.buckets,
        name text, metadata jsonb, primary key (bucket_id, name));
      alter table storage.objects enable row level security;
      grant usage on schema storage to authenticated, service_role;
      grant select, insert, update, delete on storage.objects to authenticated, service_role;
      -- Synthetic Auth prerequisite for the M1-05 demo migration.
      insert into auth.users values ('11111111-1111-1111-1111-111111111111');
      insert into auth.users values ('${actor}'), ('${other}');
    `);
    const apply = async (names) => {
      for (const name of names) await sql(await readFile(new URL(name, migrations), 'utf8'));
    };
    const draft = async () => {
      const id = await scalar('insert into public.prescription_drafts(patient_id,uploader_id) values ($1,$1) returning id as value', [actor]);
      await sql("insert into storage.objects values ('prescription-images-v1', $1, $2)", [
        actor + '/' + id, { eTag: proof.etag, size: proof.size, mimetype: proof.mime },
      ]);
      return id;
    };
    let oldDraft;
    if (mode === 'upgrade') {
      await apply(files.slice(0, phase));
      oldDraft = await draft();
      await apply(files.slice(phase, terminal));
    } else {
      await apply(files);
    }
    await sql('insert into kan7_private.writer_key(secret) values ($1)', [key.toString('hex')]);
    const payload = (id, overrides = {}) => ({ draft_id: id, version: 1, action: 'start', image_proof: proof, ...overrides });
    const startAs = (role, args) => as(role, () => scalar('select public.kan10_start_ocr($1,$2) as value', args));
    const start = (id, requestKey = 'start', overrides = {}) =>
      startAs('service_role', signed('ocr_start', actor, requestKey, payload(id, overrides)));
    const claim = () => as('kan10_worker', () => scalar('select kan10_private.claim_ocr() as value'));
    const completion = 'select kan10_private.complete_ocr($1,$2,$3,$4) as value';
    const completionArgs = (lease, sha = proof.sha256) => [lease.jobId, lease.leaseFence, sha, result];
    const complete = (lease, sha) => as('kan10_worker', () => scalar(completion, completionArgs(lease, sha)));
    const fail = (lease, code) => as('kan10_worker', () =>
      scalar('select kan10_private.fail_ocr($1,$2,$3) as value', [lease.jobId, lease.leaseFence, code]));
    const edit = (id) => as('service_role', () => scalar('select public.kan7_write($1,$2) as value',
      signed('edit', actor, null, { draft_id: id, version: 1, details: {}, medicines: [{ name: 'Human edit' }] })));
    const state = (id) => scalar('select state as value from kan10_private.ocr_jobs where id = $1', [id]);

    if (mode === 'upgrade') {
      const pending = await start(await draft());
      await apply(files.slice(terminal));
      const lease = await claim();
      assert.equal(lease.jobId, pending);
      assert.equal(await fail(lease, 'PROVIDER_REJECTED'), 'manual_entry_required');
    }

    await t.test('private ACLs and verified patient isolation', async () => {
      const id = oldDraft ?? await draft();
      const args = signed('ocr_start', actor, 'start', payload(id));
      for (const role of ['anon', 'authenticated', 'kan10_worker']) {
        await assert.rejects(startAs(role, args), { code: '42501' });
      }
      for (const role of ['anon', 'authenticated', 'service_role']) {
        await assert.rejects(as(role, () => scalar('select kan10_private.claim_ocr() as value')), { code: '42501' });
        await assert.rejects(as(role, () => scalar('select count(*) as value from kan10_private.ocr_results')), { code: '42501' });
      }
      await assert.rejects(as('kan10_worker', () => scalar('select count(*) as value from kan10_private.ocr_jobs')), { code: '42501' });
      await assert.rejects(as('kan10_worker', () => sql('update public.prescription_drafts set status = status')), { code: '42501' });
      await assert.rejects(startAs('service_role', [args[0], '0'.repeat(64)]), { code: 'PT403' });
      await assert.rejects(startAs('service_role', signed('ocr_start', actor, 'start', payload(id), -90)), { code: 'PT403' });
      await assert.rejects(startAs('service_role', signed('ocr_start', other, 'start', payload(id))), { code: 'PT404' });
      await assert.rejects(startAs('service_role', signed('confirm', actor, 'start', payload(id))), { code: 'PT403' });
      await assert.rejects(start(id, 'bad-proof', { image_proof: { ...proof, etag: '"different"' } }), { code: 'PT409' });
      assert.equal(await scalar('select count(*)::int as value from kan10_private.ocr_jobs'), mode === 'upgrade' ? 1 : 0);
    });

    await t.test('enqueue replay and request conflicts; terminal manual fallback', async () => {
      const id = oldDraft ?? await draft();
      const args = signed('ocr_start', actor, 'start', payload(id));
      await sql('begin; set local role service_role');
      let rolledBack;
      try {
        rolledBack = await scalar('select public.kan10_start_ocr($1,$2) as value', args);
      } finally {
        await sql('rollback');
      }
      const job = await start(id);
      assert.notEqual(job, rolledBack);
      assert.equal(await start(id), job);
      assert.equal(await start(id, 'coalesced'), job);
      await assert.rejects(start(id, 'start', { version: 2 }), { code: 'PT409' });
      await assert.rejects(start(id, 'stale', { version: 2 }), { code: 'PT409' });
      const lease = await claim();
      assert.equal(lease.jobId, job);
      await assert.rejects(fail(lease, 'raw provider diagnostic'), { code: 'PT400' });
      assert.equal(await fail(lease, 'UNREADABLE_IMAGE'), 'manual_entry_required');
      await assert.rejects(start(id, 'manual-retry', { action: 'retry' }), { code: 'PT409' });
      assert.equal(await state(job), 'manual_entry_required');
      assert.equal(await scalar('select count(*)::int as value from kan10_private.ocr_results'), 0);
    });

    const readOcr = async id => (await as('service_role', () =>
      scalar('select public.kan10_read_ocr($1,$2) as value', signed('ocr_read', actor, null, { draft_id: id })))).ocr;
    const expire = async job => {
      await sql("update kan10_private.ocr_jobs set expires_at = clock_timestamp() - interval '1 second' where id = $1", [job]);
      assert.equal(await claim(), null);
    };

    await t.test('retry follows projection after expiration, replay and draft edits', async () => {
      const id = await draft();
      const job = await start(id);
      await expire(job);
      const expired = await readOcr(id);
      assert.equal(expired.error.code, 'JOB_EXPIRED');
      assert.equal(expired.canRetry, true);
      const retry = await start(id, 'retry', { action: 'retry' });
      assert.notEqual(retry, job);
      assert.equal(await start(id, 'retry', { action: 'retry' }), retry);
      await expire(retry);
      await edit(id);
      const changed = await readOcr(id);
      assert.equal(changed.status, 'superseded');
      assert.equal(changed.canRetry, false);
      await assert.rejects(start(id, 'changed', { version: 2, action: 'retry' }), { code: 'PT409' });
      await start(id, 'fresh', { version: 2 });
      assert.equal(await complete(await claim()), 'draft_ready');
    });

    await t.test('new retry keys are refused while queued or processing and after success', async () => {
      const id = await draft();
      await start(id);
      const checkDenied = async state => {
        const projection = await readOcr(id);
        assert.equal(projection.status, state);
        assert.equal(projection.canRetry, false);
        await assert.rejects(start(id, state, { action: 'retry' }), { code: 'PT409' });
      };
      await checkDenied('queued');
      const lease = await claim();
      await checkDenied('processing');
      await complete(lease);
      await checkDenied('draft_ready');
    });

    await t.test('a replaced image cannot inherit retry eligibility', async () => {
      const id = await draft();
      await expire(await start(id));
      const replacement = { ...proof, etag: '"replacement"', sha256: 'cd'.repeat(32) };
      await sql('update storage.objects set metadata = $1 where name = $2',
        [{ eTag: replacement.etag, size: proof.size, mimetype: proof.mime }, actor + '/' + id]);
      assert.equal((await readOcr(id)).canRetry, false);
      await assert.rejects(start(id, 'replacement', { action: 'retry', image_proof: replacement }), { code: 'PT409' });
    });

    await t.test('expired lease is reclaimed with a fresh fence and retries stay bounded', async () => {
      const id = await draft();
      const job = await start(id);
      const first = await claim();
      await sql("update kan10_private.ocr_jobs set lease_expires_at = clock_timestamp() - interval '1 second' where id = $1", [job]);
      assert.equal(await complete(first), 'stale');
      const second = await claim();
      assert.equal(second.attempt, 2);
      assert.notEqual(first.leaseFence, second.leaseFence);
      assert.equal(await fail(second, 'TIMEOUT'), 'queued');
      assert.equal(await claim(), null);
      await sql('update kan10_private.ocr_jobs set next_attempt_at = clock_timestamp() where id = $1', [job]);
      assert.equal(await fail(await claim(), 'TIMEOUT'), 'manual_entry_required');
      assert.equal((await readOcr(id)).canRetry, true);
      const retry = await start(id, 'retry', { action: 'retry' });
      assert.notEqual(retry, job);
      const current = await claim();
      assert.equal(current.generation, 2);
      assert.equal(await complete(current), 'draft_ready');
      assert.equal(await complete(first), 'stale');
      assert.equal(await complete(current), 'stale');
      assert.equal(await scalar('select count(*)::int as value from kan10_private.ocr_results where job_id = $1', [retry]), 1);
    });

    await t.test('version, review, confirmation and image changes fence publication', async () => {
      let id = await draft();
      await start(id);
      const old = await claim();
      await edit(id);
      await start(id, 'new-version', { version: 2 });
      const next = await claim();
      assert.equal(await complete(next), 'draft_ready');
      assert.equal(await complete(old), 'stale');
      assert.equal(await scalar("select medicines->0->>'name' as value from public.prescription_drafts where id = $1", [id]), 'Human edit');

      for (const confirm of [false, true]) {
        id = await draft();
        await start(id);
        const lease = await claim();
        await as('service_role', () => scalar('select public.kan7_write($1,$2) as value',
          signed('review', actor, null, { draft_id: id, version: 1 })));
        if (confirm) {
          const { sha256: _, ...image_proof } = proof;
          await as('service_role', () => scalar('select public.kan7_write($1,$2) as value',
            signed('confirm', actor, 'confirm-' + id, { draft_id: id, version: 1, image_proof })));
        }
        assert.equal(await complete(lease), 'superseded');
        assert.equal((await readOcr(id)).canRetry, false);
        await assert.rejects(start(id, 'late-retry', { action: 'retry' }), { code: 'PT409' });
        await assert.rejects(start(id, 'late'), { code: 'PT409' });
      }
      id = await draft();
      await start(id);
      const lease = await claim();
      await sql("update storage.objects set metadata = metadata || '{\"eTag\":\"changed\"}'::jsonb where name = $1", [actor + '/' + id]);
      assert.equal(await complete(lease), 'manual_entry_required');
      assert.equal(await scalar('select error_code as value from kan10_private.ocr_jobs where id = $1', [lease.jobId]), 'IMAGE_CHANGED');
    });

    await t.test('signed HTTP start, fixture and Vision workers and scoped polling across client contracts', async () => {
      const original = await readFile(new URL('../docs/kan-7/fixtures/valid.png', import.meta.url));
      const inputs = [...readable, mixedScript, missing, malformed, unreadable, { ...readable[0], sourceLanguage: 'fr' }];
      const fixtures = new Map();
      const images = new Map();
      const provider = new FixtureProvider(fixtures);
      const origin = 'https://fixture-web.invalid';
      const handler = createHandler({
        url: 'https://fixture.invalid', anonKey: 'fixture-anon', serviceKey: 'fixture-transport',
        writerKey: key.toString('hex'), allowedOrigins: origin,
      }, async (url, options) => {
        const parsed = new URL(url);
        const token = new Headers(options.headers).get('authorization');
        const caller = token === 'Bearer owner' ? actor : token === 'Bearer other' ? other : null;
        if (parsed.pathname === '/auth/v1/user') {
          return caller ? Response.json({ id: caller, role: 'authenticated' }) : new Response(null, { status: 401 });
        }
        if (parsed.pathname === '/rest/v1/prescription_drafts') {
          await sql("select set_config('request.jwt.claim.sub',$1,false)", [caller]);
          const selected = await as('authenticated', () => sql('select * from public.prescription_drafts where id = $1',
            [parsed.searchParams.get('id').slice(3)]));
          return Response.json(selected.rows);
        }
        if (parsed.pathname.startsWith('/storage/v1/object/authenticated/')) {
          const image = images.get(parsed.pathname.split('/').at(-1));
          if (!image || !parsed.pathname.includes('/' + caller + '/')) return new Response(null, { status: 404 });
          return new Response(image.bytes, { headers: { 'content-type': image.mime, etag: proof.etag } });
        }
        const rpc = parsed.pathname.split('/').at(-1);
        assert.ok(['kan10_start_ocr', 'kan10_read_ocr', 'kan7_write'].includes(rpc));
        assert.equal(token, 'Bearer fixture-transport');
        const envelope = JSON.parse(options.body);
        try {
          const value = await as('service_role', () => scalar('select public.' + rpc + '($1,$2) as value',
            [envelope.p_request, envelope.p_signature]));
          return Response.json(value);
        } catch (error) {
          const status = /^PT[45][0-9]{2}$/.test(error.code) ? Number(error.code.slice(2)) : 500;
          return Response.json({ code: error.code }, { status });
        }
      }, (bytes) => ({ width: new DataView(bytes.buffer, bytes.byteOffset).getUint32(16),
        height: new DataView(bytes.buffer, bytes.byteOffset).getUint32(20) }));

      const send = (id, suffix = '', { method = 'GET', token = 'owner', body, requestKey, browser = false } = {}) => {
        const headers = { authorization: 'Bearer ' + token };
        if (browser) headers.origin = origin;
        if (requestKey) headers['idempotency-key'] = requestKey;
        return handler(new Request('https://fixture.invalid/v1/drafts/' + id + suffix, {
          method, headers, body: body && JSON.stringify(body),
        }));
      };
      const projection = (id, options) => send(id, '?include=ocr', options);
      const invokeWorker = () => as('kan10_worker', () => runFixtureOcrOnce(db, provider));

      await assert.rejects(runFixtureOcrOnce(db, provider), /Restricted OCR worker role/);
      const noImage = await draft();
      const startRequest = { method: 'POST', body: { action: 'start', version: 1 }, requestKey: 'start' };
      assert.equal((await send(noImage, '/ocr', startRequest)).status, 409);
      images.set(noImage, { bytes: new Uint8Array([1, 2, 3]), mime: 'image/png' });
      assert.equal((await send(noImage, '/ocr', startRequest)).status, 422);
      assert.equal((await projection(noImage).then((r) => r.json())).ocr.status, 'not_started');
      for (const [index, output] of inputs.entries()) {
        const id = await draft();
        const bytes = pngAtSize(original, original.length + 25 + index);
        const sha256 = createHash('sha256').update(bytes).digest('hex');
        const image = { bytes, mime: 'image/png' };
        fixtures.set(sha256, { image, output });
        images.set(id, image);
        await sql('update storage.objects set metadata = $1 where name = $2',
          [{ eTag: proof.etag, size: bytes.length, mimetype: image.mime }, actor + '/' + id]);
        const browser = index % 3 === 2;
        const startOptions = { method: 'POST', body: { action: 'start', version: 1 }, requestKey: 'start', browser };
        assert.equal((await send(id, '/ocr', { ...startOptions, token: 'invalid' })).status, 401);
        assert.equal((await send(id, '/ocr', { ...startOptions, requestKey: undefined })).status, 400);
        assert.equal((await send(id, '/ocr', { ...startOptions, token: 'other' })).status, 404);
        assert.equal((await projection(id, { token: 'other' })).status, 404);
        assert.equal((await projection(id).then((r) => r.json())).ocr.status, 'not_started');
        assert.equal((await send(id, '/ocr', { ...startOptions, body: { action: 'start', version: 2 } })).status, 409);
        const accepted = await send(id, '/ocr', startOptions);
        assert.equal(accepted.status, 202);
        const ticket = await accepted.json();
        assert.deepEqual(await send(id, '/ocr', startOptions).then((r) => r.json()), ticket);
        assert.equal((await projection(id).then((r) => r.json())).ocr.status, 'queued');
        assert.equal((await send(id).then((r) => r.json())).ocr, undefined);

        const expected = normalizeOcrOutput(output);
        assert.equal(await invokeWorker(), expected.status);
        const projected = await projection(id, { browser }).then((r) => r.json());
        assert.equal(projected.ocr.status, expected.status);
        assert.equal(projected.ocr.jobId, ticket.jobId);
        assert.deepEqual(projected.medicines, []);
        if (expected.status === 'draft_ready') {
          assert.deepEqual(projected.ocr.result, expected.result);
          assert.equal(projected.ocr.resultVersion, 1);
        } else {
          assert.deepEqual(projected.ocr.error, expected.error);
          assert.equal(projected.ocr.result, null);
        }
        assert.equal((await send(id, '', { method: 'PATCH', body: {
          version: 1, medicines: [{ name: 'Human edit' }],
        } })).status, 200);
        if (expected.status === 'manual_entry_required') {
          assert.equal((await send(id, '/review', { method: 'POST', body: { version: 2 } })).status, 200);
          const confirmed = await send(id, '/confirm', {
            method: 'POST', requestKey: 'manual-confirm-' + id, body: { version: 2 },
          });
          assert.equal(confirmed.status, 200);
          assert.equal((await confirmed.json()).medicines[0].name, 'Human edit');
        }
        const afterEdit = await projection(id).then((r) => r.json());
        assert.equal(afterEdit.ocr.status, 'superseded');
        assert.equal(afterEdit.ocr.result, null);
        assert.equal(afterEdit.medicines[0].name, 'Human edit');
      }

      const preflight = await handler(new Request('https://fixture.invalid/v1/drafts/' + actor + '/ocr', {
        method: 'OPTIONS', headers: { origin, 'access-control-request-method': 'POST',
          'access-control-request-headers': 'authorization,idempotency-key,content-type' },
      }));
      assert.equal(preflight.status, 204);
      assert.equal(preflight.headers.get('access-control-allow-origin'), origin);

      const id = await draft();
      const signedRead = signed('ocr_read', actor, null, { draft_id: id });
      const readProjection = (role, args) => as(role, () => scalar('select public.kan10_read_ocr($1,$2) as value', args));
      await assert.rejects(readProjection('authenticated', signedRead), { code: '42501' });
      await assert.rejects(readProjection('kan10_worker', signedRead), { code: '42501' });
      await assert.rejects(readProjection('service_role', signed('ocr_read', other, null, { draft_id: id })), { code: 'PT404' });
      await assert.rejects(readProjection('service_role', [signedRead[0], '0'.repeat(64)]), { code: 'PT403' });

      // Recover through the HTTP retry action after the automatic lease budget is exhausted.
      const { image } = fixtures.values().next().value;
      images.set(id, image);
      await sql('update storage.objects set metadata = $1 where name = $2',
        [{ eTag: proof.etag, size: image.bytes.length, mimetype: image.mime }, actor + '/' + id]);
      const opts = { method: 'POST', body: { action: 'start', version: 1 }, requestKey: 'start' };
      assert.equal((await send(id, '/ocr', opts)).status, 202);
      for (let attempt = 0; attempt < 3; attempt++) {
        const lease = await claim();
        assert.equal(await fail(lease, 'TIMEOUT'), attempt === 2 ? 'manual_entry_required' : 'queued');
        await sql('update kan10_private.ocr_jobs set next_attempt_at = clock_timestamp() where id = $1', [lease.jobId]);
      }
      assert.equal((await projection(id).then((r) => r.json())).ocr.canRetry, true);
      assert.equal((await send(id, '/ocr', { ...opts, body: { action: 'retry', version: 1 }, requestKey: 'retry' })).status, 202);
      assert.equal(await invokeWorker(), 'draft_ready');
      assert.equal((await projection(id).then((r) => r.json())).ocr.resultVersion, 2);

      // Exercise the opt-in worker through signed enqueue, real SQL and scoped polling.
      for (const scenario of ['success', 'network', 'http400', 'http401', 'http403',
        'http429', 'http500', 'grpc7', 'grpc14', 'unreadable', 'unsupported', 'changed']) {
        const id = await draft();
        images.set(id, image);
        await sql('update storage.objects set metadata = $1 where name = $2',
          [{ eTag: proof.etag, size: image.bytes.length, mimetype: image.mime }, actor + '/' + id]);
        const accepted = await send(id, '/ocr', { ...opts, requestKey: 'vision-' + scenario });
        assert.equal(accepted.status, 202);
        const ticket = await accepted.json();
        const calls = [];
        const worker = () => as('kan10_worker', () => runOcrOnce(db, {
          env: { KAN10_OCR_PROVIDER: 'google-vision' }, fixture: provider,
          storage: {
            origin: 'https://storage.invalid',
            signedUrl: async (lease) => {
              calls.push(lease);
              return 'https://storage.invalid/storage/v1/object/sign/prescription-images-v1/' +
                actor + '/' + id + '?token=synthetic';
            },
            transport: async () => new Response(scenario === 'changed' ? new Uint8Array(image.bytes.length) : image.bytes,
              { headers: { 'content-type': image.mime } }),
          },
          vision: {
            accessToken: async () => 'mock-token',
            transport: async (url, request) => {
              calls.push({ url, body: JSON.parse(request.body) });
              if (scenario.startsWith('http')) return new Response('private', { status: Number(scenario.slice(4)) });
              if (scenario.startsWith('grpc')) {
                return Response.json({ responses: [{ error: { code: Number(scenario.slice(4)), message: 'private' } }] });
              }
              if (scenario === 'network') throw new Error('sensitive upstream message');
              if (scenario === 'unreadable') return Response.json({ responses: [{}] });
              return Response.json(visionResponse('Medicine: Synthetic', [scenario === 'unsupported' ? 'fr' : 'en']));
            },
          },
        }));
        const state = await worker();
        assert.equal(calls[0].jobId, ticket.jobId);
        assert.ok(calls[0].leaseFence);
        assert.equal(calls.length, scenario === 'changed' ? 1 : 2);
        if (calls[1]) {
          assert.equal(calls[1].url, 'https://vision.googleapis.com/v1/images:annotate');
          assert.equal(calls[1].body.requests[0].image.content, Buffer.from(image.bytes).toString('base64'));
        }
        assert.equal((await projection(id, { token: 'other' })).status, 404);
        const transient = ['network', 'http429', 'http500', 'grpc14'].includes(scenario);
        if (transient) {
          assert.equal((await projection(id).then((r) => r.json())).ocr.canRetry, false);
          assert.equal(state, 'queued');
          for (let attempt = 2; attempt <= 3; attempt++) {
            await sql('update kan10_private.ocr_jobs set next_attempt_at = clock_timestamp() where id = $1', [ticket.jobId]);
            assert.equal(await worker(), attempt === 2 ? 'queued' : 'manual_entry_required');
          }
        }
        const { ocr } = await projection(id).then((r) => r.json());
        if (scenario === 'success') {
          assert.equal(state, 'draft_ready');
          assert.equal(ocr.result.rows[0].name.value, 'Synthetic');
        } else {
          assert.equal(ocr.status, 'manual_entry_required');
          const storedCode = transient ? 'PROVIDER_ERROR' : { unreadable: 'UNREADABLE_IMAGE',
            unsupported: 'UNSUPPORTED_LANGUAGE', changed: 'IMAGE_CHANGED' }[scenario] ?? 'PROVIDER_REJECTED';
          assert.equal(await scalar('select error_code as value from kan10_private.ocr_jobs where id = $1',
            [ticket.jobId]), storedCode);
          assert.equal(ocr.error.code, storedCode === 'PROVIDER_REJECTED' ? 'PROVIDER_ERROR' : storedCode);
          assert.equal(ocr.canRetry, transient);
          const replay = await send(id, '/ocr', { ...opts, requestKey: 'vision-' + scenario });
          assert.equal(replay.status, 202);
          assert.equal((await replay.json()).jobId, ticket.jobId);
          if (!transient) {
            assert.equal(state, 'manual_entry_required');
            assert.equal((await send(id, '/ocr', { ...opts, requestKey: 'fresh-' + scenario })).status, 409);
            const retry = await send(id, '/ocr', { ...opts, body: { action: 'retry', version: 1 },
              requestKey: 'retry-' + scenario });
            assert.equal(retry.status, 409);
          }
        }
      }

      const mismatch = await draft();
      images.set(mismatch, image);
      await sql('update storage.objects set metadata = $1 where name = $2',
        [{ eTag: proof.etag, size: image.bytes.length, mimetype: image.mime }, actor + '/' + mismatch]);
      assert.equal((await send(mismatch, '/ocr', opts)).status, 202);
      const digest = createHash('sha256').update(image.bytes).digest('hex');
      const incorrect = new FixtureProvider(new Map([[digest, {
        image: { ...image, bytes: new Uint8Array(image.bytes.length) }, output: readable[0],
      }]]));
      assert.equal(await as('kan10_worker', () => runFixtureOcrOnce(db, incorrect)), 'manual_entry_required');
      const rejected = await projection(mismatch).then((r) => r.json());
      assert.equal(rejected.ocr.error.code, 'IMAGE_CHANGED');
      assert.equal(rejected.ocr.result, null);
    });

    await t.test('concurrent workers accept one completion', { skip: !port && 'Requires separate PostgreSQL sessions' }, async () => {
      const id = await draft();
      await start(id);
      const lease = await claim();
      const first = await open();
      const second = await open();
      try {
        await first.query('begin; set local role kan10_worker');
        await second.query('set role kan10_worker');
        assert.equal(await scalar(completion, completionArgs(lease), first), 'draft_ready');
        const pid = await scalar('select pg_backend_pid() as value', undefined, second);
        const competing = scalar(completion, completionArgs(lease), second);
        let blocked = false;
        try {
          for (let i = 0; i < 100 && !blocked; i++) {
            blocked = await scalar('select cardinality(pg_blocking_pids($1)) > 0 as value', [pid]);
            if (!blocked) await delay(20);
          }
        } finally {
          await first.query('commit');
        }
        assert.equal(await competing, 'stale');
        assert.equal(blocked, true, 'second completion must contend on the draft lock');
      } finally {
        await Promise.all([first.close(), second.close()]);
      }
    });
  });
}
