begin;

create table public.prescription_request_results (
  actor_id uuid not null references auth.users(id) on delete cascade,
  operation text not null check (operation in ('create', 'confirm')),
  request_key text not null check (length(request_key) between 1 and 128),
  request_payload jsonb not null,
  response jsonb not null,
  primary key (actor_id, operation, request_key)
);

alter table public.prescription_request_results enable row level security;
revoke all on public.prescription_request_results from public, anon, authenticated, service_role;
grant select, insert on public.prescription_request_results to service_role;

create function public.confirm_prescription_request_v3(p_actor_id uuid, p_payload jsonb)
returns jsonb language sql security invoker set search_path = ''
as $$
  select public.confirm_prescription_v1(
    (p_payload->>'draft_id')::uuid, p_actor_id, p_payload->'details', p_payload->'medicines'
  );
$$;

revoke execute on function public.confirm_prescription_request_v3(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.confirm_prescription_request_v3(uuid, jsonb) to service_role;

create function public.prescription_write_v3(
  p_actor_id uuid, p_operation text, p_request_key text, p_payload jsonb
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  previous public.prescription_request_results%rowtype;
  created public.prescription_drafts%rowtype;
  result jsonb;
begin
  if p_operation not in ('create', 'confirm') or p_request_key is null
     or p_request_key !~ '^[A-Za-z0-9._:-]{1,128}$' then
    raise sqlstate 'PT400' using message = 'Invalid operation or idempotency key';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_actor_id::text || ':' || p_operation || ':' || p_request_key, 0
  ));
  select * into previous from public.prescription_request_results
    where actor_id = p_actor_id and operation = p_operation and request_key = p_request_key;
  if found then
    if previous.request_payload <> p_payload then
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
    result := public.confirm_prescription_request_v3(p_actor_id, p_payload);
  end if;
  insert into public.prescription_request_results(actor_id, operation, request_key, request_payload, response)
    values (p_actor_id, p_operation, p_request_key, p_payload, result);
  return result;
end;
$$;

revoke execute on function public.prescription_write_v3(uuid, text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.prescription_write_v3(uuid, text, text, jsonb) to service_role;

commit;
