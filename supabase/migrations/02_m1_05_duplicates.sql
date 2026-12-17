-- M1-05 FIX 2 - Align with 002_prescription_core.sql - Do NOT Recreate Table!

-- 1. Add M1-05 Columns to EXISTING prescriptions Table - 002 lo Levu!
alter table public.prescriptions add column if not exists normalized_prescription_id text;
alter table public.prescriptions add column if not exists image_hash text;
alter table public.prescriptions add column if not exists original_uploaded_at timestamptz not null default now();

-- 2. Unique Indexes - Patient-Scoped!
create unique index if not exists prescriptions_patient_normalized_idx on public.prescriptions (patient_id, normalized_prescription_id) where normalized_prescription_id is not null and normalized_prescription_id != '';
create unique index if not exists prescriptions_patient_hash_idx on public.prescriptions (patient_id, image_hash) where image_hash is not null and image_hash != '';

-- 3. request_outcomes - With actor_id + status_code - For P2 Fix!
create table if not exists public.request_outcomes (
  request_id text primary key,
  actor_id uuid not null,
  patient_id uuid not null,
  prescription_id uuid,
  response jsonb not null,
  status_code int not null default 200,
  created_at timestamptz not null default now()
);
alter table public.request_outcomes add column if not exists actor_id uuid;
alter table public.request_outcomes add column if not exists status_code int not null default 200;

-- 4. Grants - FIX P1 - authenticated ki SELECT Matrame Undhi - INSERT Kavali Ante - Service Role Vadali!
-- Function - Service Role tho - Call Chestundi - Andhuke - Service Role ki - Grant - Already Undhi - 002 lo!
-- Request Outcomes - Function - Service Role tho - Access Chestundi!
alter table public.request_outcomes enable row level security;
-- Old policies - Delete Chesi - Service Role Only - Policy!
drop policy if exists "request_outcomes_auth" on public.request_outcomes;
drop policy if exists "request_outcomes_service" on public.request_outcomes;
create policy "request_outcomes_service" on public.request_outcomes for all to service_role using (true) with check (true);
-- Prescriptions - 002 Policies - Touch Cheyavaddu! - Already Unnayi - Read own prescriptions!
-- M1-05 - Kotha Policy - Add Cheyavaddu - 002 Policy Ye - Chalu!

-- 5. Demo Data - Draft First - Taruvatha Prescription! - 002 Schema Prakaram!
-- Draft Create Cheyi - Lekunda Prescription - Create Cheyalem - draft_id Required!
insert into public.prescription_drafts (id, patient_id, uploader_id, status) values ('11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'confirmed') on conflict (id) do nothing;
insert into public.prescriptions (id, draft_id, patient_id, uploader_id, image_path, image_content_type, image_size_bytes, status, normalized_prescription_id, image_hash, original_uploaded_at) values ('919e29ab-6f92-4c5c-8a05-9c11e07252dd', '11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', '[STRIPPED 73 bytes]', 'image/jpeg', 12345, 'active', 'RX-1001', 'hash-abc-123', '2026-12-10T10:00:00Z') on conflict (id) do nothing;