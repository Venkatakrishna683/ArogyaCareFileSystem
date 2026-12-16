import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, PATCH, OPTIONS',
};

serve(async (req) => {
  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    // FIX - Method Check - POST/PATCH Matrame!
    if (req.method !== "POST" && req.method !== "PATCH") return new Response(JSON.stringify({ error: "METHOD_NOT_ALLOWED" }), { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } });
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
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object") return new Response(JSON.stringify({ error: "INVALID_BODY" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const locale = body.locale; const requestedRole = body.requestedRole;
    if (!locale && !requestedRole) return new Response(JSON.stringify({ error: "EMPTY_BODY" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const allowed = ["Patient", "Family Member", "Doctor", "Pharmacy", "Hospital Admin"];
    if (requestedRole && !allowed.includes(requestedRole)) return new Response(JSON.stringify({ error: "Invalid role" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const allowedLocales = ["Telugu", "Kannada", "Hindi", "English"];
    if (locale && !allowedLocales.includes(locale)) return new Response(JSON.stringify({ error: "Invalid locale" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    let effectiveRoles = ["Patient"]; let approved = true;
    if (requestedRole === "Family Member") { effectiveRoles = ["Family Member"]; approved = true; }
    else if (requestedRole === "Patient") { effectiveRoles = ["Patient"]; approved = true; }
    else if (requestedRole) { effectiveRoles = ["Patient"]; approved = false; }
    const upd: any = { updated_at: new Date().toISOString() };
    if (locale) upd.locale = locale;
    if (requestedRole) { upd.requested_role = requestedRole; upd.effective_roles = effectiveRoles; upd.approved = approved; }
    const dbHeaders = { apikey: serviceKey, Authorization: "Bearer " + serviceKey };
    const patchRes = await fetch(baseUrl + "/rest/v1/users?user_id=eq." + userId, { method: "PATCH", headers: { ...dbHeaders, "Content-Type": "application/json", Prefer: "return=representation" }, body: JSON.stringify(upd) });
    // FIX - DB Fail Ayithe 404 Vaddu - 500 Ivvali!
    if (!patchRes.ok) return new Response(JSON.stringify({ error: "PERSISTENCE_FAILED" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const rows = await patchRes.json();
    const profile = Array.isArray(rows) ? rows[0] : null;
    if (!profile) return new Response(JSON.stringify({ error: "Profile not found - Call getMe first" }), { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    return new Response(JSON.stringify({ userId: profile.user_id, locale: profile.locale, requestedRole: profile.requested_role, effectiveRoles: profile.effective_roles, approved: profile.approved, phone: profile.phone || "" }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});