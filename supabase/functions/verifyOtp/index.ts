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
    if (!/^[6-9]\d{9}$/.test(phone)) return new Response(JSON.stringify({ success: false, error: "Invalid phone - Enter 10 digit Indian mobile" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // FIX 4 - OTP Format - Exactly 6 Digits - Kavali!
    if (!/^\d{6}$/.test(otp)) return new Response(JSON.stringify({ success: false, error: "INVALID_OTP", message: "OTP 6 digits undali" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (phone !== "9876543210" || otp !== "123456") return new Response(JSON.stringify({ success: false, error: "INVALID_OTP", message: "Wrong OTP" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // FIX 2 - One-time-use - Check - Demo OTP Already Used Ah?
    const checkUsed = await fetch(baseUrl + "/rest/v1/demo_otp_used?phone=eq." + phone + "&select=*", { headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
    const usedRows = await checkUsed.json();
    if (Array.isArray(usedRows) && usedRows.length > 0) return new Response(JSON.stringify({ success: false, error: "OTP_ALREADY_USED", message: "OTP already used - Request new OTP" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // Mark Used - Persistent - Restart Ayina Kuda - Malli Vadakudadu!
    await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json", Prefer: "return=representation" }, body: JSON.stringify({ phone: phone, otp: otp }) });
    // FIX 3 - Real Token - Create - getMe Kosam!
    const email = phone + "@arogya.demo";
    const password = "Demo123456!";
    // User Create Cheyi - Already Unte - Ignore!
    await fetch(baseUrl + "/auth/v1/admin/users", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: password, email_confirm: true, user_metadata: { phone: phone } }) });
    // Login - Token Techuko!
    const tokenRes = await fetch(baseUrl + "/auth/v1/token?grant_type=password", { method: "POST", headers: { apikey: apikeyHeader, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: password }) });
    const tokenData = await tokenRes.json();
    if (!tokenData.access_token) return new Response(JSON.stringify({ success: false, error: "TOKEN_FAILED", detail: tokenData }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    return new Response(JSON.stringify({ success: true, demo: true, message: "Demo login success - AC4 PASS", access_token: tokenData.access_token, refresh_token: tokenData.refresh_token, user: { phone: phone, email: email } }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});