-- FIX - 2nd Manager - Privilege Escalation - Direct UPDATE Block!
drop policy if exists "users_own" on public.users;
revoke update on public.users from authenticated;
create policy "users_select_own" on public.users for select using (auth.uid()::text = user_id);
create policy "users_insert_own" on public.users for insert with check (auth.uid()::text = user_id AND approved = true AND effective_roles = ARRAY['Patient']::text[] AND phone ~ '^[0-9]{10}$' AND requested_role IN ('Patient','Family Member','Doctor','Pharmacy','Hospital Admin') AND locale IN ('Telugu','Kannada','Hindi','English'));
