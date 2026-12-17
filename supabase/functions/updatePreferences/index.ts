import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'PATCH, OPTIONS',
};

serve(async (req) => {
  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "PATCH") return new Response(JSON.stringify({ success: false, error: "METHOD_NOT_ALLOWED" }), { status: 405, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const authHeader = req.headers.get("Authorization") || "";
    if (!authHeader.startsWith("Bearer ")) return new Response(JSON.stringify({ success: false, error: "UNAUTHORIZED" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const baseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const body = await req.json().catch(() => null);
    if (!body || typeof body !== "object" || Array.isArray(body)) return new Response(JSON.stringify({ success: false, error: "INVALID_PAYLOAD" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const locale = body.locale;
    if (typeof locale !== "string" || !["Telugu", "Kannada", "Hindi", "English"].includes(locale)) return new Response(JSON.stringify({ success: false, error: "INVALID_LOCALE" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const userRes = await fetch(baseUrl + "/auth/v1/user", { headers: { apikey: anonKey, Authorization: authHeader } });
    if (!userRes.ok) return new Response(JSON.stringify({ success: false, error: "UNAUTHORIZED" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const userRaw = await userRes.json();
    const user = userRaw.user || userRaw;
    const userId = user.id;
    if (!userId) return new Response(JSON.stringify({ success: false, error: "UNAUTHORIZED" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const upd: any = { locale: locale };
    // FIX 1 - Blocking - Frontend sends requestedRole, Backend reads requested_role - Rendu Support!
    const incomingRole = body.requestedRole ?? body.requested_role;
    if (typeof incomingRole !== "undefined") {
      if (typeof incomingRole !== "string" || !["Patient", "Family Member", "Doctor", "Pharmacy", "Hospital Admin"].includes(incomingRole)) return new Response(JSON.stringify({ success: false, error: "INVALID_ROLE" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      upd.requested_role = incomingRole;
      // FIX 2 - High - Non-Patient -> Pending! Patient -> Approved!
      if (incomingRole === "Patient") {
        upd.effective_roles = ["Patient"];
        upd.approved = true;
      } else {
        upd.effective_roles = [];
        upd.approved = false;
      }
    }
    const dbHeaders = { apikey: serviceKey, Authorization: "Bearer " + serviceKey };
    const patchRes = await fetch(baseUrl + "/rest/v1/users?user_id=eq." + userId, { method: "PATCH", headers: { ...dbHeaders, "Content-Type": "application/json", Prefer: "return=representation" }, body: JSON.stringify(upd) });
    if (!patchRes.ok) return new Response(JSON.stringify({ success: false, error: "UPDATE_FAILED" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const patchData = await patchRes.json();
    if (!Array.isArray(patchData) || patchData.length === 0) return new Response(JSON.stringify({ success: false, error: "PROFILE_NOT_FOUND" }), { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    return new Response(JSON.stringify({ success: true, profile: patchData[0] }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ success: false, error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});