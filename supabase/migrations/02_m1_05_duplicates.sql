-- M1-05 FIX - Do NOT Create New Table - Alter Existing Table from 002_prescription_core.sql

-- 1. Add Missing Columns - If Not Exists - Safe!
alter table public.prescriptions add column if not exists normalized_prescription_id text;
alter table public.prescriptions add column if not exists image_hash text;
alter table public.prescriptions add column if not exists original_uploaded_at timestamptz not null default now();

-- 2. Unique Indexes - Patient-Scoped - If Not Exists!
create unique index if not exists prescriptions_patient_normalized_idx on public.prescriptions (patient_id, normalized_prescription_id) where normalized_prescription_id is not null and normalized_prescription_id != '';
create unique index if not exists prescriptions_patient_hash_idx on public.prescriptions (patient_id, image_hash) where image_hash is not null;

-- 3. request_outcomes Table - With actor_id - FIX for Comment 3!
create table if not exists public.request_outcomes (
  request_id text primary key,
  actor_id uuid not null,
  patient_id uuid not null,
  prescription_id uuid,
  response jsonb not null,
  created_at timestamptz not null default now()
);

-- Add actor_id if table already exists from old migration!
alter table public.request_outcomes add column if not exists actor_id uuid;

alter table public.prescriptions enable row level security;
alter table public.request_outcomes enable row level security;

-- 4. RLS - FIX - Only Owner Can Read/Write - Comment 3 Fix!
drop policy if exists "prescriptions_auth" on public.prescriptions;
create policy "prescriptions_auth" on public.prescriptions for all using (auth.uid() = patient_id or auth.uid() = uploader_id) with check (auth.uid() = patient_id or auth.uid() = uploader_id);

drop policy if exists "request_outcomes_auth" on public.request_outcomes;
create policy "request_outcomes_auth" on public.request_outcomes for all using (auth.uid() = actor_id) with check (auth.uid() = actor_id);

-- 5. Demo Data - Only If Not Exists!
insert into public.prescriptions (patient_id, uploader_id, normalized_prescription_id, image_hash, original_uploaded_at) values ('11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'RX-1001', 'hash-abc-123', '2026-12-10T10:00:00Z') on conflict do nothing;