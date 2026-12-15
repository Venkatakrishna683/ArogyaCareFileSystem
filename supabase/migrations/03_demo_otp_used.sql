create table if not exists public.demo_otp_used (
  phone text primary key,
  otp text not null,
  used_at timestamptz not null default now()
);
alter table public.demo_otp_used enable row level security;
drop policy if exists "demo_otp_service" on public.demo_otp_used;
create policy "demo_otp_service" on public.demo_otp_used for all to service_role using (true) with check (true);
grant all on public.demo_otp_used to service_role;