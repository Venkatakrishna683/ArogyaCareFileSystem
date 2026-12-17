begin;

create index prescription_drafts_patient_id_idx on public.prescription_drafts (patient_id);
create index prescription_drafts_uploader_id_idx on public.prescription_drafts (uploader_id);
create index prescriptions_patient_id_idx on public.prescriptions (patient_id);
create index prescriptions_uploader_id_idx on public.prescriptions (uploader_id);

-- The existing check already protects new writes. Preserve legacy data.
do $$
begin
  if exists (select 1 from public.prescriptions where image_size_bytes > 5242880) then
    raise notice 'Legacy oversized prescriptions remain. Validate the 5 MiB constraint after approved remediation.';
  else
    alter table public.prescriptions validate constraint prescription_image_size_5_mib;
  end if;
end;
$$;

alter table public.prescription_request_results
  add column confirmation_id uuid,
  add column confirmation_proof jsonb,
  add constraint prescription_request_confirmation_reference check (
    confirmation_id is null or (operation = 'confirm' and response = '{}'::jsonb)
  );

create or replace function public.prescription_write_v3(
  p_actor_id uuid, p_operation text, p_request_key text, p_payload jsonb
) returns jsonb
language plpgsql security invoker set search_path = ''
as $function$
<<write_request>>
declare
  previous public.prescription_request_results%rowtype;
  created public.prescription_drafts%rowtype;
  result jsonb;
  canonical_payload jsonb := p_payload - 'image_proof';
  image_proof jsonb := p_payload->'image_proof';
  draft_id uuid;
  draft_version integer;
begin
  if p_actor_id is null or p_operation is null or p_operation not in ('create', 'confirm')
     or jsonb_typeof(p_payload) is distinct from 'object'
     or p_request_key is null or p_request_key !~ '^[A-Za-z0-9._:-]{1,128}$' then
    raise sqlstate 'PT400' using message = 'Invalid actor, operation, payload or idempotency key';
  end if;
  if p_operation = 'create' and canonical_payload is distinct from jsonb_build_object('patient_id', p_actor_id) then
    raise sqlstate 'PT403' using message = 'Self uploads only';
  end if;

  if p_operation = 'confirm' then
    draft_id := (p_payload->>'draft_id')::uuid;
    draft_version := (p_payload->>'version')::integer;
    if draft_id is null or draft_version is null or canonical_payload is distinct from
       jsonb_build_object('draft_id', draft_id, 'version', draft_version) then
      raise sqlstate 'PT400' using message = 'Invalid confirmation payload';
    end if;
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_actor_id::text || ':' || p_operation || ':' || p_request_key, 0
  ));
  select * into previous from public.prescription_request_results r
    where r.actor_id = p_actor_id and r.operation = p_operation and r.request_key = p_request_key;
  if found then
    -- The Edge omits proof after confirmation. A supplied different proof
    -- must fail, including on historical keys that have no recorded proof.
    if previous.request_payload is distinct from canonical_payload or
       (image_proof is not null and previous.confirmation_proof is distinct from image_proof) then
      raise sqlstate 'PT409' using message = 'Idempotency key already used for a different request';
    end if;
    if previous.confirmation_id is null then return previous.response; end if;

    select to_jsonb(p) || jsonb_build_object('medicines', (
      select coalesce(jsonb_agg(to_jsonb(m) order by m.position), '[]'::jsonb)
      from public.prescription_medicines m where m.prescription_id = p.id
    )) into result from public.prescriptions p
      where p.id = previous.confirmation_id and p.draft_id = write_request.draft_id
        and p.patient_id = p_actor_id and p.uploader_id = p_actor_id;
    if not found then raise sqlstate 'PT404' using message = 'Draft not found'; end if;
    return result;
  end if;

  if p_operation = 'create' then
    insert into public.prescription_drafts(patient_id, uploader_id)
      values (p_actor_id, p_actor_id) returning * into created;
    result := to_jsonb(created);
    insert into public.prescription_request_results(actor_id, operation, request_key, request_payload, response)
      values (p_actor_id, p_operation, p_request_key, canonical_payload, result);
  else
    -- Use the same draft lock as the inner writer, so an already-confirmed
    -- draft cannot accept a different supplied proof under a new key.
    select d.* into created from public.prescription_drafts d
      where d.id = draft_id and d.patient_id = p_actor_id and d.uploader_id = p_actor_id for update;
    if not found then raise sqlstate 'PT404' using message = 'Draft not found'; end if;
    if created.status = 'confirmed' and image_proof is not null then
      if not exists (
        select 1 from public.prescriptions p join storage.objects o
          on o.bucket_id = 'prescription-images-v1' and o.name = p.image_path
        where p.draft_id = write_request.draft_id
          and image_proof = jsonb_build_object('etag', o.metadata->>'eTag',
            'size', p.image_size_bytes, 'mime', p.image_content_type)
      ) then
        raise sqlstate 'PT409' using message = 'Upload a valid image before confirming';
      end if;
    end if;
    result := kan7_private.confirm_prescription(p_actor_id, draft_id, draft_version, image_proof);
    insert into public.prescription_request_results(
      actor_id, operation, request_key, request_payload, response, confirmation_id, confirmation_proof
    ) values (p_actor_id, p_operation, p_request_key, canonical_payload, '{}'::jsonb,
      (result->>'id')::uuid, image_proof);
  end if;
  return result;
end;
$function$;

revoke execute on function public.prescription_write_v3(uuid, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.prescription_write_v3(uuid, text, text, jsonb) to service_role;

commit;
