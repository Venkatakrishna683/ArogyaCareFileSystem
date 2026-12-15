import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
};

serve(async (req) => {
  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    const { phone, otp } = await req.json();
    const p10 = (phone || "").replace("+91","").replace("+","").slice(-10);
    if (p10 !== "9876543210" || otp !== "123456") return new Response(JSON.stringify({ success: false, error: "INVALID_OTP" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });

    const baseUrl = Deno.env.get("SUPABASE_URL")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const email = p10 + "@arogya.demo";

    // FIX 3 - ATOMIC - Insert Mundhu - Race Ledu!
    // FIX 2 - Insert Fail Ayithe - Login Aapali - 500!
    // demo_otp_used - Table - Migration lo Undali!
    const markRes = await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json", Prefer: "resolution=ignore-duplicates,return=representation" }, body: JSON.stringify({ phone: p10, otp: otp, used_at: new Date().toISOString() }) });
    if (markRes.status === 409) return new Response(JSON.stringify({ success: false, error: "OTP_ALREADY_USED" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (!markRes.ok) return new Response(JSON.stringify({ success: false, error: "OTP_STORE_FAILED", detail: "demo_otp_used table missing / insert failed" }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });

    try {
      // FIX 4 - Prathi Sari Kotha Random Password! - Old Password Pani Cheyadhu!
      const newPass = crypto.randomUUID() + "Aa1!";
      let userId = "";
      const createRes = await fetch(baseUrl + "/auth/v1/admin/users", { method: "POST", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: newPass, email_confirm: true, phone: "+91" + p10, phone_confirm: true, user_metadata: { phone: p10 } }) });
      if (createRes.ok) {
        const created = await createRes.json();
        userId = created.id || created.user?.id || "";
      } else {
        const listRes = await fetch(baseUrl + "/auth/v1/admin/users?email=" + encodeURIComponent(email), { headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
        const listData = await listRes.json();
        const found = (listData?.users || []).find((u: any) => u.email === email);
        userId = found?.id || "";
        if (userId) {
          await fetch(baseUrl + "/auth/v1/admin/users/" + userId, { method: "PUT", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey, "Content-Type": "application/json" }, body: JSON.stringify({ password: newPass, phone: "+91" + p10, phone_confirm: true, user_metadata: { phone: p10 } }) });
        }
      }
      if (!userId) throw new Error("USER_NOT_FOUND");

      // Login - Service Role Password tho - Public Anon tho Kadu!
      const loginRes = await fetch(baseUrl + "/auth/v1/token?grant_type=password", { method: "POST", headers: { apikey: anonKey, "Content-Type": "application/json" }, body: JSON.stringify({ email: email, password: newPass }) });
      if (!loginRes.ok) throw new Error("LOGIN_FAILED");
      const session = await loginRes.json();
      return new Response(JSON.stringify({ success: true, access_token: session.access_token, refresh_token: session.refresh_token }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    } catch (e) {
      // FIX 1 - Login Fail Ayithe - OTP Mark Delete Cheyi! - Malli Try Cheyochu!
      await fetch(baseUrl + "/rest/v1/demo_otp_used?phone=eq." + p10 + "&otp=eq." + otp, { method: "DELETE", headers: { apikey: serviceKey, Authorization: "Bearer " + serviceKey } });
      return new Response(JSON.stringify({ success: false, error: "LOGIN_FAILED", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
  } catch (e) {
    return new Response(JSON.stringify({ success: false, error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});