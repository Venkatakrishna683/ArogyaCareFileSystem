-- FIX - 2nd Manager - Privilege Escalation - Direct UPDATE Block!
-- Authenticated user - Direct UPDATE - Cheyaleru - Edge Function matrame!
drop policy if exists "users_own" on public.users;
revoke update on public.users from authenticated;

-- SELECT - Own matrame!
create policy "users_select_own" on public.users for select using (auth.uid()::text = user_id);
-- INSERT - Own matrame!
create policy "users_insert_own" on public.users for insert with check (auth.uid()::text = user_id);
-- UPDATE - No direct policy! - Only service_role via Edge Function!