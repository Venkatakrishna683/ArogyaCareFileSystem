-- psql only. Use a direct connection to the isolated KAN-7 project.
-- Set owner_id and prescription_id to values from the same synthetic run.
\set ON_ERROR_STOP on
select :'HOST' = 'db.amnjhasquvkascwdjkqf.supabase.co' as isolated_host \gset
\if :isolated_host
\else
  \echo Use the direct isolated KAN-7 database host.
  \quit
\endif

begin;
set local lock_timeout = '2s';
set local statement_timeout = '15s';
select set_config('request.jwt.claim.sub', (:'owner_id'::uuid)::text, true),
       set_config('kan7_fixture.prescription_id', (:'prescription_id'::uuid)::text, true);

create policy kan7_fixture_revoke on public.prescriptions
  as restrictive for select to authenticated using (
    current_setting('kan7_fixture.revoked', true) is distinct from 'yes'
    or id <> current_setting('kan7_fixture.prescription_id')::uuid
  );

set local role authenticated;
do $$
begin
  if not exists (select 1 from public.prescriptions where id = current_setting('kan7_fixture.prescription_id')::uuid and patient_id = auth.uid() and uploader_id = auth.uid()) then
    raise exception 'Expected a visible self-upload from the synthetic fixture';
  end if;
  if not exists (select 1 from public.prescription_medicines where prescription_id = current_setting('kan7_fixture.prescription_id')::uuid) then
    raise exception 'Expected a visible synthetic medicine row';
  end if;
end $$;

set local kan7_fixture.revoked = 'yes';
do $$
begin
  if exists (select 1 from public.prescriptions where id = current_setting('kan7_fixture.prescription_id')::uuid)
     or exists (select 1 from public.prescription_medicines where prescription_id = current_setting('kan7_fixture.prescription_id')::uuid) then
    raise exception 'Expected revoked prescription and medicine rows to be invisible';
  end if;
end $$;
rollback;
\echo PASS test-only revocation hid the prescription and dependent medicine rows.
