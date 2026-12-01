"use strict";
var __createBinding = (this && this.__createBinding) || (Object.create ? (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    var desc = Object.getOwnPropertyDescriptor(m, k);
    if (!desc || ("get" in desc ? !m.__esModule : desc.writable || desc.configurable)) {
      desc = { enumerable: true, get: function() { return m[k]; } };
    }
    Object.defineProperty(o, k2, desc);
}) : (function(o, m, k, k2) {
    if (k2 === undefined) k2 = k;
    o[k2] = m[k];
}));
var __setModuleDefault = (this && this.__setModuleDefault) || (Object.create ? (function(o, v) {
    Object.defineProperty(o, "default", { enumerable: true, value: v });
}) : function(o, v) {
    o["default"] = v;
});
var __importStar = (this && this.__importStar) || (function () {
    var ownKeys = function(o) {
        ownKeys = Object.getOwnPropertyNames || function (o) {
            var ar = [];
            for (var k in o) if (Object.prototype.hasOwnProperty.call(o, k)) ar[ar.length] = k;
            return ar;
        };
        return ownKeys(o);
    };
    return function (mod) {
        if (mod && mod.__esModule) return mod;
        var result = {};
        if (mod != null) for (var k = ownKeys(mod), i = 0; i < k.length; i++) if (k[i] !== "default") __createBinding(result, mod, k[i]);
        __setModuleDefault(result, mod);
        return result;
    };
})();
Object.defineProperty(exports, "__esModule", { value: true });
exports.updatePreferences = exports.getMe = void 0;
const functions = __importStar(require("firebase-functions"));
const admin = __importStar(require("firebase-admin"));
admin.initializeApp();
const db = admin.firestore();
const ALLOWED_ROLES = ["Patient", "Pharmacy", "Doctor", "Hospital Admin", "Family Member"];
async function getUserFromToken(req) {
    const authHeader = req.headers.authorization || "";
    if (!authHeader.startsWith("Bearer ")) {
        throw new Error("UNAUTHORIZED");
    }
    const idToken = authHeader.split("Bearer ")[1];
    return await admin.auth().verifyIdToken(idToken);
}
function setCors(res) {
    res.set("Access-Control-Allow-Origin", "*");
    res.set("Access-Control-Allow-Headers", "Content-Type, Authorization");
    res.set("Access-Control-Allow-Methods", "GET, PATCH, OPTIONS");
}
// GET /v1/me
exports.getMe = functions.https.onRequest(async (req, res) => {
    setCors(res);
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
        const doc = await db.collection("users").doc(decoded.uid).get();
        if (!doc.exists) {
            res.status(404).json({ error: "Profile not found" });
            return;
        }
        const data = doc.data();
        const out = {
            userId: data.userId,
            locale: data.locale,
            requestedRole: data.requestedRole,
            effectiveRoles: data.effectiveRoles,
            approved: data.approved,
            phone: data.phone,
        };
        res.status(200).json(out);
    }
    catch {
        res.status(401).json({ error: "Unauthorized - Invalid or revoked token" });
    }
});
// PATCH /v1/me/preferences
exports.updatePreferences = functions.https.onRequest(async (req, res) => {
    setCors(res);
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
        const { locale, requestedRole } = (req.body || {});
        if (requestedRole && !ALLOWED_ROLES.includes(requestedRole)) {
            res.status(400).json({ error: "Invalid role" });
            return;
        }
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
    }
    catch {
        res.status(401).json({ error: "Unauthorized" });
    }
});
//# sourceMappingURL=index.js.map