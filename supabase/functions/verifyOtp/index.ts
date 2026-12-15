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
    const email = phone + "@arogya.demo";
    // FIX - Race - Password Grant Vaddu! - MagicLink - Vadali!
    // Step 1 - User Undha? - Create Cheyi - Leka Pothe!
    const createRes = await fetch(baseUrl + "/auth/v1/admin/users", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: crypto.randomUUID() + "Aa1!", email_confirm: true, user_metadata: { phone: phone } }) });
    if (!createRes.ok) {
      // User Already Undhi - Ante - Email Check Cheyi - users[0] Vaddu!
      const listRes = await fetch(baseUrl + "/auth/v1/admin/users?email=" + encodeURIComponent(email), { headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
      const listData = await listRes.json();
      const foundUser = (listData?.users || []).find((u: any) => u.email === email);
      if (!foundUser) return new Response(JSON.stringify({ success: false, error: "USER_NOT_FOUND", message: "Demo user not found - email mismatch" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      // Password - MARCHARU! - Race - Undadhu!
    }
    // Step 2 - MagicLink - Generate Cheyi! - No Password Update!
    const linkRes = await fetch(baseUrl + "/auth/v1/admin/generate_link", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ type: "magiclink", email: email }) });
    const linkData = await linkRes.json();
    const tokenHash = linkData?.properties?.hashed_token || linkData?.hashed_token;
    if (!tokenHash) return new Response(JSON.stringify({ success: false, error: "LINK_FAILED", detail: linkData }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // Step 3 - MagicLink - Verify Chesi - Token Techuko!
    const verifyRes = await fetch(baseUrl + "/auth/v1/verify?type=magiclink&token_hash=" + encodeURIComponent(tokenHash), { method: "POST", headers: { apikey: apikeyHeader, "Content-Type": "application/json" }, body: JSON.stringify({}) });
    const tokenData = await verifyRes.json();
    if (!tokenData.access_token) return new Response(JSON.stringify({ success: false, error: "TOKEN_FAILED", detail: tokenData }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    // Step 4 - Atomic Insert - TARUVATHA Matrame!
    const markRes = await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json", Prefer: "return=representation,resolution=ignore-duplicates" }, body: JSON.stringify({ phone: phone, otp: otp }) });
    if (!markRes.ok) {
      const errText = await markRes.text();
      return new Response(JSON.stringify({ success: false, error: "OTP_CONSUME_FAILED", detail: errText }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    const markRows = await markRes.json();
    if (!Array.isArray(markRows) || markRows.length === 0) return new Response(JSON.stringify({ success: false, error: "OTP_ALREADY_USED", message: "OTP already used - Concurrent request won" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    return new Response(JSON.stringify({ success: true, demo: true, message: "Demo login success", access_token: tokenData.access_token, refresh_token: tokenData.refresh_token, user: { phone: phone, email: email } }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});