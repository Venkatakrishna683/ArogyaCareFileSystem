import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { readFile, readdir } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import test from 'node:test';
import { createHandler } from '../supabase/functions/v1/handler.ts';

const moduleFolder = process.env.KAN7_SQL_TEST_MODULES;
const migrations = new URL('../supabase/migrations/', import.meta.url);
const migrationFiles = (await readdir(migrations)).filter((name) => name.endsWith('.sql')).sort();
const phase1Start = migrationFiles.indexOf('20261209083030_kan7_self_only_hardening.sql');
assert(phase1Start >= 0, 'Phase 1 migration is missing');
const owner = '10000000-0000-4000-8000-000000000001';
const other = '10000000-0000-4000-8000-000000000002';
const legacyPrescription = '30000000-0000-4000-8000-000000000001';
const legacyDraft = '20000000-0000-4000-8000-000000000001';
const signingKey = 'ab'.repeat(32);
const pgPort = process.env.KAN7_LOCAL_PG_PORT;

function signed(operation, actor, key, payload, issued_at = Math.floor(Date.now() / 1000)) {
  const message = JSON.stringify({ aud: 'kan7-write-v1', actor, issued_at, operation, key, payload });
  return [message, createHmac('sha256', Buffer.from(signingKey, 'hex')).update(message).digest('hex')];
}

for (const upgrade of pgPort ? [false] : [false, true]) {
  test(`Phase 1 SQL on ${upgrade ? 'an already-applied prefix with legacy data' : 'a clean installation'}`,
    { skip: !moduleFolder && 'Set KAN7_SQL_TEST_MODULES to run embedded PostgreSQL checks' }, async () => {
    const require = createRequire(resolve(moduleFolder, 'package.json'));
    let db;
    let connect;
    if (pgPort) {
      const { Client } = require('pg');
      connect = async () => {
        const client = new Client({ host: '127.0.0.1', port: Number(pgPort), user: 'postgres',
          database: 'kan7_writer_test', password: process.env.KAN7_LOCAL_PG_PASSWORD, connectionTimeoutMillis: 5000 });
        await client.connect();
        return client;
      };
      const client = await connect();
      db = { exec: (sql) => client.query(sql), query: (sql, params) => client.query(sql, params), close: () => client.end() };
    } else {
      const { PGlite } = require('@electric-sql/pglite');
      const { pgcrypto } = require('@electric-sql/pglite/contrib/pgcrypto');
      db = new PGlite({ extensions: { pgcrypto } });
    }
    try {
      // Minimal Supabase database fixture. No Auth, Storage HTTP, or CDN service.
      await db.exec(`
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
        insert into auth.users values ('${owner}'), ('${other}');
      `);
      const apply = async (name) => db.exec(await readFile(new URL(name, migrations), 'utf8'));
      for (const migration of upgrade ? migrationFiles.slice(0, phase1Start) : migrationFiles) await apply(migration);
      if (upgrade) {
        await db.exec(`
          insert into public.prescription_drafts(id, patient_id, uploader_id, status, reviewed_version)
            values ('${legacyDraft}', '${owner}', '${owner}', 'confirmed', 1);
          insert into storage.objects values ('prescription-images-v1', '${owner}/${legacyDraft}',
            '{"size":5242881,"mimetype":"image/png","eTag":"legacy"}');
          insert into public.prescriptions(id,draft_id,patient_id,uploader_id,image_path,image_content_type,image_size_bytes)
            values ('${legacyPrescription}','${legacyDraft}','${owner}','${owner}','${owner}/${legacyDraft}','image/png',5242881);
          insert into public.prescription_request_results values ('${owner}','confirm','legacy',
            jsonb_build_object('draft_id','${legacyDraft}','version',1), '{"legacy":true}');
        `);
        for (const migration of migrationFiles.slice(phase1Start)) await apply(migration);
      }
      const rows = async (sql, params) => (await db.query(sql, params)).rows;
      const as = async (role, actor, action) => {
        await db.exec(`set role ${role}; select set_config('request.jwt.claim.sub','${actor}',false);`);
        try { return await action(); } finally { await db.exec('reset role'); }
      };
      const invoke = (arguments_) => rows('select public.kan7_write($1,$2) as result', arguments_);
      const command = (operation, actor, key, payload) => invoke(signed(operation, actor, key, payload));
      const createCommand = signed('create', owner, 'ownership', { patient_id: owner });
      await as('service_role', owner, async () => {
        await assert.rejects(invoke(createCommand), { code: 'PT503' });
      });
      await db.query('insert into kan7_private.writer_key(secret) values ($1)', [signingKey]);
      // Exercise the actual Edge WebCrypto signer against the database verifier.
      const createThroughEdge = (writerKey, key) => createHandler({
        url: 'https://fixture.invalid', anonKey: 'fixture', serviceKey: 'fixture',
        writerKey, functionSlug: 'kan7-signed-writer',
      }, async (url, options) => {
        if (url.endsWith('/auth/v1/user')) return Response.json({ id: owner, role: 'authenticated' });
        assert.equal(new URL(url).pathname, '/rest/v1/rpc/kan7_write');
        const { p_request, p_signature } = JSON.parse(options.body);
        try {
          const [written] = await as('service_role', owner, () => invoke([p_request, p_signature]));
          return Response.json(written.result);
        } catch (error) {
          if (error.code !== 'PT403') throw error;
          return Response.json({ code: error.code }, { status: 403 });
        }
      })(new Request(`https://fixture.invalid/kan7-signed-writer/patients/${owner}/drafts`, {
        method: 'POST', headers: { Authorization: 'Bearer fixture', 'Idempotency-Key': key },
      }));
      const matched = await createThroughEdge(signingKey, 'edge-matched-key');
      assert.equal(matched.status, 201);
      assert.equal((await matched.json()).patient_id, owner);
      const mismatched = await createThroughEdge('cd'.repeat(32), 'edge-mismatched-key');
      assert.equal(mismatched.status, 502);
      assert.deepEqual(await mismatched.json(), { error: 'Draft creation failed' });
      assert.deepEqual(await rows("select 1 from public.prescription_request_results where request_key='edge-mismatched-key'"), []);

      for (const role of ['anon', 'authenticated']) {
        await as(role, owner, () => assert.rejects(invoke(createCommand), { code: '42501' }));
      }
      await as('service_role', other, async () => {
        const [message, signature] = createCommand;
        await assert.rejects(invoke([message.replaceAll(owner, other), signature]), { code: 'PT403' });
        await db.query("select set_config('kan7.verified_actor',$1,false)", [other]);
        try {
          await assert.rejects(invoke([message.replaceAll(owner, other), signature]), { code: 'PT403' });
          const [signedCreate] = await invoke(createCommand);
          assert.equal(signedCreate.result.patient_id, owner);
          await assert.rejects(command('create', owner, 'forged-patient', { patient_id: other }), { code: 'PT403' });
          assert.deepEqual(await rows("select current_setting('kan7.verified_actor') as actor"), [{ actor: other }]);
        } finally {
          await db.exec('reset kan7.verified_actor');
        }
        await assert.rejects(invoke(signed('create', owner, 'expired', { patient_id: owner }, 1)), { code: 'PT403' });
        await assert.rejects(command('create', owner, 'forged-patient', { patient_id: other }), { code: 'PT403' });
        await assert.rejects(rows("select public.prescription_write_v3($1,'create','legacy',$2)",
          [owner, { patient_id: owner }]), { code: '42883' });
        await assert.rejects(rows('select kan7_private.confirm_prescription($1,$2,1,null)',
          [owner, legacyDraft]), { code: '42501' });
        await assert.rejects(rows('select * from kan7_private.writer_key'), { code: '42501' });
        await assert.rejects(rows('update public.prescription_drafts set status = status'), { code: '42501' });
        const [created] = await invoke(createCommand);
        assert.equal(created.result.patient_id, owner);
        assert.equal(created.result.uploader_id, owner);
      });
      assert.deepEqual(await rows(`
        select rolcanlogin, rolbypassrls, has_table_privilege('kan7_writer','storage.objects','SELECT') as storage_read,
          has_table_privilege('kan7_writer','public.prescription_drafts','DELETE') as draft_delete
        from pg_roles where rolname='kan7_writer'`),
      [{ rolcanlogin: false, rolbypassrls: false, storage_read: false, draft_delete: false }]);
      const write = async (id, proof, key = id, actor = owner, version = 1) =>
        as('service_role', actor, async () => (await command('confirm', actor, key,
          { draft_id: id, version, ...(proof && { image_proof: proof }) }))[0].result);
      const draft = async (patient = owner, reviewed = 1, medicines = [{ name: 'Synthetic' }]) =>
        (await rows(`insert into public.prescription_drafts(patient_id,uploader_id,reviewed_version,medicines)
          values ($1,$2,$3,$4) returning id,image_path`, [patient, owner, reviewed, JSON.stringify(medicines)]))[0];
      const insert = async (path, size, etag = '"synthetic"') => db.query(
        "insert into storage.objects values ('prescription-images-v1',$1,$2)",
        [path, { size, mimetype: 'image/png', eTag: etag }]);
      const checkUntouched = async (id) => assert.deepEqual((await rows(`
        select status, (select count(*)::int from public.prescriptions where draft_id=$1) as records,
          (select count(*)::int from public.prescription_request_results where request_payload->>'draft_id'=$1::text) as outcomes
        from public.prescription_drafts where id=$1::uuid`, [id]))[0],
        { status: 'draft', records: 0, outcomes: 0 });

      assert.equal((await rows("select public from storage.buckets where id='prescription-images-v1'"))[0].public, false);
      assert.deepEqual(await rows(`select tablename, policyname from pg_policies
        where tablename='prescription_medicines' and not ('kan7_writer' = any(roles))`),
      [{ tablename: 'prescription_medicines', policyname: 'Read medicines for visible prescriptions' }]);
      const [constraint] = await rows("select convalidated from pg_constraint where conname='prescription_image_size_5_mib'");
      assert.equal(constraint.convalidated, !upgrade);
      assert.equal((await rows("select count(*)::int as count from pg_indexes where indexname in ('prescription_drafts_patient_id_idx', 'prescription_drafts_uploader_id_idx', 'prescriptions_patient_id_idx', 'prescriptions_uploader_id_idx')"))[0].count, 4);
      if (upgrade) {
        assert.deepEqual(await rows(
          'select image_size_bytes from public.prescriptions where patient_id = $1 and id = $2',
          [owner, legacyPrescription],
        ), [{ image_size_bytes: 5242881 }]);
        assert.equal((await rows('select metadata from storage.objects'))[0].metadata.size, 5242881);
        assert.deepEqual(await write(legacyDraft, null, 'legacy'), { legacy: true });
        await assert.rejects(db.exec('alter table public.prescriptions validate constraint prescription_image_size_5_mib'),
          { code: '23514' });
      }

      const create = () => command('create', owner, 'rollback-create', { patient_id: owner });
      await db.exec('begin; set local role service_role');
      const [abortedCreate] = await create();
      await db.exec('rollback');
      assert.deepEqual(await rows('select id from public.prescription_drafts where id=$1', [abortedCreate.result.id]), []);
      await as('service_role', owner, async () => {
        const [first, second] = await Promise.all([create(), create()]);
        assert.deepEqual(first, second);
        assert.notEqual(first[0].result.id, abortedCreate.result.id);
        await assert.rejects(command('create', null, 'missing-actor', { patient_id: owner }), { code: 'PT403' });
        const unkeyed = signed('create_unkeyed', owner, null, { draft_id: '30000000-0000-4000-8000-000000000001' });
        const [draftRow] = await invoke(unkeyed);
        assert.deepEqual(await invoke(unkeyed), [draftRow]);
        const id = draftRow.result.id;
        const [edited] = await command('edit', owner, null, {
          draft_id: id, version: 1, details: { doctor_name: 'Synthetic' }, medicines: [{ name: 'Synthetic' }],
        });
        assert.equal(edited.result.version, 2);
        const [reviewed] = await command('review', owner, null, { draft_id: id, version: 2 });
        assert.equal(reviewed.result.reviewed_version, 2);

        // JSON escapes can use six bytes for each UTF-16 code unit accepted by Edge.
        const textAtLimit = '\u0001'.repeat(250);
        const medicine = {
          name: textAtLimit, dose: textAtLimit, frequency: textAtLimit,
          duration_days: 2147483647, morning: false, afternoon: false, night: false,
        };
        const medicines = Array.from({ length: 100 }, () => medicine);
        const [largeEdit] = await command('edit', owner, null, {
          draft_id: id, version: 2,
          details: { doctor_name: textAtLimit, hospital_name: textAtLimit, issue_date: '2026-12-11' },
          medicines,
        });
        assert.equal(largeEdit.result.version, 3);
        assert.deepEqual(largeEdit.result.medicines, medicines);
      });
      assert.equal((await rows("select count(*)::int as count from public.prescription_request_results where request_key='rollback-create'"))[0].count, 1);

      const mixed = await draft(other);
      for (const actor of [owner, other]) {
        await as('authenticated', actor, async () => {
          assert.deepEqual(await rows('select id from public.prescription_drafts where id=$1', [mixed.id]), []);
          await assert.rejects(insert(mixed.image_path, 72), { code: 'PT404' });
        });
        await assert.rejects(write(mixed.id, null, mixed.id, actor), { code: 'PT404' });
        await as('service_role', actor, async () => {
          for (const review of [true, false]) {
            await assert.rejects(command(review ? 'review' : 'edit', actor, null,
              { draft_id: mixed.id, version: 1 }), { code: 'PT404' });
          }
        });
      }

      for (const size of [5242879, 5242880, 5242881]) {
        const candidate = await draft();
        const proof = { etag: '"synthetic"', size, mime: 'image/png' };
        await as('authenticated', owner, () => insert(candidate.image_path, size));
        await assert.rejects(write(candidate.id, null), { code: 'PT409' });
        await assert.rejects(write(candidate.id, { ...proof, etag: '"replaced"' }), { code: 'PT409' });
        await assert.rejects(write(candidate.id, proof, candidate.id, other), { code: 'PT404' });
        await assert.rejects(write(candidate.id, proof, candidate.id, owner, 2), { code: 'PT409' });
        await checkUntouched(candidate.id);
        if (size > 5242880) {
          await assert.rejects(write(candidate.id, proof), { code: 'PT409' });
          await assert.rejects(db.query(`insert into public.prescriptions
            (draft_id,patient_id,uploader_id,image_path,image_content_type,image_size_bytes)
            values ($1,$2,$2,$3,'image/png',$4)`, [candidate.id, owner, candidate.image_path, size]),
          { code: '23514' });
          await checkUntouched(candidate.id);
          continue;
        }

        const [signedMessage, signature] = signed('confirm', owner, candidate.id,
          { draft_id: candidate.id, version: 1, image_proof: { ...proof, etag: '"other"' } });
        const altered = JSON.stringify({ ...JSON.parse(signedMessage),
          payload: { draft_id: candidate.id, version: 1, image_proof: proof } });
        await as('service_role', owner, () => assert.rejects(invoke([altered, signature]), { code: 'PT403' }));
        await checkUntouched(candidate.id);

        const saved = await write(candidate.id, proof);
        assert.equal(saved.image_size_bytes, size);
        assert.equal(saved.medicines.length, 1);
        assert.deepEqual(await write(candidate.id, null), saved);
        assert.deepEqual(await write(candidate.id, proof), saved);
        assert.deepEqual((await rows("select response, confirmation_id, confirmation_proof from public.prescription_request_results where request_key=$1",
          [candidate.id]))[0], { response: {}, confirmation_id: saved.id, confirmation_proof: proof });
        await assert.rejects(write(candidate.id, { ...proof, etag: '"replaced"' }), { code: 'PT409' });
        await assert.rejects(write(candidate.id, { ...proof, etag: '"replaced"' }, candidate.id + '-other-key'),
          { code: 'PT409' });
        await assert.rejects(write(candidate.id, null, candidate.id, owner, 2), { code: 'PT409' });
        await as('authenticated', owner, async () => {
          assert.equal((await rows('select id from public.prescription_medicines where prescription_id=$1',
            [saved.id])).length, 1);
          assert.equal((await rows('select name from storage.objects where name=$1', [candidate.image_path])).length, 1);
          await assert.rejects(command('confirm', owner, candidate.id,
            { draft_id: candidate.id, version: 1, image_proof: proof }), { code: '42501' });
        });
        await as('authenticated', other, async () => {
          assert.deepEqual(await rows('select id from public.prescription_medicines where prescription_id=$1',
            [saved.id]), []);
          assert.deepEqual(await rows('select name from storage.objects where name=$1', [candidate.image_path]), []);
        });
        await as('service_role', owner, async () => {
          await assert.rejects(db.query('update storage.objects set metadata = $1 where name = $2',
            [{ size: 1 }, candidate.image_path]), { code: '42501' });
          await assert.rejects(db.query('delete from storage.objects where name=$1', [candidate.image_path]),
            { code: '42501' });
          await assert.rejects(insert(candidate.image_path, size), { code: '42501' });
          assert.deepEqual(await rows('select metadata from storage.objects where name=$1', [candidate.image_path]),
            [{ metadata: { size, eTag: proof.etag, mimetype: proof.mime } }]);
          await assert.rejects(rows('select public.confirm_prescription_v1($1,$2,null,null)',
            [candidate.id, owner]), { code: '42883' });
          await assert.rejects(rows('select public.confirm_prescription_request_v3($1,null)', [owner]),
            { code: '42883' });
        });
      }
      const invalid = await draft(owner, 1, [{ name: 'Synthetic', duration_days: 0 }]);
      await insert(invalid.image_path, 72);
      await assert.rejects(write(invalid.id, { etag: '"synthetic"', size: 72, mime: 'image/png' }),
        { code: '23514' });
      await checkUntouched(invalid.id);

      if (connect) {
        const candidate = await draft();
        await insert(candidate.image_path, 72);
        const args = signed('confirm', owner, 'concurrent-confirm', {
          draft_id: candidate.id, version: 1, image_proof: { etag: '"synthetic"', size: 72, mime: 'image/png' },
        });
        const peer = await connect();
        try {
          const { rows: [{ pid }] } = await peer.query('select pg_backend_pid() as pid');
          await peer.query("set role service_role; set statement_timeout = '8s'");
          await db.exec('begin; set local role service_role');
          const first = await invoke(args);
          const waiting = peer.query('select public.kan7_write($1,$2) as result', args);
          // Attach a handler immediately so failures also clean up both sessions.
          waiting.catch(() => {});
          let blocked = false;
          try {
            for (let attempt = 0; attempt < 40 && !blocked; attempt++) {
              const [lock] = await rows('select cardinality(pg_blocking_pids($1)) as blockers', [pid]);
              blocked = lock.blockers === 1;
              if (!blocked) await delay(25);
            }
            assert.ok(blocked, 'The second confirmation reached the lock before the first committed');
            await db.exec('commit');
            assert.deepEqual((await waiting).rows, first);
          } finally {
            await db.exec('rollback');
            await waiting.catch(() => {});
          }
          const [counts] = await rows(`select
            (select count(*)::int from public.prescriptions where draft_id=$1) as prescriptions,
            (select count(*)::int from public.prescription_medicines where prescription_id=$2) as medicines,
            (select count(*)::int from public.prescription_request_results where request_key='concurrent-confirm') as replays`,
          [candidate.id, first[0].result.id]);
          assert.deepEqual(counts, { prescriptions: 1, medicines: 1, replays: 1 });
        } finally {
          await peer.end();
        }
      }

      if (!upgrade) {
        const confirmFirst = await draft();
        const revokeFirst = await draft();
        for (const candidate of [confirmFirst, revokeFirst]) {
          await insert(candidate.image_path, 72);
          await db.query("update public.prescription_drafts set details = '{\"hospital_name\":\"KAN7 AC7 local\"}' where id=$1",
            [candidate.id]);
        }
        for (const [name, value] of [['run_id', 'local'], ['confirm_first', confirmFirst.id],
          ['revoke_first', revokeFirst.id]]) {
          await rows('select set_config($1,$2,false)', ['kan7_fixture.' + name, value]);
        }
        // Historical AC7 fixture runs as the test administrator.
        const ac7 = await readFile(new URL('./kan7-ac7-race-fixture.sql', import.meta.url), 'utf8');
        await db.exec(ac7.replace('public.prescription_write_v3', 'kan7_private.prescription_write_v3'));
        const fixture = async (id, operation) =>
          (await rows('select kan7_ac7_fixture.race($1,$2,0) as result', [id, operation]))[0].result;
        assert.equal((await fixture(confirmFirst.id, 'confirm')).outcome, 'confirmed');
        const saved = (await rows('select id from public.prescriptions where draft_id=$1', [confirmFirst.id]))[0];
        const revocationFixture = await readFile(new URL('./kan7-revocation-fixture.sql', import.meta.url), 'utf8');
        // Execute the existing SQL assertions against embedded PostgreSQL. The
        // source fixture's psql-only isolated-host guard stays intact.
        const fixtureSql = revocationFixture.slice(revocationFixture.indexOf('begin;'),
          revocationFixture.lastIndexOf('rollback;') + 'rollback;'.length)
          .replace(":'owner_id'", "'" + owner + "'")
          .replace(":'prescription_id'", "'" + saved.id + "'");
        await db.exec(fixtureSql);
        assert.equal((await fixture(confirmFirst.id, 'revoke')).outcome, 'revoked');
        assert.equal((await fixture(revokeFirst.id, 'revoke')).outcome, 'revoked');
        assert.equal((await fixture(revokeFirst.id, 'confirm')).outcome, 'denied');
        await checkUntouched(revokeFirst.id);
      }
    } finally {
      await db.close();
    }
  });
}
