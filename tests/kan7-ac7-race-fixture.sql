-- Isolated KAN-7 only. Set kan7_fixture.run_id and both staged draft IDs in
-- the same SQL batch before executing this file. Remove all fixture DDL after the run.
begin;
set local lock_timeout = '3s';

create schema kan7_ac7_fixture;
revoke all on schema kan7_ac7_fixture from public, anon, authenticated;
grant usage on schema kan7_ac7_fixture to authenticated;

create table kan7_ac7_fixture.grants (
  draft_id uuid primary key,
  image_path text not null unique,
  actor uuid not null,
  version integer not null,
  active boolean not null default true
);
revoke all on kan7_ac7_fixture.grants from public, anon, authenticated;

insert into kan7_ac7_fixture.grants(draft_id,image_path,actor,version)
select d.id,d.image_path,d.patient_id,d.version
from public.prescription_drafts d
join storage.objects s on s.name=d.image_path and s.bucket_id='prescription-images-v1'
where d.id in (
  current_setting('kan7_fixture.confirm_first')::uuid,
  current_setting('kan7_fixture.revoke_first')::uuid
)
and d.patient_id=d.uploader_id
and d.status='draft'
and d.reviewed_version=d.version
and d.details->>'hospital_name'='KAN7 AC7 '||current_setting('kan7_fixture.run_id');

do $$
begin
  if (select count(*) from kan7_ac7_fixture.grants) <> 2 then
    raise exception 'Expected two tagged and staged synthetic drafts';
  end if;
end;
$$;

-- This restrictive policy overlays existing owner RLS only for the two fixture rows.
create function kan7_ac7_fixture.visible(p_draft uuid,p_path text)
returns boolean language sql stable security definer set search_path=''
as $$
  select coalesce((
    select g.active and g.actor=(select auth.uid())
    from kan7_ac7_fixture.grants g where g.draft_id=p_draft or g.image_path=p_path
  ),true)
$$;
revoke all on function kan7_ac7_fixture.visible(uuid,text) from public, anon, authenticated;
grant execute on function kan7_ac7_fixture.visible(uuid,text) to authenticated;

create policy kan7_ac7_fixture_prescription on public.prescriptions
  as restrictive for select to authenticated
  using (kan7_ac7_fixture.visible(draft_id,null));
create policy kan7_ac7_fixture_image on storage.objects
  as restrictive for select to authenticated
  using (bucket_id <> 'prescription-images-v1' or kan7_ac7_fixture.visible(null,name));

-- Private test wrapper. It shares the grant-row lock across confirmation and
-- revocation. Production confirmation remains callable only via its existing contract.
create function kan7_ac7_fixture.race(p_draft uuid,p_operation text,p_hold_seconds integer)
returns jsonb language plpgsql set search_path=''
as $$
declare
  requested_at timestamptz := clock_timestamp();
  locked_at timestamptz;
  fixture kan7_ac7_fixture.grants%rowtype;
  outcome text;
  saved jsonb;
  image_proof jsonb;
begin
  if p_operation not in ('confirm','revoke') or p_hold_seconds not between 0 and 15 then
    raise exception 'Invalid fixture operation';
  end if;
  select * into strict fixture from kan7_ac7_fixture.grants where draft_id=p_draft for update;
  locked_at := clock_timestamp();
  perform pg_sleep(p_hold_seconds);
  if p_operation='revoke' then
    update kan7_ac7_fixture.grants set active=false where draft_id=p_draft;
    outcome:='revoked';
  elsif not fixture.active then
    outcome:='denied';
  else
    -- Synthetic fixture only. The real route obtains proof by validating downloaded bytes.
    select jsonb_build_object('etag', metadata->>'eTag', 'size', (metadata->>'size')::integer,
      'mime', metadata->>'mimetype') into strict image_proof
      from storage.objects where bucket_id = 'prescription-images-v1' and name = fixture.image_path;
    saved:=public.prescription_write_v3(fixture.actor, 'confirm', 'fixture:' || p_draft::text,
      jsonb_build_object('draft_id',p_draft,'version',fixture.version,'image_proof',image_proof));
    outcome:='confirmed';
  end if;
  return jsonb_build_object('backend_pid',pg_backend_pid(),'requested_at',requested_at,
    'locked_at',locked_at,'finished_at',clock_timestamp(),'outcome',outcome,
    'medicine_count',jsonb_array_length(saved->'medicines'));
end;
$$;
revoke all on function kan7_ac7_fixture.race(uuid,text,integer) from public, anon, authenticated;
commit;
