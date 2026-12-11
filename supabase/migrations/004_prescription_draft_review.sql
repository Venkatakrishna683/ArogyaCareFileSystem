begin;

alter table public.prescription_drafts
  add column version integer not null default 1 check (version > 0),
  add column reviewed_version integer check (reviewed_version = version),
  add column review_state text generated always as (
    case when status = 'confirmed' then 'confirmed'
         when reviewed_version is not null then 'reviewed'
         else 'editing' end
  ) stored,
  add column details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
  add column medicines jsonb not null default '[]'::jsonb
    check (jsonb_typeof(medicines) = 'array' and jsonb_array_length(medicines) <= 100);

create function public.change_prescription_draft_v3(
  p_actor_id uuid, p_draft_id uuid, p_version integer, p_review boolean,
  p_details jsonb, p_medicines jsonb
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  draft public.prescription_drafts%rowtype;
begin
  select * into draft from public.prescription_drafts where id = p_draft_id
    and patient_id = p_actor_id and uploader_id = p_actor_id for update;
  if not found then raise sqlstate 'PT404' using message = 'Draft not found'; end if;
  if draft.status <> 'draft' or draft.version is distinct from p_version then
    raise sqlstate 'PT409' using message = 'Draft changed or already confirmed';
  end if;
  if p_review then
    update public.prescription_drafts set reviewed_version = version
      where id = p_draft_id returning * into draft;
  else
    update public.prescription_drafts set version = version + 1, reviewed_version = null,
      details = p_details, medicines = p_medicines
      where id = p_draft_id returning * into draft;
  end if;
  return to_jsonb(draft);
end;
$$;

revoke execute on function public.change_prescription_draft_v3(uuid, uuid, integer, boolean, jsonb, jsonb)
  from public, anon, authenticated;
grant execute on function public.change_prescription_draft_v3(uuid, uuid, integer, boolean, jsonb, jsonb)
  to service_role;

create or replace function public.confirm_prescription_request_v3(p_actor_id uuid, p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  draft public.prescription_drafts%rowtype;
  expected_version integer := (p_payload->>'version')::integer;
begin
  select * into draft from public.prescription_drafts where id = (p_payload->>'draft_id')::uuid
    and patient_id = p_actor_id and uploader_id = p_actor_id for update;
  if not found then raise sqlstate 'PT404' using message = 'Draft not found'; end if;
  if draft.version is distinct from expected_version
     or draft.reviewed_version is distinct from expected_version then
    raise sqlstate 'PT409' using message = 'Review the current draft version before confirming';
  end if;
  return public.confirm_prescription_v1(draft.id, p_actor_id, draft.details, draft.medicines);
end;
$$;

commit;
