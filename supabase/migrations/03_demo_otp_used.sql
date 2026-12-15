create table if not exists public.demo_otp_used (
  phone text not null,
  otp text not null,
  used_at timestamptz not null default now(),
  primary key (phone, otp)
);
alter table public.demo_otp_used enable row level security;