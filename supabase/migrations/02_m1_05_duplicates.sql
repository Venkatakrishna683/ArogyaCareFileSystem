create table if not exists public.prescriptions (
  prescription_id uuid primary key default gen_random_uuid(),
  patient_id uuid not null,
  uploader_id uuid not null,
  normalized_prescription_id text,
  image_hash text not null,
  original_uploaded_at timestamptz not null default now(),
  status text not null default 'Active',
  created_at timestamptz not null default now()
);
create unique index if not exists prescriptions_patient_normalized_idx on public.prescriptions (patient_id, normalized_prescription_id) where normalized_prescription_id is not null and normalized_prescription_id != '';
create unique index if not exists prescriptions_patient_hash_idx on public.prescriptions (patient_id, image_hash);
create table if not exists public.request_outcomes (
  request_id text primary key,
  patient_id uuid not null,
  prescription_id uuid,
  response jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.prescriptions enable row level security;
alter table public.request_outcomes enable row level security;
drop policy if exists "prescriptions_auth" on public.prescriptions;
create policy "prescriptions_auth" on public.prescriptions for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');
drop policy if exists "request_outcomes_auth" on public.request_outcomes;
create policy "request_outcomes_auth" on public.request_outcomes for all using (auth.role() = 'authenticated') with check (auth.role() = 'authenticated');
insert into public.prescriptions (patient_id, uploader_id, normalized_prescription_id, image_hash, original_uploaded_at) values ('11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'RX-1001', 'hash-abc-123', '2026-12-10T10:00:00Z') on conflict do nothing;