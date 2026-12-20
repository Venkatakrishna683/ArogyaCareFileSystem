begin;

create schema kan10_private;
create role kan10_executor nologin noinherit nobypassrls;
create role kan10_worker nologin noinherit nobypassrls;
grant kan10_executor to postgres;
revoke all on schema kan10_private from public, anon, authenticated, service_role;
grant usage on schema kan10_private to kan10_executor, kan10_worker;
grant usage on schema public, kan7_private to kan10_executor;
grant execute on function kan7_private.verified_write(text, text),
  kan7_private.lock_image_metadata(text) to kan10_executor;

create table kan10_private.ocr_jobs (
  id uuid primary key default gen_random_uuid(),
  draft_id uuid not null references public.prescription_drafts(id),
  owner_id uuid not null references auth.users(id),
  generation integer not null check (generation > 0),
  base_version integer not null check (base_version > 0),
  image_path text not null,
  image_proof jsonb not null,
  state text not null default 'queued'
    check (state in ('queued', 'processing', 'draft_ready', 'manual_entry_required', 'superseded')),
  attempts integer not null default 0 check (attempts between 0 and 3),
  next_attempt_at timestamptz not null default clock_timestamp(),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null default clock_timestamp() + interval '15 minutes',
  lease_fence uuid,
  lease_expires_at timestamptz,
  error_code text check (error_code in ('TIMEOUT', 'PROVIDER_ERROR', 'UNREADABLE_IMAGE',
    'MALFORMED_OUTPUT', 'UNSUPPORTED_LANGUAGE', 'LEASE_EXPIRED', 'JOB_EXPIRED', 'IMAGE_CHANGED')),
  unique (draft_id, generation),
  unique (draft_id, owner_id, id),
  check ((state = 'processing' and lease_fence is not null and lease_expires_at is not null)
    or (state <> 'processing' and lease_fence is null and lease_expires_at is null))
);
create unique index ocr_one_active_generation on kan10_private.ocr_jobs(draft_id)
  where state in ('queued', 'processing');
create index ocr_due_jobs on kan10_private.ocr_jobs(next_attempt_at, id) where state = 'queued';
create index ocr_expired_leases on kan10_private.ocr_jobs(lease_expires_at, id) where state = 'processing';

create table kan10_private.ocr_results (
  job_id uuid primary key references kan10_private.ocr_jobs(id),
  result jsonb not null,
  created_at timestamptz not null default clock_timestamp()
);

create table kan10_private.ocr_start_requests (
  draft_id uuid not null,
  owner_id uuid not null,
  request_key text not null check (request_key ~ '^[A-Za-z0-9._:-]{1,128}$'),
  request_payload jsonb not null,
  job_id uuid not null,
  primary key (draft_id, owner_id, request_key),
  foreign key (draft_id, owner_id, job_id) references kan10_private.ocr_jobs(draft_id, owner_id, id)
);

alter table kan10_private.ocr_jobs enable row level security;
alter table kan10_private.ocr_results enable row level security;
alter table kan10_private.ocr_start_requests enable row level security;
revoke all on all tables in schema kan10_private from public, anon, authenticated, service_role, kan10_worker;
create policy ocr_job_executor on kan10_private.ocr_jobs to kan10_executor using (true) with check (true);
create policy ocr_result_executor on kan10_private.ocr_results to kan10_executor using (true) with check (true);
create policy ocr_start_executor on kan10_private.ocr_start_requests to kan10_executor using (true) with check (true);
grant select, insert on kan10_private.ocr_jobs, kan10_private.ocr_results,
  kan10_private.ocr_start_requests to kan10_executor;
grant update (state, attempts, next_attempt_at, lease_fence, lease_expires_at, error_code)
  on kan10_private.ocr_jobs to kan10_executor;

-- Only the restricted executor can call this helper. The privileged body has
-- one fixed query: lock the same self-owned row as edit/review/confirm.
create function kan10_private.lock_draft(p_draft uuid, p_owner uuid)
returns public.prescription_drafts language sql security definer set search_path = '' as $$
  select d from public.prescription_drafts d
    where d.id = p_draft and d.patient_id = p_owner and d.uploader_id = p_owner
    for update
$$;

create function kan10_private.image_matches(p_path text, p_proof jsonb)
returns boolean language sql security invoker set search_path = '' as $$
  select coalesce(p_proof - 'sha256' = jsonb_build_object(
    'etag', metadata->>'eTag',
    'size', case when metadata->>'size' ~ '^[1-9][0-9]{0,6}$' then (metadata->>'size')::integer end,
    'mime', metadata->>'mimetype'), false)
  from (select kan7_private.lock_image_metadata(p_path) as metadata) o
$$;

-- Reuse the exact KAN-7 verifier. Only this RPC accepts the ocr_start operation.
create function public.kan10_start_ocr(p_request text, p_signature text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  message jsonb := kan7_private.verified_write(p_request, p_signature);
  actor uuid := (message->>'actor')::uuid;
  payload jsonb := message->'payload';
  draft_id uuid;
  start_key text := message->>'key';
  proof jsonb := payload->'image_proof';
  draft public.prescription_drafts;
  prior kan10_private.ocr_start_requests;
  latest kan10_private.ocr_jobs;
  job_id uuid;
begin
  if message->>'operation' is distinct from 'ocr_start' then
    raise sqlstate 'PT403' using message = 'Invalid OCR authorization';
  end if;
  if start_key is null or start_key !~ '^[A-Za-z0-9._:-]{1,128}$'
    or jsonb_typeof(payload) is distinct from 'object'
    or coalesce(payload->>'version', '') !~ '^[1-9][0-9]{0,9}$'
    or coalesce(payload->>'action', '') not in ('start', 'retry')
    or jsonb_typeof(proof) is distinct from 'object'
    or coalesce(proof->>'sha256', '') !~ '^[0-9a-f]{64}$'
    or coalesce(proof->>'etag', '') !~ '^"[^"]{1,126}"$'
    or coalesce(proof->>'size', '') !~ '^[1-9][0-9]{0,6}$'
    or coalesce(proof->>'mime', '') not in ('image/png', 'image/jpeg', 'image/webp')
  then raise sqlstate 'PT400' using message = 'Invalid OCR request'; end if;
  draft_id := (payload->>'draft_id')::uuid;
  if draft_id is null or (proof->>'size')::integer > 5242880
    or (payload->>'version')::bigint > 2147483647
    or payload is distinct from jsonb_build_object('draft_id', draft_id,
      'version', (payload->>'version')::integer, 'action', payload->>'action', 'image_proof', proof)
  then raise sqlstate 'PT400' using message = 'Invalid OCR request'; end if;

  draft := kan10_private.lock_draft(draft_id, actor);
  if draft.id is null then raise sqlstate 'PT404' using message = 'Draft not found'; end if;
  select r.* into prior from kan10_private.ocr_start_requests r
    where r.draft_id = draft.id and r.owner_id = actor and r.request_key = start_key;
  if found then
    if prior.request_payload is distinct from payload then
      raise sqlstate 'PT409' using message = 'OCR request key conflict';
    end if;
    return prior.job_id;
  end if;
  if draft.status <> 'draft' or draft.reviewed_version is not null
    or draft.version <> (payload->>'version')::integer
    or not kan10_private.image_matches(draft.image_path, proof)
  then raise sqlstate 'PT409' using message = 'Draft or validated image changed'; end if;

  select j.* into latest from kan10_private.ocr_jobs j where j.draft_id = draft.id
    order by j.generation desc limit 1 for update;
  if latest.base_version = draft.version and latest.image_proof = proof
    and (latest.state in ('queued', 'processing')
      or (latest.state = 'draft_ready' and payload->>'action' = 'start')) then
    job_id := latest.id;
  else
    if (payload->>'action' = 'retry' and
          (latest.state is distinct from 'manual_entry_required'
           or latest.error_code not in ('TIMEOUT', 'PROVIDER_ERROR', 'LEASE_EXPIRED', 'JOB_EXPIRED')))
      or (payload->>'action' = 'start' and latest.state = 'manual_entry_required'
          and latest.base_version = draft.version and latest.image_proof = proof)
    then raise sqlstate 'PT409' using message = 'OCR retry is not available'; end if;
    if latest.state in ('queued', 'processing') then
      update kan10_private.ocr_jobs set state = 'superseded', lease_fence = null, lease_expires_at = null
        where id = latest.id;
    end if;
    insert into kan10_private.ocr_jobs(draft_id, owner_id, generation, base_version, image_path, image_proof)
      values (draft.id, actor, coalesce(latest.generation, 0) + 1, draft.version, draft.image_path, proof)
      returning id into job_id;
  end if;

  insert into kan10_private.ocr_start_requests values (draft.id, actor, start_key, payload, job_id);
  return job_id;
end;
$$;

-- Claim only takes job locks. Finalization and enqueue take draft then job.
create function kan10_private.claim_ocr()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  job kan10_private.ocr_jobs;
  now_at timestamptz := clock_timestamp();
begin
  select j.* into job from kan10_private.ocr_jobs j
    where (j.state = 'queued' and (j.next_attempt_at <= now_at or j.expires_at <= now_at))
      or (j.state = 'processing' and j.lease_expires_at <= now_at)
    order by case when j.state = 'queued' then least(j.next_attempt_at, j.expires_at)
      else j.lease_expires_at end, j.id
    limit 1 for update skip locked;
  if not found then return null; end if;

  if job.expires_at <= now_at or job.attempts >= 3 then
    update kan10_private.ocr_jobs set state = 'manual_entry_required',
      error_code = case when job.expires_at <= now_at then 'JOB_EXPIRED' else 'LEASE_EXPIRED' end,
      lease_fence = null, lease_expires_at = null where id = job.id;
    return null;
  end if;

  update kan10_private.ocr_jobs set state = 'processing', attempts = attempts + 1,
    lease_fence = gen_random_uuid(), lease_expires_at = least(expires_at, now_at + interval '60 seconds')
    where id = job.id returning * into job;
  return jsonb_build_object('jobId', job.id, 'generation', job.generation,
    'attempt', job.attempts, 'leaseFence', job.lease_fence, 'leaseExpiresAt', job.lease_expires_at,
    'imagePath', job.image_path, 'imageProof', job.image_proof);
end;
$$;

create function kan10_private.finish_ocr(p_job uuid, p_fence uuid, p_sha256 text,
  p_result jsonb, p_error text)
returns text language plpgsql security invoker set search_path = '' as $$
declare
  job kan10_private.ocr_jobs;
  draft public.prescription_drafts;
  eligible boolean;
  now_at timestamptz;
  next_state text;
begin
  -- Discover the immutable parent without acquiring the job lock.
  select j.* into job from kan10_private.ocr_jobs j where j.id = p_job;
  if not found or job.state <> 'processing' or job.lease_fence is distinct from p_fence
    or job.lease_expires_at <= clock_timestamp() then return 'stale'; end if;
  draft := kan10_private.lock_draft(job.draft_id, job.owner_id);
  select j.* into job from kan10_private.ocr_jobs j where j.id = p_job for update;
  now_at := clock_timestamp();
  if job.state <> 'processing' or job.lease_fence is distinct from p_fence
    or job.lease_expires_at <= now_at then return 'stale'; end if;

  eligible := draft.id is not null and draft.status = 'draft'
    and draft.reviewed_version is null and draft.version = job.base_version
    and draft.image_path = job.image_path and not exists (
      select 1 from kan10_private.ocr_jobs j where j.draft_id = job.draft_id and j.generation > job.generation
    );
  if not eligible then
    next_state := 'superseded';
    p_error := null;
  elsif p_error is not null then
    if p_error not in ('TIMEOUT', 'PROVIDER_ERROR', 'UNREADABLE_IMAGE',
      'MALFORMED_OUTPUT', 'UNSUPPORTED_LANGUAGE', 'IMAGE_CHANGED') then
      raise sqlstate 'PT400' using message = 'Invalid OCR failure code';
    end if;
    next_state := case when p_error in ('TIMEOUT', 'PROVIDER_ERROR') and job.attempts < 3
      then 'queued' else 'manual_entry_required' end;
  elsif p_sha256 is distinct from job.image_proof->>'sha256'
      or not kan10_private.image_matches(job.image_path, job.image_proof) then
    next_state := 'manual_entry_required';
    p_error := 'IMAGE_CHANGED';
  else
    -- The trusted worker must normalize with the shared adapter before calling.
    -- This boundary also rejects oversized or invalid top-level envelopes.
    if jsonb_typeof(p_result) is distinct from 'object'
      or octet_length(p_result::text) > 524288
      or p_result - array['schemaVersion', 'sourceLanguage', 'rows'] <> '{}'::jsonb
      or p_result->'schemaVersion' is distinct from '1'::jsonb
      or coalesce(p_result->>'sourceLanguage', '') not in ('en', 'te', 'hi', 'kn', 'unknown')
      or jsonb_typeof(p_result->'rows') is distinct from 'array'
    then raise sqlstate 'PT400' using message = 'Invalid OCR result'; end if;
    if jsonb_array_length(p_result->'rows') not between 1 and 100 then
      raise sqlstate 'PT400' using message = 'Invalid OCR row count';
    end if;
    insert into kan10_private.ocr_results(job_id, result) values (job.id, p_result);
    next_state := 'draft_ready';
  end if;

  update kan10_private.ocr_jobs set state = next_state, error_code = p_error,
    lease_fence = null, lease_expires_at = null,
    next_attempt_at = now_at + make_interval(secs => (5 << (job.attempts - 1)) + floor(random() * 5)::integer)
    where id = job.id;
  return next_state;
end;
$$;

create function kan10_private.complete_ocr(p_job uuid, p_fence uuid, p_sha256 text, p_result jsonb)
returns text language sql security definer set search_path = '' as $$
  select kan10_private.finish_ocr(p_job, p_fence, p_sha256, p_result, null)
$$;

create function kan10_private.fail_ocr(p_job uuid, p_fence uuid, p_error text)
returns text language plpgsql security definer set search_path = '' as $$
begin
  if p_error is null then raise sqlstate 'PT400' using message = 'OCR failure code required'; end if;
  return kan10_private.finish_ocr(p_job, p_fence, null, null, p_error);
end;
$$;

revoke all on all functions in schema kan10_private from public, anon, authenticated, service_role, kan10_worker;
revoke all on function public.kan10_start_ocr(text, text) from public, anon, authenticated, service_role;
grant execute on function kan10_private.lock_draft(uuid, uuid), kan10_private.image_matches(text, jsonb),
  kan10_private.finish_ocr(uuid, uuid, text, jsonb, text) to kan10_executor;
grant create on schema kan10_private, public to kan10_executor;
alter function public.kan10_start_ocr(text, text) owner to kan10_executor;
alter function kan10_private.claim_ocr() owner to kan10_executor;
alter function kan10_private.complete_ocr(uuid, uuid, text, jsonb) owner to kan10_executor;
alter function kan10_private.fail_ocr(uuid, uuid, text) owner to kan10_executor;
revoke create on schema kan10_private, public from kan10_executor;
grant execute on function public.kan10_start_ocr(text, text) to service_role;
grant execute on function kan10_private.claim_ocr(), kan10_private.complete_ocr(uuid, uuid, text, jsonb),
  kan10_private.fail_ocr(uuid, uuid, text) to kan10_worker;

commit;
