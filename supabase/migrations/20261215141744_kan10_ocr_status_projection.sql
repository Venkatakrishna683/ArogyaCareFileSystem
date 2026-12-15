begin;

-- Use the same signed actor and the same draft lock as the enqueue path.
-- Returning the draft and its OCR view together prevents mixed-version reads.
create function public.kan10_read_ocr(p_request text, p_signature text)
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
      then jsonb_build_object('code', job.error_code) end
  ));
end;
$$;

revoke all on function public.kan10_read_ocr(text, text) from public, anon, authenticated, service_role, kan10_worker;
grant create on schema public to kan10_executor;
alter function public.kan10_read_ocr(text, text) owner to kan10_executor;
revoke create on schema public from kan10_executor;
grant execute on function public.kan10_read_ocr(text, text) to service_role;

commit;
