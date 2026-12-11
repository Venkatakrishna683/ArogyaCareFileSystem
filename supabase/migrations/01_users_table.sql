create table if not exists public.users (
  user_id text primary key,
  phone text,
  locale text default 'Telugu',
  requested_role text default 'Patient',
  effective_roles text[] default '{Patient}',
  approved boolean default true,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
grant select, insert, update, delete on public.users to authenticated;
grant select, insert, update, delete on public.users to anon;
grant select, insert, update, delete on public.users to service_role;
