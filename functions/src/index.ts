import * as functions from "firebase-functions";
import * as admin from "firebase-admin";

admin.initializeApp();
const db = admin.firestore();

const ALLOWED_ROLES = ["Patient", "Pharmacy", "Doctor", "Hospital Admin", "Family Member"] as const;

async function getUserFromToken(req: any): Promise<any> {
  const authHeader = req.headers.authorization || "";
  if (!authHeader.startsWith("Bearer ")) {
    throw new Error("UNAUTHORIZED - No Bearer token");
  }
  const idToken = authHeader.split("Bearer ")[1];
  if (process.env.FIREBASE_AUTH_EMULATOR_HOST || process.env.FUNCTIONS_EMULATOR) {
    try {
      const parts = idToken.split(".");
      if (parts.length < 2) throw new Error("Bad emulator token");
      const payloadJson = Buffer.from(parts[1], "base64").toString("utf-8");
      const payload = JSON.parse(payloadJson);
      return {
        uid: payload.user_id || payload.sub,
        phone_number: payload.phone_number || "",
        email: payload.email || "",
      };
    } catch (e: any) {
      console.error("Emulator decode failed:", e.message);
      throw new Error("UNAUTHORIZED - Emulator decode failed");
    }
  }
  return await admin.auth().verifyIdToken(idToken);
}

function setCors(res: any) {
  res.set("Access-Control-Allow-Origin", "*");
  res.set("Access-Control-Allow-Headers", "Content-Type, Authorization");
  res.set("Access-Control-Allow-Methods", "GET, PATCH, OPTIONS");
}

function calcEffective(requestedRole: string): { effectiveRoles: string[]; approved: boolean } {
  if (requestedRole === "Patient" || requestedRole === "Family Member") {
    return { effectiveRoles: [requestedRole], approved: true };
  }
  return { effectiveRoles: ["Patient"], approved: false };
}

export const getMe = functions.https.onRequest(async (req, res) => {
  setCors(res);
  if (req.method === "OPTIONS") { res.status(204).send(""); return; }
  if (req.method !== "GET") { res.status(405).json({ error: "Method not allowed" }); return; }
  try {
    const decoded = await getUserFromToken(req);
    const uid = decoded.uid;
    const docRef = db.collection("users").doc(uid);
    await db.runTransaction(async (t) => {
      const snap = await t.get(docRef);
      if (!snap.exists) {
        t.set(docRef, {
          userId: uid,
          locale: "Telugu",
          requestedRole: "Patient",
          effectiveRoles: ["Patient"],
          approved: true,
          phone: decoded.phone_number || "",
          createdAt: new Date().toISOString(),
        });
      }
    });
    const doc = await docRef.get();
    const data = doc.data()!;
    res.status(200).json({
      userId: data.userId,
      locale: data.locale,
      requestedRole: data.requestedRole,
      effectiveRoles: data.effectiveRoles,
      approved: data.approved,
      phone: data.phone,
    });
  } catch (e: any) {
    console.error("getMe error:", e.message);
    res.status(401).json({ error: "Unauthorized - Invalid or revoked token", detail: e.message });
  }
});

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
    const docRef = db.collection("users").doc(uid);
    await db.runTransaction(async (t) => {
      const snap = await t.get(docRef);
      if (!snap.exists) {
        const eff = requestedRole ? calcEffective(requestedRole) : { effectiveRoles: ["Patient"], approved: true };
        t.set(docRef, {
          userId: uid,
          locale: locale || "Telugu",
          requestedRole: requestedRole || "Patient",
          effectiveRoles: eff.effectiveRoles,
          approved: eff.approved,
          phone: decoded.phone_number || "",
          createdAt: new Date().toISOString(),
        });
      } else {
        const update: any = {};
        if (locale) update.locale = locale;
        if (requestedRole) {
          const eff = calcEffective(requestedRole);
          update.requestedRole = requestedRole;
          update.effectiveRoles = eff.effectiveRoles;
          update.approved = eff.approved;
        }
        t.update(docRef, update);
      }
    });
    const updated = await docRef.get();
    const data = updated.data()!;
    res.status(200).json({
      userId: data.userId,
      locale: data.locale,
      requestedRole: data.requestedRole,
      effectiveRoles: data.effectiveRoles,
      approved: data.approved,
      phone: data.phone,
    });
  } catch (e: any) {
    console.error("updatePreferences error:", e.message);
    res.status(401).json({ error: "Unauthorized", detail: e.message });
  }
});