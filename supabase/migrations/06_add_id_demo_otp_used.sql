-- FIX - Rollback by ID kosam - Old composite PK drop chesi - id PK cheyi!
alter table public.demo_otp_used drop constraint if exists demo_otp_used_pkey;
alter table public.demo_otp_used add column if not exists id uuid default gen_random_uuid();
alter table public.demo_otp_used add primary key (id);
alter table public.demo_otp_used add constraint demo_otp_used_phone_otp_key unique (phone, otp);
