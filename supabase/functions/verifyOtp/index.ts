import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
};
serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  try {
    const body = await req.json().catch(() => ({}));
    const phone = String(body.phone || "").trim();
    const otp = String(body.otp || "").trim();
    const baseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const apikeyHeader = req.headers.get("apikey")!;
    if (!/^[6-9]\d{9}$/.test(phone)) return new Response(JSON.stringify({ success: false, error: "Invalid phone" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (!/^\d{6}$/.test(otp)) return new Response(JSON.stringify({ success: false, error: "INVALID_OTP", message: "OTP 6 digits undali" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (phone !== "9876543210" || otp !== "123456") return new Response(JSON.stringify({ success: false, error: "INVALID_OTP", message: "Wrong OTP" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // FIX 1 - Random Password - Evadu Guess Cheyaledu! - Deterministic Kadu!
    const randomPassword = crypto.randomUUID() + "Aa1!";
    const email = phone + "@arogya.demo";
    // User Create / Update - Random Password tho!
    const createRes = await fetch(baseUrl + "/auth/v1/admin/users", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: randomPassword, email_confirm: true, user_metadata: { phone: phone } }) });
    if (!createRes.ok) {
      // FIX - users[0] Vaddu! - Email Exactly Match Ayina User Matrame!
      const listRes = await fetch(baseUrl + "/auth/v1/admin/users?email=" + encodeURIComponent(email), { headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
      const listData = await listRes.json();
      const foundUser = (listData?.users || []).find((u: any) => u.email === email);
      const existingId = foundUser?.id;
      if (!existingId) return new Response(JSON.stringify({ success: false, error: "USER_NOT_FOUND", message: "Demo user not found - email mismatch" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      await fetch(baseUrl + "/auth/v1/admin/users/" + existingId, { method: "PUT", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ password: randomPassword, email_confirm: true }) });
    }
    // Login - Token Techuko - MUNDHU!
    const tokenRes = await fetch(baseUrl + "/auth/v1/token?grant_type=password", { method: "POST", headers: { apikey: apikeyHeader, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: randomPassword }) });
    const tokenData = await tokenRes.json();
    if (!tokenData.access_token) return new Response(JSON.stringify({ success: false, error: "TOKEN_FAILED", detail: tokenData }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // FIX 2 + 4 - Atomic Insert - TARUVATHA Matrame! - PK Constraint - Race - Aputundi!
    const markRes = await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json", Prefer: "return=representation,resolution=ignore-duplicates" }, body: JSON.stringify({ phone: phone, otp: otp }) });
    // FIX 3 - DB Response - Check Cheyi!
    if (!markRes.ok) {
      const errText = await markRes.text();
      console.log("Mark Used Failed: " + markRes.status + " " + errText);
      return new Response(JSON.stringify({ success: false, error: "OTP_CONSUME_FAILED", detail: errText }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    const markRows = await markRes.json();
    if (!Array.isArray(markRows) || markRows.length === 0) return new Response(JSON.stringify({ success: false, error: "OTP_ALREADY_USED", message: "OTP already used - Concurrent request won" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    return new Response(JSON.stringify({ success: true, demo: true, message: "Demo login success", access_token: tokenData.access_token, refresh_token: tokenData.refresh_token, user: { phone: phone, email: email } }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});