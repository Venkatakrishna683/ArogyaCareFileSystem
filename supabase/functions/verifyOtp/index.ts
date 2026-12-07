import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
serve(async (req) => {
  const body = await req.json().catch(() => ({}));
  const phone = body.phone || "";
  const otp = body.otp || "";
  if (phone === "9876543210" && otp === "123456") {
    return new Response(JSON.stringify({ success: true, demo: true, message: "Demo login success" }), { headers: { "Content-Type": "application/json" } });
  }
  if (otp.length !== 6) {
    return new Response(JSON.stringify({ error: "INVALID_OTP", message: "OTP 6 digits undali" }), { status: 400, headers: { "Content-Type": "application/json" } });
  }
  return new Response(JSON.stringify({ error: "USE_SUPABASE_AUTH", message: "Real number ki Supabase Auth vadali" }), { status: 400, headers: { "Content-Type": "application/json" } });
});