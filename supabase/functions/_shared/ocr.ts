export type SourceLanguage = "en" | "te" | "hi" | "kn" | "unknown";
export type ReviewFlag = "none" | "uncertain" | "missing";

export interface OcrImage {
  readonly bytes: Uint8Array;
  readonly mime: "image/jpeg" | "image/png" | "image/webp";
}

/** Implementations map provider-specific responses to the candidate schema. The boundary validates it. */
export interface OcrAdapter {
  recognize(image: OcrImage, signal: AbortSignal): Promise<unknown>;
}

export interface Evidence {
  snippet: string;
  /** Top-left origin, normalized to the source image. */
  box?: { x: number; y: number; width: number; height: number };
}

export interface OcrField<T> {
  value: T | null;
  reviewFlag: ReviewFlag;
  provenance: Evidence | null;
}

export interface OcrResult {
  schemaVersion: 1;
  sourceLanguage: SourceLanguage;
  rows: Array<{
    name: OcrField<string>;
    dose: OcrField<string>;
    duration_days: OcrField<number>;
  }>;
}

type FailureCode =
  | "MALFORMED_OUTPUT"
  | "UNSUPPORTED_LANGUAGE"
  | "UNREADABLE_IMAGE"
  | "TIMEOUT"
  | "PROVIDER_ERROR";

export type OcrOutcome =
  | { status: "draft_ready"; result: OcrResult }
  | { status: "manual_entry_required"; error: { code: FailureCode }; canRetry: boolean };

class InvalidOutput extends Error {}

export class OcrAdapterError extends Error {
  readonly code: "TIMEOUT" | "PROVIDER_ERROR";
  readonly canRetry: boolean;

  constructor(code: "TIMEOUT" | "PROVIDER_ERROR", canRetry: boolean) {
    super(code);
    this.code = code;
    this.canRetry = canRetry;
  }
}

function adapterFailure(error: unknown): OcrOutcome {
  return error instanceof OcrAdapterError
    ? failure(error.code, error.canRetry)
    : failure("PROVIDER_ERROR", true);
}

function record(input: unknown, allowed: string[]): Record<string, unknown> {
  if (input === null || typeof input !== "object" ||
      ![Object.prototype, null].includes(Object.getPrototypeOf(input)) ||
      Reflect.ownKeys(input).some((key) => typeof key !== "string" || !allowed.includes(key))) {
    throw new InvalidOutput();
  }
  return input as Record<string, unknown>;
}

function boundedText(input: unknown): string {
  if (typeof input !== "string" || input.length > 250 || !input.trim() || input.includes("\0")) {
    throw new InvalidOutput();
  }
  return input;
}

function durationDays(input: unknown): number {
  if (typeof input !== "number" || !Number.isInteger(input) || input < 1 || input > 2147483647) {
    throw new InvalidOutput();
  }
  return input;
}

function fraction(input: unknown): number {
  if (typeof input !== "number" || !Number.isFinite(input) || input < 0 || input > 1) {
    throw new InvalidOutput();
  }
  return input;
}

function evidence(input: unknown): Evidence {
  const source = record(input, ["snippet", "box"]);
  const snippet = boundedText(source.snippet);
  if (source.box === undefined) return { snippet };
  const box = record(source.box, ["x", "y", "width", "height"]);
  const x = fraction(box.x);
  const y = fraction(box.y);
  const width = fraction(box.width);
  const height = fraction(box.height);
  if (width === 0 || height === 0 || x + width > 1 || y + height > 1) throw new InvalidOutput();
  return { snippet, box: { x, y, width, height } };
}

function field<T>(input: unknown, parse: (value: unknown) => T): OcrField<T> {
  if (input == null) return { value: null, reviewFlag: "missing", provenance: null };
  const candidate = record(input, ["value", "reviewFlag", "provenance"]);
  const provenance = candidate.provenance == null ? null : evidence(candidate.provenance);
  const value = candidate.value == null ? null : parse(candidate.value);
  const flag = candidate.reviewFlag;
  if (flag !== "none" && flag !== "uncertain" && flag !== "missing") throw new InvalidOutput();
  if (flag === "none" && (value === null || provenance === null)) throw new InvalidOutput();
  if (flag === "missing" && value !== null) throw new InvalidOutput();
  return { value: flag === "none" ? value : null, reviewFlag: flag, provenance };
}

function failure(code: FailureCode, canRetry = false): OcrOutcome {
  return { status: "manual_entry_required", error: { code }, canRetry };
}

/** Candidate schema: {sourceLanguage?, rows} or {status: "unreadable"}. */
export function normalizeOcrOutput(input: unknown): OcrOutcome {
  try {
    const candidate = record(input, ["sourceLanguage", "rows", "status"]);
    if (candidate.status === "unreadable") {
      if (Object.keys(candidate).length !== 1) throw new InvalidOutput();
      return failure("UNREADABLE_IMAGE");
    }
    if (candidate.status !== undefined) throw new InvalidOutput();
    const language = candidate.sourceLanguage ?? "unknown";
    if (typeof language !== "string" || language.length > 16 || !language.trim()) {
      throw new InvalidOutput();
    }
    if (language !== "en" && language !== "te" && language !== "hi" &&
        language !== "kn" && language !== "unknown") {
      return failure("UNSUPPORTED_LANGUAGE");
    }
    if (!Array.isArray(candidate.rows) || candidate.rows.length > 100) throw new InvalidOutput();
    const rows = Array.from(candidate.rows, (input) => {
      const row = record(input, ["name", "dose", "duration_days"]);
      return {
        name: field(row.name, boundedText),
        dose: field(row.dose, boundedText),
        duration_days: field(row.duration_days, durationDays),
      };
    });
    if (!rows.some((row) => Object.values(row).some((item) => item.provenance !== null))) {
      return failure("UNREADABLE_IMAGE");
    }
    return { status: "draft_ready", result: { schemaVersion: 1, sourceLanguage: language, rows } };
  } catch {
    return failure("MALFORMED_OUTPUT");
  }
}

export async function extractOcr(
  adapter: OcrAdapter,
  image: OcrImage,
  timeoutMs = 10_000,
): Promise<OcrOutcome> {
  if (!Number.isInteger(timeoutMs) || timeoutMs < 1 || timeoutMs > 2_147_483_647) {
    throw new RangeError("Invalid OCR timeout");
  }
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<OcrOutcome>((resolve) => {
    timer = setTimeout(() => {
      resolve(failure("TIMEOUT", true));
      controller.abort();
    }, timeoutMs);
  });
  try {
    const recognition = adapter.recognize(image, controller.signal)
      .then(normalizeOcrOutput, adapterFailure);
    return await Promise.race([recognition, deadline]);
  } catch (error) {
    return adapterFailure(error);
  } finally {
    clearTimeout(timer);
  }
}
