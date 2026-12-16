# verifyOtp - Demo Only
Set secret before deploy:
supabase secrets set DEMO_OTP_ENABLED=true --project-ref qgciskuajxdvibmghgqq
If not set, returns 403 DEMO_DISABLED.
WARNING - DEMO ONLY - Isolated demo project only (qgciskuajxdvibmghgqq). NEVER enable on production project. M2 will replace with real OTP.