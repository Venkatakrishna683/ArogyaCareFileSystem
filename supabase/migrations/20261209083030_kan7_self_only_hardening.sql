begin;

-- Enforce the new cap on writes immediately. Validate after the legacy inventory
-- is clear or the team has approved and completed a data remediation.
alter table public.prescriptions add constraint prescription_image_size_5_mib
  check (image_size_bytes between 1 and 5242880) not valid;

alter policy "Read own drafts" on public.prescription_drafts
  using (patient_id = (select auth.uid()) and uploader_id = (select auth.uid()));
alter policy "Read own prescriptions" on public.prescriptions
  using (patient_id = (select auth.uid()) and uploader_id = (select auth.uid()));
comment on policy "Read medicines for visible prescriptions" on public.prescription_medicines
  is 'Authenticated readers inherit the parent prescription visibility through prescription RLS.';

alter policy "Upload image for own open draft" on storage.objects
  with check (
    bucket_id = 'prescription-images-v1' and exists (
      select 1 from public.prescription_drafts
      where image_path = storage.objects.name and status = 'draft'
        and patient_id = (select auth.uid()) and uploader_id = (select auth.uid())
    )
  );

create schema kan7_private;
revoke all on schema kan7_private from public, anon, authenticated;
grant usage on schema kan7_private to service_role;

-- Storage can complete an upload after its initial policy check. Serialize
-- final metadata mutations with confirmation, including privileged Storage
-- operations or previously issued upload capabilities.
create function kan7_private.guard_prescription_image() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  object_name text;
  draft public.prescription_drafts%rowtype;
begin
  if tg_op = 'UPDATE' and
     (old.bucket_id = 'prescription-images-v1' or new.bucket_id = 'prescription-images-v1') and
     (old.bucket_id, old.name) is distinct from (new.bucket_id, new.name) then
    raise sqlstate 'PT409' using message = 'Prescription images cannot be moved';
  end if;

  if tg_op = 'DELETE' then
    if old.bucket_id is distinct from 'prescription-images-v1' then return old; end if;
    object_name := old.name;
  else
    if new.bucket_id is distinct from 'prescription-images-v1' then return new; end if;
    object_name := new.name;
  end if;

  select * into draft from public.prescription_drafts where image_path = object_name for update;
  if draft.status = 'confirmed' then
    raise sqlstate 'PT409' using message = 'Confirmed prescription images are immutable';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  if draft.id is null or draft.patient_id <> draft.uploader_id then
    raise sqlstate 'PT404' using message = 'Open draft not found';
  end if;
  return new;
end;
$$;

revoke execute on function kan7_private.guard_prescription_image() from public, anon, authenticated;
create trigger kan7_guard_prescription_image
  before insert or update or delete on storage.objects
  for each row execute function kan7_private.guard_prescription_image();

create function kan7_private.confirm_prescription(
  p_actor_id uuid, p_draft_id uuid, p_version integer, p_image_proof jsonb
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  draft public.prescription_drafts%rowtype;
  saved public.prescriptions%rowtype;
  image_metadata jsonb;
  image_bytes integer;
begin
  select * into draft from public.prescription_drafts
    where id = p_draft_id and uploader_id = p_actor_id and patient_id = p_actor_id
    for update;
  if not found then raise sqlstate 'PT404' using message = 'Draft not found'; end if;
  if p_version is null or draft.version is distinct from p_version
     or draft.reviewed_version is distinct from p_version then
    raise sqlstate 'PT409' using message = 'Review the current draft version before confirming';
  end if;

  if draft.status = 'confirmed' then
    select * into strict saved from public.prescriptions where draft_id = draft.id;
  else
    -- A Storage update may already hold the object row and be waiting on the
    -- draft lock. Return a retryable conflict instead of waiting on that row.
    begin
      select metadata into image_metadata from storage.objects
        where bucket_id = 'prescription-images-v1' and name = draft.image_path
        for share nowait;
    exception when lock_not_available then
      raise sqlstate 'PT409' using message = 'Upload a valid image before confirming';
    end;
    if coalesce(image_metadata->>'size', '') !~ '^[1-9][0-9]{0,6}$'
       or coalesce(image_metadata->>'mimetype', '') not in ('image/jpeg', 'image/png', 'image/webp')
       or coalesce(image_metadata->>'eTag', '') !~ '^"[^"]+"$' then
      raise sqlstate 'PT409' using message = 'Upload a valid image before confirming';
    end if;
    image_bytes := (image_metadata->>'size')::integer;
    if image_bytes > 5242880 or p_image_proof is distinct from jsonb_build_object(
      'etag', image_metadata->>'eTag', 'size', image_bytes, 'mime', image_metadata->>'mimetype'
    ) then
      raise sqlstate 'PT409' using message = 'Upload a valid image before confirming';
    end if;

    insert into public.prescriptions (
      draft_id, patient_id, uploader_id, doctor_name, hospital_name, issue_date,
      image_path, image_content_type, image_size_bytes
    ) values (
      draft.id, draft.patient_id, draft.uploader_id, draft.details->>'doctor_name',
      draft.details->>'hospital_name', (draft.details->>'issue_date')::date,
      draft.image_path, image_metadata->>'mimetype', image_bytes
    ) returning * into saved;

    insert into public.prescription_medicines (
      prescription_id, position, name, dose, duration_days, frequency, morning, afternoon, night
    )
    select saved.id, item.ordinality, item.value->>'name', item.value->>'dose',
           (item.value->>'duration_days')::integer, item.value->>'frequency',
           (item.value->>'morning')::boolean, (item.value->>'afternoon')::boolean,
           (item.value->>'night')::boolean
    from jsonb_array_elements(draft.medicines) with ordinality as item;

    update public.prescription_drafts set status = 'confirmed' where id = draft.id;
  end if;

  return to_jsonb(saved) || jsonb_build_object('medicines', (
    select coalesce(jsonb_agg(to_jsonb(m) order by m.position), '[]'::jsonb)
    from public.prescription_medicines m where m.prescription_id = saved.id
  ));
end;
$$;

revoke execute on function kan7_private.confirm_prescription(uuid, uuid, integer, jsonb)
  from public, anon, authenticated;
grant execute on function kan7_private.confirm_prescription(uuid, uuid, integer, jsonb) to service_role;

create or replace function public.prescription_write_v3(
  p_actor_id uuid, p_operation text, p_request_key text, p_payload jsonb
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  previous public.prescription_request_results%rowtype;
  created public.prescription_drafts%rowtype;
  result jsonb;
  request_payload jsonb := p_payload - 'image_proof';
begin
  if p_operation not in ('create', 'confirm') or p_request_key is null
     or p_request_key !~ '^[A-Za-z0-9._:-]{1,128}$' then
    raise sqlstate 'PT400' using message = 'Invalid operation or idempotency key';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_actor_id::text || ':' || p_operation || ':' || p_request_key, 0
  ));
  select * into previous from public.prescription_request_results r
    where r.actor_id = p_actor_id and r.operation = p_operation and r.request_key = p_request_key;
  if found then
    if previous.request_payload is distinct from request_payload then
      raise sqlstate 'PT409' using message = 'Idempotency key already used for a different request';
    end if;
    return previous.response;
  end if;

  if p_operation = 'create' then
    if (p_payload->>'patient_id')::uuid is distinct from p_actor_id then
      raise sqlstate 'PT403' using message = 'Self uploads only';
    end if;
    insert into public.prescription_drafts(patient_id, uploader_id)
      values (p_actor_id, p_actor_id) returning * into created;
    result := to_jsonb(created);
  else
    result := kan7_private.confirm_prescription(p_actor_id, (p_payload->>'draft_id')::uuid,
      (p_payload->>'version')::integer, p_payload->'image_proof');
  end if;
  insert into public.prescription_request_results(actor_id, operation, request_key, request_payload, response)
    values (p_actor_id, p_operation, p_request_key, request_payload, result);
  return result;
end;
$$;

-- Remove the old service-role RPCs that could confirm without validated bytes.
drop function public.confirm_prescription_request_v3(uuid, jsonb);
drop function public.confirm_prescription_v1(uuid, uuid, jsonb, jsonb);

commit;
