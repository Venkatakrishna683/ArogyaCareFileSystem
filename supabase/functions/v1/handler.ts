import { sha256Hex } from "../_shared/sha256.ts";
const bucket = "prescription-images-v1";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Config = {
  url?: string; anonKey?: string; serviceKey?: string; writerKey?: string;
  allowedOrigins?: string; corsMode?: string;
  functionSlug?: string;
};

const corsHeaders = "authorization, apikey, content-type, idempotency-key";

class RequestError extends Error {
  readonly status: number;

  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

function checkOcrResponse(result: Response) {
  if (result.status === 404) throw new RequestError(404, "Draft not found");
  if (result.status === 409) throw new RequestError(409, "Draft, image or OCR request conflicts with current state");
  if (!result.ok) throw new RequestError(502, "OCR service unavailable");
}


function json(data: unknown, status = 200): Response {
  return Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
}

function object(value: unknown, field: string): Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new RequestError(400, field + " must be an object");
  }
  return value as Record<string, unknown>;
}

function optionalText(value: unknown, field: string): string | null {
  if (value == null) return null;
  if (typeof value !== "string" || value.length > 250 || value.includes("\0")) {
    throw new RequestError(400, field + " must be text of at most 250 characters");
  }
  return value.trim() || null;
}

function optionalBoolean(value: unknown, field: string): boolean | null {
  if (value == null) return null;
  if (typeof value !== "boolean") throw new RequestError(400, field + " must be a boolean");
  return value;
}

async function jsonBody(request: Request) {
  try {
    return object(await request.json(), "Body");
  } catch {
    throw new RequestError(400, "Expected a JSON body");
  }
}

function draftVersion(body: Record<string, unknown>) {
  const version = body.version;
  if (typeof version !== "number" || !Number.isInteger(version) || version < 1 || version > 2147483647) {
    throw new RequestError(400, "version must be a positive integer");
  }
  return version;
}

function draftDetails(body: Record<string, unknown>) {
  const issueDate = optionalText(body.issue_date, "issue_date");
  if (issueDate !== null) {
    const parsed = new Date(issueDate + "T00:00:00Z");
    if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(issueDate) ||
        issueDate.startsWith("0000") || Number.isNaN(parsed.getTime()) ||
        parsed.toISOString().slice(0, 10) !== issueDate) {
      throw new RequestError(400, "issue_date must be a valid YYYY-MM-DD date");
    }
  }

  const items = body.medicines === undefined ? [] : body.medicines;
  if (!Array.isArray(items) || items.length > 100) {
    throw new RequestError(400, "medicines must be an array of at most 100 items");
  }
  const medicines = items.map((item: unknown, index: number) => {
    const field = "medicines[" + index + "]";
    const medicine = object(item, field);
    const duration = medicine.duration_days;
    if (duration != null && (typeof duration !== "number" || !Number.isInteger(duration) ||
        duration < 1 || duration > 2147483647)) {
      throw new RequestError(400, field + ".duration_days must be a positive integer");
    }
    return {
      name: optionalText(medicine.name, field + ".name"),
      dose: optionalText(medicine.dose, field + ".dose"),
      duration_days: duration ?? null,
      frequency: optionalText(medicine.frequency, field + ".frequency"),
      morning: optionalBoolean(medicine.morning, field + ".morning"),
      afternoon: optionalBoolean(medicine.afternoon, field + ".afternoon"),
      night: optionalBoolean(medicine.night, field + ".night"),
    };
  });
  return {
    details: {
      doctor_name: optionalText(body.doctor_name, "doctor_name"),
      hospital_name: optionalText(body.hospital_name, "hospital_name"),
      issue_date: issueDate,
    },
    medicines,
  };
}

function corsOrigin(value: string, development: boolean): string | null {
  if (!URL.canParse(value)) return null;
  const url = new URL(value);
  const host = url.hostname;
  // Require the browser's canonical serialization, including ASCII IDNs and
  // omitted default ports. Reject DNS aliases with a trailing dot.
  if (url.origin !== value || host.endsWith(".") || host.includes("*") ||
      host === "0.0.0.0" || host === "[::]") return null;
  const loopback = host === "localhost" || host.endsWith(".localhost") ||
    /^127\.\d+\.\d+\.\d+$/.test(host) || host === "[::1]" ||
    /^\[::ffff:7f[0-9a-f]{2}:[0-9a-f]{1,4}\]$/.test(host);
  if (loopback && !development) return null;
  return url.protocol === "https:" || development && loopback && url.protocol === "http:"
    ? value : null;
}

export function createHandler(config: Config, http: typeof fetch = fetch, decode?: DecodeImage) {
  const runtimePrefix = "/" + (config.functionSlug ?? "v1") + "/";
  const gatewayPrefix = "/functions/v1" + runtimePrefix;
  const mode = config.corsMode ?? "production";
  if (mode !== "production" && mode !== "development") throw new Error("Invalid KAN7_CORS_MODE");
  const development = mode === "development";
  const allowedOrigins = new Set((config.allowedOrigins?.split(",") ?? []).map((entry) => {
    const value = corsOrigin(entry.trim(), development);
    if (!value) throw new Error("Invalid KAN7_ALLOWED_ORIGINS entry");
    return value;
  }));
  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("Origin");
    const allowedOrigin = origin !== null && allowedOrigins.has(origin) ? origin : null;
    const preflight = request.method === "OPTIONS";
    const response = origin !== null && !allowedOrigin
      ? json({ error: "CORS origin denied" }, 403)
      : await handle(request, allowedOrigin);
    response.headers.append("Vary", preflight
      ? "Origin, Access-Control-Request-Method, Access-Control-Request-Headers"
      : "Origin");
    if (allowedOrigin) response.headers.set("Access-Control-Allow-Origin", allowedOrigin);
    return response;
  };

  async function handle(request: Request, allowedOrigin: string | null): Promise<Response> {
    let validatingUpload = false;
    try {
      const pathname = new URL(request.url).pathname;
      // The hosted runtime keeps the function slug and strips /functions/v1.
      const runtimePath = pathname.startsWith(gatewayPrefix)
        ? pathname.slice("/functions/v1".length)
        : pathname;
      const path = runtimePath.startsWith(runtimePrefix)
        ? "/v1/" + runtimePath.slice(runtimePrefix.length)
        : runtimePath;
      const create = /^\/v1\/patients\/([^/]+)\/drafts$/.exec(path);
      const draft = /^\/v1\/drafts\/([^/]+)(\/(?:confirm|image|review|ocr))?$/.exec(path);
      if (!create && !draft) throw new RequestError(404, "Route not found");
      const method = draft?.[2] === "/image" ? "PUT" : create || draft?.[2] ? "POST" : "GET";
      const editable = Boolean(draft && !draft[2]);
      if (request.method === "OPTIONS") {
        const methods = editable ? ["GET", "PATCH"] : [method];
        const requestedMethod = request.headers.get("Access-Control-Request-Method") ?? "";
        const requestedHeaders = (request.headers.get("Access-Control-Request-Headers") ?? "")
          .toLowerCase().split(",").map((header) => header.trim()).filter(Boolean);
        if (!allowedOrigin || !methods.includes(requestedMethod) ||
            requestedHeaders.some((header) => !corsHeaders.split(", ").includes(header))) {
          throw new RequestError(403, "CORS preflight denied");
        }
        return new Response(null, { status: 204, headers: {
          "Access-Control-Allow-Methods": methods.join(", "),
          "Access-Control-Allow-Headers": corsHeaders,
          "Cache-Control": "no-store",
        } });
      }
      if (request.method !== method && !(editable && request.method === "PATCH")) {
        return Response.json({ error: "Method not allowed" }, {
          status: 405,
          headers: { Allow: editable ? "GET, PATCH" : method, "Cache-Control": "no-store" },
        });
      }

      const token = /^Bearer ([^\s]+)$/i.exec(request.headers.get("Authorization") ?? "")?.[1];
      if (!token) throw new RequestError(401, "A Supabase access token is required");
      const { url, anonKey, serviceKey } = config;
      if (!url || !anonKey || !serviceKey) {
        throw new RequestError(500, "Supabase configuration unavailable");
      }

      const base = url.replace(/\/$/, "");
      const userHeaders = { apikey: anonKey, Authorization: "Bearer " + token };
      const auth = await http(base + "/auth/v1/user", { headers: userHeaders });
      if (auth.status === 401 || auth.status === 403 || auth.status === 400) {
        throw new RequestError(401, "Invalid Supabase access token");
      }
      if (!auth.ok) throw new RequestError(502, "Supabase Auth unavailable");
      const user = await auth.json();
      if (typeof user.id !== "string" || !uuid.test(user.id) ||
          user.role !== "authenticated" || user.is_anonymous === true) {
        throw new RequestError(401, "An authenticated Supabase user is required");
      }
      const actor = user.id.toLowerCase();
      const id = (create?.[1] ?? draft![1]).toLowerCase();
      if (!uuid.test(id)) throw new RequestError(400, "Expected a UUID");

      const serverHeaders = {
        apikey: serviceKey,
        Authorization: "Bearer " + serviceKey,
        "Content-Type": "application/json",
      };
      const rest = base + "/rest/v1";
      const requestKey = request.headers.get("Idempotency-Key");
      if (requestKey !== null && !/^[A-Za-z0-9._:-]{1,128}$/.test(requestKey)) {
        throw new RequestError(400, "Invalid Idempotency-Key");
      }
      const write = async (operation: string, payload: unknown, rpc = "kan7_write") => {
        const hexKey = config.writerKey;
        if (!hexKey || !/^[0-9a-f]{64}$/.test(hexKey)) {
          throw new RequestError(503, "Write authorization unavailable");
        }
        const key = await crypto.subtle.importKey(
          "raw", Uint8Array.from(hexKey.match(/../g)!, (pair) => parseInt(pair, 16)),
          { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
        );
        const message = JSON.stringify({
          aud: "kan7-write-v1", actor, issued_at: Math.floor(Date.now() / 1000), operation, key: requestKey, payload,
        });
        const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(message));
        const result = await http(rest + "/rpc/" + rpc, {
          method: "POST",
          headers: serverHeaders,
          body: JSON.stringify({
            p_request: message,
            p_signature: Array.from(new Uint8Array(signature), (byte) => byte.toString(16).padStart(2, "0")).join(""),
          }),
        });
        if (result.status === 503) throw new RequestError(503, "Write authorization unavailable");
        return result;
      };
      if (create) {
        if (id !== actor) throw new RequestError(403, "V1 supports self-uploads only");
        const result = requestKey === null
          ? await write("create_unkeyed", { draft_id: crypto.randomUUID() })
          : await write("create", { patient_id: id });
        if (result.status === 409) throw new RequestError(409, "Idempotency key conflict");
        if (!result.ok) throw new RequestError(502, "Draft creation failed");
        return json({ ...await result.json(), image_bucket: bucket }, 201);
      }

      const actorDraft = async () => {
        const response = await http(rest + "/prescription_drafts?id=eq." + id, { headers: userHeaders });
        if (!response.ok) throw new RequestError(502, "Draft retrieval failed");
        const [saved] = await response.json();
        if (!saved || saved.uploader_id !== actor || saved.patient_id !== actor) {
          throw new RequestError(404, "Draft not found");
        }
        return saved;
      };
      if (request.method === "GET") {
        const saved = await actorDraft();
        if (new URL(request.url).searchParams.get("include") !== "ocr") {
          return json({ ...saved, image_bucket: bucket });
        }
        const result = await write("ocr_read", { draft_id: id }, "kan10_read_ocr");
        checkOcrResponse(result);
        return json({ ...await result.json(), image_bucket: bucket });
      }
      const storagePath = "/storage/v1/object/";
      const objectPath = bucket + "/" + actor + "/" + id;
      const download = () => http(base + storagePath + "authenticated/" + objectPath, {
        headers: userHeaders, signal: AbortSignal.timeout(10000), redirect: "error",
      });

      if (method === "PUT") {
        if (!decode) throw new RequestError(503, "Image validation unavailable");
        if ((await actorDraft()).status !== "draft") throw new RequestError(409, "Draft already confirmed");
        validatingUpload = true;
        const media = await validateImage(request, decode);
        validatingUpload = false;
        const uploaded = await http(base + storagePath + objectPath, {
          method: "POST",
          headers: { ...userHeaders, "Content-Type": media.mime, "x-upsert": "false" },
          body: media.bytes,
          signal: AbortSignal.timeout(10000),
          redirect: "error",
        });
        if (!uploaded.ok) {
          const payload = await uploaded.json().catch(() => ({}));
          if (uploaded.status === 409 || String(payload.statusCode) === "409" || payload.error === "Duplicate") {
            const existing = await download();
            if (existing.ok) {
              const original = await validateImage(existing, decode);
              if (original.mime === media.mime && original.bytes.length === media.bytes.length &&
                  original.bytes.every((byte, i) => byte === media.bytes[i])) {
                return json({ image_bucket: bucket, image_path: actor + "/" + id });
              }
            }
            throw new RequestError(409, "Draft already has an uploaded image");
          }
          if ([400, 403, 404].includes(uploaded.status)) throw new RequestError(404, "Open draft not found");
          throw new RequestError(502, "Image upload failed");
        }
        return json({ image_bucket: bucket, image_path: actor + "/" + id }, 201);
      }

      const body = await jsonBody(request);
      const version = draftVersion(body);
      if (draft?.[2] === "/ocr") {
        const action = body.action;
        if ((action !== "start" && action !== "retry") || Object.keys(body).length !== 2) {
          throw new RequestError(400, "Send the draft version and OCR action");
        }
        if (requestKey === null) throw new RequestError(400, "Idempotency-Key is required for OCR");
        await actorDraft();
        if (!decode) throw new RequestError(503, "Image validation unavailable");
        const image = await download();
        if ([400, 403, 404].includes(image.status)) {
          throw new RequestError(409, "Upload a valid image before starting OCR");
        }
        if (!image.ok) throw new RequestError(502, "Image retrieval failed");
        const etag = image.headers.get("ETag");
        if (image.status !== 200 || !etag || !/^"[^"]{1,126}"$/.test(etag)) {
          throw new RequestError(409, "Upload a valid image before starting OCR");
        }
        const media = await validateImage(image, decode);
        const result = await write("ocr_start", {
          draft_id: id, version, action, image_proof: {
            etag, size: media.bytes.length, mime: media.mime, sha256: await sha256Hex(media.bytes),
          },
        }, "kan10_start_ocr");
        checkOcrResponse(result);
        return json({ jobId: await result.json() }, 202);
      }
      const reviewing = draft?.[2] === "/review";
      const editing = request.method === "PATCH";
      if (!editing && Object.keys(body).some((field) => field !== "version")) {
        throw new RequestError(400, "Send only the draft version");
      }
      if (editing || reviewing) {
        const saved = editing ? draftDetails(body) : null;
        const response = await write(reviewing ? "review" : "edit", {
          draft_id: id, version, details: saved?.details ?? null, medicines: saved?.medicines ?? null,
        });
        if (response.status === 404) throw new RequestError(404, "Draft not found");
        if (response.status === 409) throw new RequestError(409, "Draft changed or already confirmed");
        if (!response.ok) throw new RequestError(502, "Draft update failed");
        return json({ ...await response.json(), image_bucket: bucket });
      }
      if (requestKey === null) throw new RequestError(400, "Idempotency-Key is required for confirmation");
      if (!decode) throw new RequestError(503, "Image validation unavailable");
      const saved = await actorDraft();
      let imageProof;
      if (saved.status !== "confirmed") {
        if (saved.version !== version || saved.reviewed_version !== version) {
          throw new RequestError(409, "Review the current draft version before confirming");
        }
        const image = await download();
        if ([400, 403, 404].includes(image.status)) {
          throw new RequestError(409, "Upload a valid image before confirming");
        }
        if (!image.ok) throw new RequestError(502, "Image retrieval failed");
        const media = await validateImage(image, decode);
        const etag = image.headers.get("ETag");
        if (image.status !== 200 || !etag || !/^"[^"]+"$/.test(etag)) {
          throw new RequestError(409, "Upload a valid image before confirming");
        }
        imageProof = { etag, size: media.bytes.length, mime: media.mime };
      }
      const result = await write("confirm", { draft_id: id, version, image_proof: imageProof });
      if (result.status === 404 || result.status === 409) {
        const error = await result.json();
        if (error.code === "PT404") throw new RequestError(404, "Draft not found");
        if (error.code === "PT409") {
          if (error.message === "Idempotency key already used for a different request") {
            throw new RequestError(409, "Idempotency key conflict");
          }
          if (error.message === "Review the current draft version before confirming") {
            throw new RequestError(409, error.message);
          }
          throw new RequestError(409, "Upload a valid image before confirming");
        }
      }
      if (!result.ok) throw new RequestError(502, "Prescription confirmation failed");
      return json({ ...await result.json(), image_bucket: bucket });
    } catch (error) {
      if (error instanceof OversizedImage && validatingUpload) {
        console.info('KAN7 image staging rejected oversized body (413)');
        return json({ error: error.message }, 413);
      }
      if (error instanceof InvalidImage) return json({ error: error.message }, 422);
      if (error instanceof RequestError) return json({ error: error.message }, error.status);
      return json({ error: "Unexpected prescription service error" }, 500);
    }
  }
}
import { InvalidImage, OversizedImage, validateImage, type DecodeImage } from "./image-validation.ts";
