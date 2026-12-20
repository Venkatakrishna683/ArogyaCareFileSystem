begin;

-- Keep rejected requests outside both automatic and explicit retry allowlists.
alter table kan10_private.ocr_jobs
  drop constraint ocr_jobs_error_code_check,
  add constraint ocr_jobs_error_code_check check (error_code in (
    'TIMEOUT', 'PROVIDER_ERROR', 'PROVIDER_REJECTED', 'UNREADABLE_IMAGE',
    'MALFORMED_OUTPUT', 'UNSUPPORTED_LANGUAGE', 'LEASE_EXPIRED', 'JOB_EXPIRED', 'IMAGE_CHANGED'
  ));

create or replace function kan10_private.finish_ocr(p_job uuid, p_fence uuid, p_sha256 text,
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
    if p_error not in ('TIMEOUT', 'PROVIDER_ERROR', 'PROVIDER_REJECTED', 'UNREADABLE_IMAGE',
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

-- Preserve the public error enum while deriving canRetry from the internal code.
create or replace function public.kan10_read_ocr(p_request text, p_signature text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  message jsonb := kan7_private.verified_write(p_request, p_signature);
  actor uuid := (message->>'actor')::uuid;
  payload jsonb := message->'payload';
  draft_id uuid;
  draft public.prescription_drafts;
  job kan10_private.ocr_jobs;
  projection_state text;
  accepted_result jsonb;
begin
  if message->>'operation' is distinct from 'ocr_read' then
    raise sqlstate 'PT403' using message = 'Invalid OCR authorization';
  end if;
  draft_id := (payload->>'draft_id')::uuid;
  if draft_id is null or payload is distinct from jsonb_build_object('draft_id', draft_id) then
    raise sqlstate 'PT400' using message = 'Invalid OCR request';
  end if;
  draft := kan10_private.lock_draft(draft_id, actor);
  if draft.id is null then raise sqlstate 'PT404' using message = 'Draft not found'; end if;

  select j.* into job from kan10_private.ocr_jobs j
    where j.draft_id = draft.id and j.owner_id = actor order by j.generation desc limit 1;
  projection_state := coalesce(job.state, 'not_started');
  if job.id is not null and job.state <> 'superseded' then
    if draft.status <> 'draft' or draft.reviewed_version is not null or job.base_version <> draft.version
      or job.image_path <> draft.image_path or not kan10_private.image_matches(draft.image_path, job.image_proof)
    then
      projection_state := 'superseded';
    elsif job.state = 'draft_ready' then
      select r.result into strict accepted_result from kan10_private.ocr_results r where r.job_id = job.id;
    end if;
  end if;

  return to_jsonb(draft) || jsonb_build_object('ocr', jsonb_build_object(
    'status', projection_state, 'jobId', job.id, 'generation', job.generation,
    'baseDraftVersion', job.base_version,
    'resultVersion', case when accepted_result is not null then job.generation end,
    'result', accepted_result,
    'canRetry', coalesce(projection_state = 'manual_entry_required' and job.error_code in
      ('TIMEOUT', 'PROVIDER_ERROR', 'LEASE_EXPIRED', 'JOB_EXPIRED'), false),
    'error', case when projection_state = 'manual_entry_required' and job.error_code is not null
      then jsonb_build_object('code', case when job.error_code = 'PROVIDER_REJECTED'
        then 'PROVIDER_ERROR' else job.error_code end) end
  ));
end;
$$;

commit;
