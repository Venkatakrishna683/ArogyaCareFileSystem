import { extractOcr, type OcrImage } from "../functions/_shared/ocr.ts";
import { selectOcrProvider } from "../functions/_shared/ocr-provider.ts";
import type { VisionDependencies } from "../functions/_shared/ocr-google-vision.ts";
import { sha256Hex } from "../functions/_shared/sha256.ts";
import type { FixtureProvider } from "./ocr-fixture.ts";

export interface WorkerConnection {
  query(sql: string, params?: unknown[]): Promise<{ rows: Array<Record<string, unknown>> }>;
}

type Lease = { jobId: string; leaseFence: string };
type Claim = Lease & {
  leaseExpiresAt: string;
  imagePath: string;
  imageProof: { sha256: string; mime: OcrImage["mime"]; size: number };
};

export interface WorkerOptions {
  env: { KAN10_OCR_PROVIDER?: string };
  fixture: FixtureProvider;
  vision?: VisionDependencies;
  storage?: {
    origin: string;
    // A trusted issuer resolves the object from the live lease, never from a caller-supplied path.
    signedUrl(lease: Lease, signal: AbortSignal): Promise<string>;
    transport?: typeof fetch;
  };
}

type Storage = NonNullable<WorkerOptions["storage"]>;
const objectName = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;
const maxBytes = 5 * 1024 * 1024;

function validateStorage(storage: WorkerOptions["storage"]): asserts storage is Storage {
  if (storage && typeof storage.signedUrl === "function" && typeof storage.origin === "string") {
    try {
      const url = new URL(storage.origin);
      if (url.protocol === "https:" && url.origin === storage.origin) return;
    } catch { /* Do not expose the configured value. */ }
  }
  throw new Error("Vision requires a private Storage origin and lease-bound URL issuer");
}

async function download(storage: Storage, claim: Claim, signal: AbortSignal): Promise<OcrImage | string> {
  const { jobId, leaseFence, imagePath, imageProof: { size, mime } } = claim;
  const parts = imagePath.split("/");
  if (parts.length !== 2 || !parts.every((part) => objectName.test(part)) ||
      !Number.isSafeInteger(size) || size < 1 || size > maxBytes ||
      !["image/png", "image/jpeg", "image/webp"].includes(mime)) return "IMAGE_CHANGED";

  const url = new URL(await storage.signedUrl({ jobId, leaseFence }, signal));
  signal.throwIfAborted();
  if (url.origin !== storage.origin || url.username || url.password || url.hash ||
      url.pathname !== "/storage/v1/object/sign/prescription-images-v1/" + imagePath ||
      !url.searchParams.get("token")) return "IMAGE_CHANGED";

  const response = await (storage.transport ?? fetch)(url.href, {
    signal, redirect: "error", credentials: "omit", cache: "no-store", referrerPolicy: "no-referrer",
  });
  const reader = response.body?.getReader();
  try {
    if (response.status === 408 || response.status === 504) return "TIMEOUT";
    if (response.status === 429 || response.status >= 500) return "PROVIDER_ERROR";
    if (response.status !== 200 || !reader) return "UNREADABLE_IMAGE";
    const length = response.headers.get("content-length");
    if (response.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== mime ||
        (length !== null && Number(length) !== size)) return "IMAGE_CHANGED";

    const bytes = new Uint8Array(size);
    let offset = 0;
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      if (offset + chunk.value.length > size) return "IMAGE_CHANGED";
      bytes.set(chunk.value, offset);
      offset += chunk.value.length;
    }
    return offset === size ? { bytes, mime } : "IMAGE_CHANGED";
  } finally {
    void reader?.cancel().catch(() => {});
  }
}

async function privateImage(storage: Storage, claim: Claim): Promise<OcrImage | string> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<string>((resolve) => {
    timer = setTimeout(() => {
      resolve("TIMEOUT");
      controller.abort();
    }, 10_000);
  });
  try {
    return await Promise.race([download(storage, claim, controller.signal), deadline]);
  } catch {
    return "PROVIDER_ERROR";
  } finally {
    clearTimeout(timer);
  }
}

/** Server-only. Use a dedicated connection with the restricted worker role. */
export async function runOcrOnce(db: WorkerConnection, options: WorkerOptions) {
  const { fixture, env, vision } = options;
  const provider = selectOcrProvider(env.KAN10_OCR_PROVIDER, fixture, vision);
  const storage = provider === fixture ? undefined : options.storage;
  if (provider !== fixture) validateStorage(storage);
  const role = await db.query("select current_user as role");
  if (role.rows[0]?.role !== "kan10_worker") throw new Error("Restricted OCR worker role required");

  const claim = (await db.query("select kan10_private.claim_ocr() as value")).rows[0]?.value as Claim | null;
  if (!claim) return null;
  const { jobId, leaseFence, imageProof } = claim;
  const fail = async (code: string) =>
    (await db.query("select kan10_private.fail_ocr($1, $2, $3) as value", [jobId, leaseFence, code])).rows[0]?.value;

  const leaseEnd = Date.parse(claim.leaseExpiresAt);
  if (storage && !(leaseEnd > Date.now())) return await fail("TIMEOUT");
  const image = storage ? await privateImage(storage, claim) : fixture.imageFor(imageProof.sha256);
  if (typeof image === "string") return await fail(image);
  if (!image) return await fail("UNREADABLE_IMAGE");
  if (image.mime !== imageProof.mime || image.bytes.length !== imageProof.size) return await fail("IMAGE_CHANGED");
  const digest = await sha256Hex(image.bytes);
  if (digest !== imageProof.sha256) return await fail("IMAGE_CHANGED");

  const budget = storage ? Math.min(10_000, leaseEnd - Date.now()) : 10_000;
  if (budget <= 0) return await fail("TIMEOUT");
  const outcome = await extractOcr(provider, image, budget);
  if (outcome.status === "manual_entry_required") {
    const { code } = outcome.error;
    // SQL derives retry eligibility from the persisted code alone.
    return await fail(!outcome.canRetry && (code === "PROVIDER_ERROR" || code === "TIMEOUT")
      ? "PROVIDER_REJECTED" : code);
  }
  return (await db.query("select kan10_private.complete_ocr($1, $2, $3, $4) as value",
    [jobId, leaseFence, digest, outcome.result])).rows[0]?.value;
}