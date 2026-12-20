begin;

create or replace function public.kan10_start_ocr(p_request text, p_signature text)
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
  -- Same-key replay was handled above. A fresh retry must match the current
  -- manual-entry projection, before any active job can be coalesced.
  if payload->>'action' = 'retry' and (
    latest.state is distinct from 'manual_entry_required'
    or latest.owner_id is distinct from actor
    or latest.base_version is distinct from draft.version
    or latest.image_path is distinct from draft.image_path
    or latest.image_proof is distinct from proof
    or latest.error_code is null
    or latest.error_code not in ('TIMEOUT', 'PROVIDER_ERROR', 'LEASE_EXPIRED', 'JOB_EXPIRED')
  ) then raise sqlstate 'PT409' using message = 'OCR retry is not available'; end if;

  if latest.base_version = draft.version and latest.image_proof = proof
    and (latest.state in ('queued', 'processing')
      or (latest.state = 'draft_ready' and payload->>'action' = 'start')) then
    job_id := latest.id;
  else
    if payload->>'action' = 'start' and latest.state = 'manual_entry_required'
      and latest.base_version = draft.version and latest.image_proof = proof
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

commit;
