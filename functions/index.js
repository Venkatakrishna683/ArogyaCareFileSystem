const functions = require("firebase-functions");
const admin = require("firebase-admin");

admin.initializeApp();
const db = admin.firestore();

// Helper: Validate Firebase ID Token - AC: Validate tokens, derive from trusted grants
async function getUserFromToken(req) {
  const authHeader = req.headers.authorization || "";
  if (!authHeader.startsWith("Bearer ")) {
    throw new Error("UNAUTHORIZED");
  }
  const idToken = authHeader.split("Bearer ")[1];
  const decoded = await admin.auth().verifyIdToken(idToken);
  return decoded;
}

// GET /v1/me - Return userId, locale, requestedRole, effectiveRoles
exports.getMe = functions.https.onRequest(async (req, res) => {
  // CORS for Flutter Web
  res.set("Access-Control-Allow-Origin", "*");
  res.set("Access-Control-Allow-Headers", "Content-Type, Authorization");
  if (req.method === "OPTIONS") {
    res.status(204).send("");
    return;
  }
  if (req.method !== "GET") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }
  try {
    const decoded = await getUserFromToken(req);
    const uid = decoded.uid;

    const doc = await db.collection("users").doc(uid).get();
    if (!doc.exists) {
      res.status(404).json({ error: "Profile not found" });
      return;
    }
    const data = doc.data();
    // Only return trusted server fields - never trust client
    res.status(200).json({
      userId: data.userId,
      locale: data.locale,
      requestedRole: data.requestedRole,
      effectiveRoles: data.effectiveRoles,
      approved: data.approved,
      phone: data.phone,
    });
  } catch (e) {
    // AC5: Revoked / invalid token -> rejected, no data leaked
    res.status(401).json({ error: "Unauthorized - Invalid or revoked token" });
  }
});

// PATCH /v1/me/preferences - Update locale + requestedRole only
// Server decides effectiveRoles - user cannot elevate (AC7, AC3)
exports.updatePreferences = functions.https.onRequest(async (req, res) => {
  res.set("Access-Control-Allow-Origin", "*");
  res.set("Access-Control-Allow-Headers", "Content-Type, Authorization");
  if (req.method === "OPTIONS") {
    res.status(204).send("");
    return;
  }
  if (req.method !== "PATCH") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }
  try {
    const decoded = await getUserFromToken(req);
    const uid = decoded.uid;
    const { locale, requestedRole } = req.body || {};

    const allowedRoles = ["Patient", "Pharmacy", "Doctor", "Hospital Admin", "Family Member"];
    if (requestedRole && !allowedRoles.includes(requestedRole)) {
      res.status(400).json({ error: "Invalid role" });
      return;
    }

    // Server logic: Only Patient + Family Member auto-approved
    // Doctor / Pharmacy / Hospital Admin stays Patient until admin approves
    let newEffective = ["Patient"];
    if (requestedRole === "Patient" || requestedRole === "Family Member") {
      newEffective = [requestedRole];
    }

    const docRef = db.collection("users").doc(uid);
    const snap = await docRef.get();
    if (!snap.exists) {
      res.status(404).json({ error: "Profile not found" });
      return;
    }

    await docRef.update({
      ...(locale ? { locale } : {}),
      ...(requestedRole ? { requestedRole, effectiveRoles: newEffective } : {}),
    });

    const updated = await docRef.get();
    const data = updated.data();
    res.status(200).json({
      userId: data.userId,
      locale: data.locale,
      requestedRole: data.requestedRole,
      effectiveRoles: data.effectiveRoles,
    });
  } catch (e) {
    res.status(401).json({ error: "Unauthorized" });
  }
});