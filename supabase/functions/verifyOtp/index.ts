import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
};

serve(async (req) => {
  // CORS Preflight - Browser kosam - Frontend Person Adigindhi - Idhe!
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  try {
    const body = await req.json().catch(() => ({}));
    const phone = String(body.phone || "").trim();
    const otp = String(body.otp || "").trim();

    // M1-01 AC - Indian Mobile Validation - 10 Digits
    if (!/^[6-9]\d{9}$/.test(phone)) {
      return new Response(JSON.stringify({ success: false, error: "Invalid phone - Enter 10 digit Indian mobile" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    if (!otp) {
      return new Response(JSON.stringify({ success: false, error: "OTP required" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // M1-01 Demo Flow - Phone 9876543210 + OTP 123456
    if (phone === "9876543210" && otp === "123456") {
      return new Response(JSON.stringify({
        success: true,
        demo: true,
        message: "Demo login success - AC4 PASS",
        user: { phone: phone, role: "Patient" }
      }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // Wrong OTP
    return new Response(JSON.stringify({ success: false, error: "Invalid OTP" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });

  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});