begin;

create table public.prescription_drafts (
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references auth.users (id),
  uploader_id uuid not null references auth.users (id),
  image_path text generated always as (uploader_id::text || '/' || id::text) stored unique,
  status text not null default 'draft' check (status in ('draft', 'confirmed')),
  created_at timestamptz not null default now()
);

create table public.prescriptions (
  id uuid primary key default gen_random_uuid(),
  draft_id uuid not null unique references public.prescription_drafts (id),
  patient_id uuid not null references auth.users (id),
  uploader_id uuid not null references auth.users (id),
  doctor_name text,
  hospital_name text,
  issue_date date,
  image_path text not null,
  image_content_type text not null,
  image_size_bytes integer not null check (image_size_bytes between 1 and 10485760),
  status text not null default 'active' check (status in ('active', 'completed')),
  confirmed_at timestamptz not null default now()
);

create table public.prescription_medicines (
  id uuid primary key default gen_random_uuid(),
  prescription_id uuid not null references public.prescriptions (id) on delete cascade,
  position integer not null check (position > 0),
  name text,
  dose text,
  duration_days integer check (duration_days > 0),
  frequency text,
  morning boolean,
  afternoon boolean,
  night boolean,
  unique (prescription_id, position)
);

alter table public.prescription_drafts enable row level security;
alter table public.prescriptions enable row level security;
alter table public.prescription_medicines enable row level security;

revoke all on public.prescription_drafts, public.prescriptions, public.prescription_medicines
  from public, anon, authenticated;
grant select on public.prescription_drafts, public.prescriptions, public.prescription_medicines
  to authenticated;
grant select, insert, update on public.prescription_drafts to service_role;
grant select, insert on public.prescriptions, public.prescription_medicines to service_role;

create policy "Read own drafts" on public.prescription_drafts for select to authenticated
  using ((select auth.uid()) in (patient_id, uploader_id));

create policy "Read own prescriptions" on public.prescriptions for select to authenticated
  using ((select auth.uid()) in (patient_id, uploader_id));

create policy "Read medicines for visible prescriptions"
  on public.prescription_medicines for select to authenticated
  using (exists (
    select 1 from public.prescriptions where id = prescription_medicines.prescription_id
  ));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('prescription-images-v1', 'prescription-images-v1', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp']);

create policy "Upload image for own open draft" on storage.objects for insert to authenticated
  with check (
    bucket_id = 'prescription-images-v1' and exists (
      select 1 from public.prescription_drafts
      where image_path = storage.objects.name and uploader_id = (select auth.uid()) and status = 'draft'
    )
  );

create policy "Read image for visible draft" on storage.objects for select to authenticated
  using (
    bucket_id = 'prescription-images-v1' and exists (
      select 1 from public.prescription_drafts where image_path = storage.objects.name
    )
  );

-- Called only by the authenticated Edge handler using its server-side role.
-- Row locking serializes retries. The first successful confirmation wins.
create function public.confirm_prescription_v1(
  p_draft_id uuid,
  p_actor_id uuid,
  p_details jsonb,
  p_medicines jsonb
) returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  draft public.prescription_drafts%rowtype;
  saved public.prescriptions%rowtype;
  image_metadata jsonb;
begin
  select * into draft from public.prescription_drafts
    where id = p_draft_id and uploader_id = p_actor_id and patient_id = p_actor_id
    for update;
  if not found then
    raise sqlstate 'PT404' using message = 'Draft not found';
  end if;

  if draft.status = 'confirmed' then
    select * into strict saved from public.prescriptions where draft_id = draft.id;
  else
    select metadata into image_metadata from storage.objects
      where bucket_id = 'prescription-images-v1' and name = draft.image_path;
    if coalesce(image_metadata->>'mimetype', '') not in ('image/jpeg', 'image/png', 'image/webp')
       or coalesce((image_metadata->>'size')::integer, 0) not between 1 and 10485760 then
      raise sqlstate 'PT409' using message = 'Upload a valid image before confirming';
    end if;

    insert into public.prescriptions (
      draft_id, patient_id, uploader_id, doctor_name, hospital_name, issue_date,
      image_path, image_content_type, image_size_bytes
    ) values (
      draft.id, draft.patient_id, draft.uploader_id, p_details->>'doctor_name',
      p_details->>'hospital_name', (p_details->>'issue_date')::date,
      draft.image_path, image_metadata->>'mimetype', (image_metadata->>'size')::integer
    ) returning * into saved;

    insert into public.prescription_medicines (
      prescription_id, position, name, dose, duration_days, frequency, morning, afternoon, night
    )
    select saved.id, item.ordinality, item.value->>'name', item.value->>'dose',
           (item.value->>'duration_days')::integer, item.value->>'frequency',
           (item.value->>'morning')::boolean, (item.value->>'afternoon')::boolean,
           (item.value->>'night')::boolean
    from jsonb_array_elements(p_medicines) with ordinality as item;

    update public.prescription_drafts set status = 'confirmed' where id = draft.id;
  end if;

  return to_jsonb(saved) || jsonb_build_object('medicines', (
    select coalesce(jsonb_agg(to_jsonb(m) order by m.position), '[]'::jsonb)
    from public.prescription_medicines m where m.prescription_id = saved.id
  ));
end;
$$;

revoke execute on function public.confirm_prescription_v1(uuid, uuid, jsonb, jsonb)
  from public, anon, authenticated;
grant execute on function public.confirm_prescription_v1(uuid, uuid, jsonb, jsonb)
  to service_role;

commit;
