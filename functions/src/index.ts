import * as functions from "firebase-functions";
import * as admin from "firebase-admin";

admin.initializeApp();
const db = admin.firestore();

const ALLOWED_ROLES = ["Patient", "Pharmacy", "Doctor", "Hospital Admin", "Family Member"] as const;

interface MeResponse {
  userId: string;
  locale: string;
  requestedRole: string;
  effectiveRoles: string[];
  approved: boolean;
  phone: string;
}

async function getUserFromToken(req: any): Promise<admin.auth.DecodedIdToken> {
  const authHeader = req.headers.authorization || "";
  if (!authHeader.startsWith("Bearer ")) {
    throw new Error("UNAUTHORIZED");
  }
  const idToken = authHeader.split("Bearer ")[1];
  return await admin.auth().verifyIdToken(idToken);
}

function setCors(res: any) {
  res.set("Access-Control-Allow-Origin", "*");
  res.set("Access-Control-Allow-Headers", "Content-Type, Authorization");
  res.set("Access-Control-Allow-Methods", "GET, PATCH, OPTIONS");
}

// GET /v1/me
export const getMe = functions.https.onRequest(async (req, res) => {
  setCors(res);
  if (req.method === "OPTIONS") { res.status(204).send(""); return; }
  if (req.method !== "GET") { res.status(405).json({ error: "Method not allowed" }); return; }
  try {
    const decoded = await getUserFromToken(req);
    const doc = await db.collection("users").doc(decoded.uid).get();
    if (!doc.exists) { res.status(404).json({ error: "Profile not found" }); return; }
    const data = doc.data()!;
    const out: MeResponse = {
      userId: data.userId,
      locale: data.locale,
      requestedRole: data.requestedRole,
      effectiveRoles: data.effectiveRoles,
      approved: data.approved,
      phone: data.phone,
    };
    res.status(200).json(out);
  } catch {
    res.status(401).json({ error: "Unauthorized - Invalid or revoked token" });
  }
});

// PATCH /v1/me/preferences
export const updatePreferences = functions.https.onRequest(async (req, res) => {
  setCors(res);
  if (req.method === "OPTIONS") { res.status(204).send(""); return; }
  if (req.method !== "PATCH") { res.status(405).json({ error: "Method not allowed" }); return; }
  try {
    const decoded = await getUserFromToken(req);
    const uid = decoded.uid;
    const { locale, requestedRole } = (req.body || {}) as { locale?: string; requestedRole?: string };

    if (requestedRole && !(ALLOWED_ROLES as readonly string[]).includes(requestedRole)) {
      res.status(400).json({ error: "Invalid role" });
      return;
    }

    let newEffective: string[] = ["Patient"];
    if (requestedRole === "Patient" || requestedRole === "Family Member") {
      newEffective = [requestedRole];
    }

    const docRef = db.collection("users").doc(uid);
    const snap = await docRef.get();
    if (!snap.exists) { res.status(404).json({ error: "Profile not found" }); return; }

    await docRef.update({
      ...(locale ? { locale } : {}),
      ...(requestedRole ? { requestedRole, effectiveRoles: newEffective } : {}),
    });

    const updated = await docRef.get();
    const data = updated.data()!;
    res.status(200).json({
      userId: data.userId,
      locale: data.locale,
      requestedRole: data.requestedRole,
      effectiveRoles: data.effectiveRoles,
    });
  } catch {
    res.status(401).json({ error: "Unauthorized" });
  }
});