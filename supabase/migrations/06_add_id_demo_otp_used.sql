-- FIX - Rollback by ID kosam - id column add cheyi!
alter table public.demo_otp_used add column if not exists id uuid default gen_random_uuid() primary key;