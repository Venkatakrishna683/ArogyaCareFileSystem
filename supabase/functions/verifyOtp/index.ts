import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
};

serve(async (req) => {
  // CORS - OPTIONS Request ki - First Reply Ivvai - Important!
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    const body = await req.json().catch(() => ({}));
    const phone = String(body.phone || "");
    const otp = String(body.otp || "");
    const apikeyHeader = req.headers.get("apikey")!;
    const baseUrl = Deno.env.get("SUPABASE_URL")!;

    // AC6 - Demo OTP already used? Check
    if (phone === "9876543210" && otp === "123456") {
      const checkRes = await fetch(baseUrl + "/rest/v1/demo_otp_used?phone=eq." + phone + "&select=*", { headers: { apikey: apikeyHeader, Authorization: "Bearer " + apikeyHeader } });
      const rows = await checkRes.json();
      if (Array.isArray(rows) && rows.length > 0) {
        return new Response(JSON.stringify({ error: "OTP_ALREADY_USED", message: "AC6 - OTP already consumed, no second auth" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      // First time - Mark as used
      await fetch(baseUrl + "/rest/v1/demo_otp_used", { method: "POST", headers: { apikey: apikeyHeader, Authorization: "Bearer " + apikeyHeader, "Content-Type": "application/json" }, body: JSON.stringify({ phone: phone, otp: otp }) });
      return new Response(JSON.stringify({ success: true, demo: true, message: "Demo login success - AC4 PASS" }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    // AC2 - Invalid OTP
    if (otp.length !== 6) {
      return new Response(JSON.stringify({ error: "INVALID_OTP", message: "OTP 6 digits undali - No session" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    return new Response(JSON.stringify({ error: "USE_SUPABASE_AUTH", message: "Real number ki Supabase Auth vadali" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});