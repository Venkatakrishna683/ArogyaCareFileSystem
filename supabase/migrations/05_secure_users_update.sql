-- FIX - 2nd Manager - Privilege Escalation - Direct UPDATE Block!
-- Authenticated user - Direct UPDATE - Cheyaleru - Edge Function matrame!
drop policy if exists "users_own" on public.users;
revoke update on public.users from authenticated;

-- SELECT - Own matrame!
create policy "users_select_own" on public.users for select using (auth.uid()::text = user_id);
-- INSERT - Own matrame + approved / roles + phone format - User pettakudadhu!
create policy "users_insert_own" on public.users for insert with check (auth.uid()::text = user_id AND approved = true AND effective_roles = ARRAY['Patient']::text[] AND phone ~ '^[0-9]{10}$');
-- UPDATE - No direct policy! - Only service_role via Edge Function!
