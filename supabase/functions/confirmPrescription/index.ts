import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, idempotency-key',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
};
serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  try {
    const authHeader = req.headers.get("Authorization");
    const apikeyHeader = req.headers.get("apikey")!;
    const baseUrl = Deno.env.get("SUPABASE_URL")!;
    const requestId = req.headers.get("Idempotency-Key") || req.headers.get("idempotency-key") || "";
    if (!authHeader) return new Response(JSON.stringify({ error: "Unauthorized - No token" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const userRes = await fetch(baseUrl + "/auth/v1/user", { headers: { apikey: apikeyHeader, Authorization: authHeader } });
    if (!userRes.ok) return new Response(JSON.stringify({ error: "Unauthorized - Invalid token" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    const user = await userRes.json();
    const callerId = user.id;
    const body = await req.json().catch(() => ({}));
    const patientId = String(body.patientId || body.patient_id || "");
    const normalizedId = body.normalizedPrescriptionId ? String(body.normalizedPrescriptionId).trim().toUpperCase() : "";
    const imageHash = String(body.imageHash || body.image_hash || "");
    // FIX 2 - Caller must be Patient himself - Vere Patient Kosam Vaddu!
    if (!patientId) return new Response(JSON.stringify({ error: "patientId required" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (callerId !== patientId) return new Response(JSON.stringify({ error: "Not Found" }), { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (!imageHash) return new Response(JSON.stringify({ error: "imageHash required" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    if (requestId) {
      const checkReq = await fetch(baseUrl + "/rest/v1/request_outcomes?request_id=eq." + encodeURIComponent(requestId) + "&select=*", { headers: { apikey: apikeyHeader, Authorization: authHeader } });
      const reqRows = await checkReq.json();
      if (Array.isArray(reqRows) && reqRows.length > 0) {
        // FIX 4 - Actor + Patient Rendu Match Avvali!
        if (reqRows[0].actor_id !== callerId || reqRows[0].patient_id !== patientId) return new Response(JSON.stringify({ error: "Not Found" }), { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } });
        return new Response(JSON.stringify(reqRows[0].response), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
    }
    let dupQuery = baseUrl + "/rest/v1/prescriptions?patient_id=eq." + patientId + "&select=*&or=(normalized_prescription_id.eq." + encodeURIComponent(normalizedId) + ",image_hash.eq." + encodeURIComponent(imageHash) + ")";
    if (!normalizedId) dupQuery = baseUrl + "/rest/v1/prescriptions?patient_id=eq." + patientId + "&image_hash=eq." + encodeURIComponent(imageHash) + "&select=*";
    const dupRes = await fetch(dupQuery, { headers: { apikey: apikeyHeader, Authorization: authHeader } });
    const dupRows = await dupRes.json();
    if (Array.isArray(dupRows) && dupRows.length > 0) {
      const orig = dupRows[0];
      const dupResponse = { error: "DUPLICATE_PRESCRIPTION", message: "Same prescription already exists", existingPrescriptionId: orig.prescription_id, originalUploadedAt: orig.original_uploaded_at };
      // FIX 3 - actor_id Add Chesam!
      if (requestId) await fetch(baseUrl + "/rest/v1/request_outcomes", { method: "POST", headers: { apikey: apikeyHeader, Authorization: authHeader, "Content-Type": "application/json" }, body: JSON.stringify({ request_id: requestId, actor_id: callerId, patient_id: patientId, prescription_id: orig.prescription_id, response: dupResponse }) });
      return new Response(JSON.stringify(dupResponse), { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    const insertRes = await fetch(baseUrl + "/rest/v1/prescriptions", { method: "POST", headers: { apikey: apikeyHeader, Authorization: authHeader, "Content-Type": "application/json", Prefer: "return=representation" }, body: JSON.stringify({ patient_id: patientId, uploader_id: callerId, normalized_prescription_id: normalizedId || null, image_hash: imageHash, status: "Active" }) });
    const insRows = await insertRes.json();
    if (!Array.isArray(insRows) || insRows.length === 0) {
      const retryDup = await fetch(dupQuery, { headers: { apikey: apikeyHeader, Authorization: authHeader } });
      const retryRows = await retryDup.json();
      if (Array.isArray(retryRows) && retryRows.length > 0) return new Response(JSON.stringify({ error: "DUPLICATE_PRESCRIPTION", message: "Race - Other request committed first", existingPrescriptionId: retryRows[0].prescription_id, originalUploadedAt: retryRows[0].original_uploaded_at }), { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      return new Response(JSON.stringify({ error: "INSERT FAILED", detail: insRows }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    const created = insRows[0];
    const successResponse = { success: true, prescriptionId: created.prescription_id, patientId: created.patient_id, originalUploadedAt: created.original_uploaded_at, status: "Active" };
    // FIX 3 + FIX 5 - actor_id + Fail Log!
    if (requestId) {
      const outcomeRes = await fetch(baseUrl + "/rest/v1/request_outcomes", { method: "POST", headers: { apikey: apikeyHeader, Authorization: authHeader, "Content-Type": "application/json" }, body: JSON.stringify({ request_id: requestId, actor_id: callerId, patient_id: patientId, prescription_id: created.prescription_id, response: successResponse }) });
      if (!outcomeRes.ok) console.log("Outcome write failed - Retry may return 409");
    }
    return new Response(JSON.stringify(successResponse), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (e) {
    return new Response(JSON.stringify({ error: "CRASH", detail: String(e) }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});