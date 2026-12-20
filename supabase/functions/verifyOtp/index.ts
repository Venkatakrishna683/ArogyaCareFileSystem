import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

serve(async (req) => {
  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") return new Response(JSON.stringify({ success: false, error: "METHOD_NOT_ALLOWED" }), { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object" || typeof body.phone !== "string" || typeof body.otp !== "string") return new Response(JSON.stringify({ success: false, error: "INVALID_PAYLOAD" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const { phone, otp } = body;
    const trimmed = phone.trim();
    let p10 = "";
    if (/^[0-9]{10}$/.test(trimmed)) p10 = trimmed;
    else if (/^\+91[0-9]{10}$/.test(trimmed)) p10 = trimmed.slice(3);
    else if (/^91[0-9]{10}$/.test(trimmed)) p10 = trimmed.slice(2);
    else return new Response(JSON.stringify({ success: false, error: "INVALID_PHONE" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const baseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    if (Deno.env.get("DEMO_OTP_ENABLED") !== "true") return new Response(JSON.stringify({ success: false, error: "DEMO_DISABLED" }), { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const demoProjectRef = Deno.env.get("DEMO_PROJECT_REF") || "qgciskuajxdvibmghgqq";
    if (!baseUrl.includes(demoProjectRef)) return new Response(JSON.stringify({ success: false, error: "DEMO_DISABLED_IN_PRODUCTION" }), { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (p10 !== "9876543210" || otp !== "123456") return new Response(JSON.stringify({ success: false, error: "INVALID_OTP" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const email = p10 + "@arogya.demo";
    let otpRowId = "";
    try {
      const markRes = await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json", Prefer: "resolution=ignore-duplicates,return=representation" }, body: JSON.stringify({ phone: p10, otp: otp, used_at: new Date().toISOString() }) });
      const markRows = await markRes.json();
      if (Array.isArray(markRows) && markRows[0]?.id) otpRowId = markRows[0].id;
      if (markRes.status === 409 || (Array.isArray(markRows) && markRows.length === 0)) return new Response(JSON.stringify({ success: false, error: "OTP_ALREADY_USED" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      if (!markRes.ok) throw new Error("OTP_STORE_FAILED");
      const newPass = crypto.randomUUID() + "Aa1!";
      let userId = "";
      const createRes = await fetch(baseUrl + "/auth/v1/admin/users", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: newPass, email_confirm: true, phone: "+91" + p10, phone_confirm: true, user_metadata: { phone: p10 } }) });
      if (createRes.ok) {
        const created = await createRes.json();
        userId = created.id || created.user?.id || "";
      } else {
        let found: any = null;
        for (let page = 1; page <= 10 && !found; page++) {
          const listRes = await fetch(baseUrl + "/auth/v1/admin/users?page=" + page + "&per_page=100", { headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
          if (!listRes.ok) break;
          const listData = await listRes.json();
          const users = listData?.users || [];
          found = users.find((u: any) => u.email === email);
          if (users.length < 100) break;
        }
        userId = found?.id || "";
        if (userId) {
          const updRes = await fetch(baseUrl + "/auth/v1/admin/users/" + userId, { method: "PUT", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ password: newPass, phone: "+91" + p10, phone_confirm: true, user_metadata: { phone: p10 } }) });
          if (!updRes.ok) throw new Error("PASSWORD_ROTATION_FAILED");
        }
      }
      if (!userId) throw new Error("USER_NOT_FOUND");
      const loginRes = await fetch(baseUrl + "/auth/v1/token?grant_type=password", { method: "POST", headers: { apikey: anonKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: newPass }) });
      if (!loginRes.ok) throw new Error("LOGIN_FAILED");
      const session = await loginRes.json();
      return new Response(JSON.stringify({ success: true, access_token: session.access_token, refresh_token: session.refresh_token }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    } catch (e) {
      if (otpRowId) {
        // FIX - Rollback - Network Throw - Ayina - OTP_ROLLBACK_FAILED!
        try {
          const delUrl = baseUrl + "/rest/v1/demo_otp_used?id=eq." + otpRowId;
          const delRes = await fetch(delUrl, { method: "DELETE", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
          if (!delRes.ok) return new Response(JSON.stringify({ success: false, error: "OTP_ROLLBACK_FAILED" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
        } catch (_rollbackErr) {
          return new Response(JSON.stringify({ success: false, error: "OTP_ROLLBACK_FAILED" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
        }
      }
      return new Response(JSON.stringify({ success: false, error: "LOGIN_FAILED", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
  } catch (e) {
    return new Response(JSON.stringify({ success: false, error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});