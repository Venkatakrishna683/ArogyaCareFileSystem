import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
};

serve(async (req) => {
  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    // FIX - Method Guard - GET Matrame! POST/PUT/DELETE -> 405! - Mutation Vaddu!
    if (req.method !== "GET") return new Response(JSON.stringify({ error: "METHOD_NOT_ALLOWED" }), { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const authHeader = req.headers.get("Authorization");
    const apikeyHeader = req.headers.get("apikey")!;
    const baseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    if (!authHeader) return new Response(JSON.stringify({ error: "Unauthorized - No token" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const userRes = await fetch(baseUrl + "/auth/v1/user", { headers: { apikey: apikeyHeader, Authorization: authHeader } });
    if (!userRes.ok) return new Response(JSON.stringify({ error: "Unauthorized - Invalid token" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const userRaw = await userRes.json();
    const user = userRaw.user || userRaw;
    const userId = user.id;
    let rawPhone = user.phone || user.user_metadata?.phone || (user.email ? user.email.split("@")[0] : "") || "";
    const authPhone = rawPhone.replace("+91", "").replace("+", "").slice(-10);
    const dbHeaders = { apikey: serviceKey, Authorization: "Bearer " + serviceKey };
    const getRes = await fetch(baseUrl + "/rest/v1/users?user_id=eq." + userId + "&select=*", { headers: dbHeaders });
    let rows = await getRes.json();
    let profile = Array.isArray(rows) ? rows[0] : null;
    if (!profile) {
      const insRes = await fetch(baseUrl + "/rest/v1/users", { method: "POST", headers: { ...dbHeaders, "Content-Type": "application/json", Prefer: "return=representation" }, body: JSON.stringify({ user_id: userId, phone: authPhone, locale: "Telugu", requested_role: "Patient", effective_roles: ["Patient"], approved: true }) });
      if (insRes.ok) {
        const insRows = await insRes.json();
        profile = Array.isArray(insRows) ? insRows[0] : null;
      } else {
        const retryRes = await fetch(baseUrl + "/rest/v1/users?user_id=eq." + userId + "&select=*", { headers: dbHeaders });
        const retryRows = await retryRes.json();
        profile = Array.isArray(retryRows) ? retryRows[0] : null;
        if (!profile) return new Response(JSON.stringify({ error: "INSERT FAILED", detail: retryRows }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
    }
    if (profile && !profile.phone && authPhone) {
      const patchRes = await fetch(baseUrl + "/rest/v1/users?user_id=eq." + userId, { method: "PATCH", headers: { ...dbHeaders, "Content-Type": "application/json" }, body: JSON.stringify({ phone: authPhone }) });
      if (!patchRes.ok) return new Response(JSON.stringify({ error: "PHONE_BACKFILL_FAILED" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      profile.phone = authPhone;
    }
    return new Response(JSON.stringify({ userId: profile.user_id, locale: profile.locale, requestedRole: profile.requested_role, effectiveRoles: profile.effective_roles, approved: profile.approved, phone: profile.phone || authPhone || "" }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});