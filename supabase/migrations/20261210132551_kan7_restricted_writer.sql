begin;

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

do $$
begin
  if to_regprocedure('extensions.hmac(bytea,bytea,text)') is null then
    raise exception 'KAN-7 requires pgcrypto in the extensions schema';
  end if;
  -- Check the privileges used by the managed Storage helper without locking a row.
  perform metadata from storage.objects where false for share nowait;
end;
$$;

create role kan7_writer nologin noinherit nobypassrls;
grant kan7_writer to postgres;
grant usage on schema public, kan7_private to kan7_writer;

-- Provision one random 32-byte hex key separately through the database administrator.
create table kan7_private.writer_key (
  singleton boolean primary key default true check (singleton),
  secret text not null check (secret ~ '^[0-9a-f]{64}$')
);
alter table kan7_private.writer_key enable row level security;
revoke all on kan7_private.writer_key from public, anon, authenticated, service_role, kan7_writer;

create function kan7_private.verified_write(p_request text, p_signature text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  secret_key text;
  expected bytea;
  provided bytea;
  difference integer := 0;
  body jsonb;
  issued bigint;
  current_time_seconds bigint := floor(extract(epoch from clock_timestamp()));
begin
  -- Allow the full Edge edit contract, including six-byte JSON escapes in
  -- 100 medicines with three 250-code-unit text fields each.
  if p_request is null or octet_length(p_request) > 524288 or
     p_signature is null or p_signature !~ '^[0-9a-f]{64}$' then
    raise sqlstate 'PT403' using message = 'Invalid write authorization';
  end if;
  select secret into secret_key from kan7_private.writer_key where singleton;
  if not found then raise sqlstate 'PT503' using message = 'Write authorization unavailable'; end if;

  expected := extensions.hmac(convert_to(p_request, 'UTF8'), decode(secret_key, 'hex'), 'sha256');
  provided := decode(p_signature, 'hex');
  for i in 0..31 loop
    difference := difference | (get_byte(expected, i) # get_byte(provided, i));
  end loop;
  if difference <> 0 then raise sqlstate 'PT403' using message = 'Invalid write authorization'; end if;

  body := p_request::jsonb;
  issued := (body->>'issued_at')::bigint;
  if body->>'aud' is distinct from 'kan7-write-v1' or issued is null or
     issued < current_time_seconds - 60 or issued > current_time_seconds + 5 or body->>'actor' is null then
    raise sqlstate 'PT403' using message = 'Invalid write authorization';
  end if;
  return body;
end;
$$;
revoke all on function kan7_private.verified_write(text, text) from public, anon, authenticated, service_role;
grant execute on function kan7_private.verified_write(text, text) to kan7_writer;

-- Retain the Storage row lock without giving the writer any managed-table ACL.
create function kan7_private.lock_image_metadata(p_path text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  image_metadata jsonb;
begin
  select metadata into image_metadata from storage.objects
    where bucket_id = 'prescription-images-v1' and name = p_path for share nowait;
  return image_metadata;
exception when lock_not_available then
  raise sqlstate 'PT409' using message = 'Upload a valid image before confirming';
end;
$$;
revoke all on function kan7_private.lock_image_metadata(text) from public, anon, authenticated, service_role;
grant execute on function kan7_private.lock_image_metadata(text) to kan7_writer;

create function kan7_private.writer_actor()
returns uuid language sql stable set search_path = ''
as $$ select nullif(current_setting('kan7.verified_actor', true), '')::uuid $$;
revoke all on function kan7_private.writer_actor() from public, anon, authenticated, service_role;

grant select, insert (id, patient_id, uploader_id), update (status, version, reviewed_version, details, medicines)
  on public.prescription_drafts to kan7_writer;
grant select, insert (draft_id, patient_id, uploader_id, doctor_name, hospital_name, issue_date,
  image_path, image_content_type, image_size_bytes) on public.prescriptions to kan7_writer;
grant select, insert (prescription_id, position, name, dose, duration_days, frequency, morning, afternoon, night)
  on public.prescription_medicines to kan7_writer;
grant select, insert (actor_id, operation, request_key, request_payload, response, confirmation_id, confirmation_proof)
  on public.prescription_request_results to kan7_writer;
grant execute on function kan7_private.writer_actor() to kan7_writer;

create policy kan7_writer_read_draft on public.prescription_drafts for select to kan7_writer
  using (patient_id = (select kan7_private.writer_actor()) and uploader_id = patient_id);
create policy kan7_writer_create_draft on public.prescription_drafts for insert to kan7_writer
  with check (patient_id = (select kan7_private.writer_actor()) and uploader_id = patient_id);
create policy kan7_writer_update_draft on public.prescription_drafts for update to kan7_writer
  using (patient_id = (select kan7_private.writer_actor()) and uploader_id = patient_id)
  with check (patient_id = (select kan7_private.writer_actor()) and uploader_id = patient_id);
create policy kan7_writer_read_prescription on public.prescriptions for select to kan7_writer
  using (patient_id = (select kan7_private.writer_actor()) and uploader_id = patient_id);
create policy kan7_writer_create_prescription on public.prescriptions for insert to kan7_writer
  with check (patient_id = (select kan7_private.writer_actor()) and uploader_id = patient_id);
create policy kan7_writer_read_medicine on public.prescription_medicines for select to kan7_writer
  using (exists (select 1 from public.prescriptions p where p.id = prescription_id));
create policy kan7_writer_create_medicine on public.prescription_medicines for insert to kan7_writer
  with check (exists (select 1 from public.prescriptions p where p.id = prescription_id));
create policy kan7_writer_read_replay on public.prescription_request_results for select to kan7_writer
  using (actor_id = (select kan7_private.writer_actor()));
create policy kan7_writer_create_replay on public.prescription_request_results for insert to kan7_writer
  with check (actor_id = (select kan7_private.writer_actor()));

alter function public.prescription_write_v3(uuid, text, text, jsonb) set schema kan7_private;
alter function public.change_prescription_draft_v3(uuid, uuid, integer, boolean, jsonb, jsonb) set schema kan7_private;

create or replace function kan7_private.confirm_prescription(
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
    image_metadata := kan7_private.lock_image_metadata(draft.image_path);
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

create or replace function kan7_private.prescription_write_v3(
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
        select 1 from public.prescriptions p
        cross join lateral (select kan7_private.lock_image_metadata(p.image_path) as metadata) o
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

revoke all on function kan7_private.prescription_write_v3(uuid, text, text, jsonb),
  kan7_private.change_prescription_draft_v3(uuid, uuid, integer, boolean, jsonb, jsonb),
  kan7_private.confirm_prescription(uuid, uuid, integer, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function kan7_private.prescription_write_v3(uuid, text, text, jsonb),
  kan7_private.change_prescription_draft_v3(uuid, uuid, integer, boolean, jsonb, jsonb),
  kan7_private.confirm_prescription(uuid, uuid, integer, jsonb) to kan7_writer;
revoke usage on schema kan7_private from service_role;
revoke all on public.prescription_drafts, public.prescriptions, public.prescription_medicines,
  public.prescription_request_results from service_role;

create function public.kan7_write(p_request text, p_signature text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  message jsonb := kan7_private.verified_write(p_request, p_signature);
  actor uuid := (message->>'actor')::uuid;
  operation text := message->>'operation';
  payload jsonb := message->'payload';
  prior_actor text := current_setting('kan7.verified_actor', true);
  result jsonb;
  draft_id uuid;
  created public.prescription_drafts%rowtype;
begin
  perform set_config('kan7.verified_actor', actor::text, true);
  case operation
    when 'create', 'confirm' then
      result := kan7_private.prescription_write_v3(actor, operation, message->>'key', payload);
    when 'create_unkeyed' then
      -- Retransmission of the exact signed request cannot create a second row.
      draft_id := (payload->>'draft_id')::uuid;
      insert into public.prescription_drafts(id, patient_id, uploader_id)
        values (draft_id, actor, actor) on conflict (id) do nothing returning * into created;
      if not found then
        select * into strict created from public.prescription_drafts where id = draft_id;
      end if;
      result := to_jsonb(created);
    when 'edit', 'review' then
      result := kan7_private.change_prescription_draft_v3(actor, (payload->>'draft_id')::uuid,
        (payload->>'version')::integer, operation = 'review', payload->'details', payload->'medicines');
    else
      raise sqlstate 'PT400' using message = 'Invalid write operation';
  end case;
  -- Successful calls restore the caller's setting. An error rolls back the
  -- transaction-local change along with the failed statement or savepoint.
  perform set_config('kan7.verified_actor', coalesce(prior_actor, ''), true);
  return result;
end;
$$;

revoke all on function public.kan7_write(text, text) from public, anon, authenticated, service_role;
-- PostgreSQL requires the new owner to have CREATE during ownership transfer.
grant create on schema public to kan7_writer;
alter function public.kan7_write(text, text) owner to kan7_writer;
revoke create on schema public from kan7_writer;
grant execute on function public.kan7_write(text, text) to service_role;

commit;
