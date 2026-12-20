-- FIX - Copilot High - Anon Revoke + RLS ON
revoke all on public.users from anon;
grant select, insert, update on public.users to authenticated;
alter table public.users enable row level security;
create policy "users_own" on public.users for all using (auth.uid()::text = user_id);
