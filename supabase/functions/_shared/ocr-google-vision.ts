import { OcrAdapterError, type OcrAdapter, type OcrField, type OcrImage } from "./ocr.ts";

const endpoint = "https://vision.googleapis.com/v1/images:annotate";
const maxImageBytes = 5 * 1024 * 1024;
const maxResponseBytes = 2 * 1024 * 1024;
const minimumWordConfidence = 0.9;

export interface VisionDependencies {
  transport: typeof fetch;
  accessToken(signal: AbortSignal): Promise<string>;
}

type JsonObject = Record<string, unknown>;
type MedicineRow = { name: OcrField<string>; dose: OcrField<string>; duration_days: OcrField<number> };

class MalformedVision extends Error {}

function object(input: unknown): JsonObject {
  if (input === null || typeof input !== "object" || Array.isArray(input)) throw new MalformedVision();
  return input as JsonObject;
}

function array(input: unknown): unknown[] {
  if (input === undefined) return [];
  if (!Array.isArray(input)) throw new MalformedVision();
  return input;
}

const labels: Readonly<Record<string, keyof MedicineRow>> = {
  medicine: "name", dose: "dose", duration: "duration_days",
  "మందు": "name", "మోతాదు": "dose", "వ్యవధి": "duration_days",
  "दवा": "name", "खुराक": "dose", "अवधि": "duration_days",
  "ಔಷಧಿ": "name", "ಡೋಸ್": "dose", "ಅವಧಿ": "duration_days",
};

const digits = "[0-9౦-౯०-९೦-೯]";
const days = new RegExp(`^(${digits}{1,10})\\s+(?:day|days|రోజులు|రోజు|दिन|ದಿನ|ದಿನಗಳು)$`, "iu");
const dose = new RegExp(`^${digits}+(?:\\.${digits}+)?\\s*(?:mg|mcg|µg|μg|g|ml|iu|tablets?|capsules?)$`, "iu");
const digitStarts = [0x30, 0x0c66, 0x0966, 0x0ce6];

function durationDays(text: string): number | null {
  const printed = days.exec(text)?.[1];
  if (!printed) return null;
  const zero = digitStarts.find((start) => printed.charCodeAt(0) >= start && printed.charCodeAt(0) <= start + 9);
  if (zero === undefined) return null;
  const digitValues = Array.from(printed, (digit) => digit.charCodeAt(0) - zero);
  if (digitValues.some((digit) => digit < 0 || digit > 9)) return null;
  const parsed = Number(digitValues.join(""));
  return parsed > 0 && parsed <= 2147483647 ? parsed : null;
}

function field<T>(snippets: string[] | undefined, trusted: boolean, parse: (text: string) => T | null): OcrField<T> {
  const snippet = snippets?.[0];
  if (!snippet) return { value: null, reviewFlag: "missing", provenance: null };
  const value = trusted && snippets?.length === 1 && snippet.length <= 250 ? parse(snippet) : null;
  return { value, reviewFlag: value === null ? "uncertain" : "none", provenance: { snippet: snippet.slice(0, 250) } };
}

// High character confidence does not separate a name from embedded directions.
const instructions = /(?:\p{Nd}\s*-\s*\p{Nd}\s*-\s*\p{Nd}|(?:^|\s)(?:once|twice|daily|weekly|nightly|tablets?|capsules?|days?|weeks?|qty|quantity)(?:\s|$)|\p{Nd}\s*(?:days?|weeks?|tablets?|capsules?|రోజులు|दिन|ದಿನಗಳು)(?:\s|$))/iu;

function medicineRow(line: string, trusted: boolean): MedicineRow | null {
  const fields = new Map<keyof MedicineRow, string[]>();
  let allLabeled = true;
  for (const part of line.split("|")) {
    const match = /^\s*([^:]+):\s*([^\0]*?)\s*$/u.exec(part);
    const label = match?.[1].trim().toLowerCase() ?? "";
    if (!Object.hasOwn(labels, label)) {
      if (part.trim()) allLabeled = false;
      continue;
    }
    if (!match?.[2]) continue;
    const key = labels[label];
    fields.set(key, [...fields.get(key) ?? [], match[2]]);
  }
  if (fields.size === 0) return null;
  const singleRow = trusted && allLabeled && ![...fields.values()].some((values) => values.length > 1);
  const name = field(fields.get("name"), singleRow, (text) =>
    !instructions.test(text) && /^(?=.*\p{L})[\p{L}\p{M}\p{N} .’'-]+$/u.test(text) &&
      !/(?:^|\s)(?:or|and|లేదా|మరియు|या|और|ಅಥವಾ|ಮತ್ತು)(?:\s|$)/iu.test(text) ? text : null);
  // A valid dose or duration still needs an unambiguous medicine association.
  return {
    name,
    dose: field(fields.get("dose"), name.value !== null, (text) => dose.test(text) ? text : null),
    duration_days: field(fields.get("duration_days"), name.value !== null, durationDays),
  };
}

function textMetadata(pages: unknown[]) {
  const languages = new Set<string>();
  const confidenceByLine = new Map<string, number>();
  function property(node: JsonObject): JsonObject {
    const props = node.property === undefined ? {} : object(node.property);
    for (const item of array(props.detectedLanguages)) {
      const code = object(item).languageCode;
      if (typeof code !== "string" || !/^[a-z]{2,3}(?:-[a-z0-9]{1,8})*$/i.test(code) || code.length > 40) {
        throw new MalformedVision();
      }
      const base = code.toLowerCase().split("-")[0];
      if (base !== "und") languages.add(base);
    }
    return props;
  }

  for (const item of pages) {
    const page = object(item);
    property(page);
    for (const item of array(page.blocks)) {
      const block = object(item);
      property(block);
      for (const item of array(block.paragraphs)) {
        const paragraph = object(item);
        property(paragraph);
        let line = "";
        let minimum = 1;
        const save = () => {
          const key = line.trim();
          if (key) confidenceByLine.set(key, confidenceByLine.has(key) ? 0 : minimum);
          line = "";
          minimum = 1;
        };
        for (const item of array(paragraph.words)) {
          const word = object(item);
          property(word);
          const score = word.confidence;
          if (score !== undefined && (typeof score !== "number" || !(score >= 0 && score <= 1))) {
            throw new MalformedVision();
          }
          for (const item of array(word.symbols)) {
            const symbol = object(item);
            if (typeof symbol.text !== "string" || !symbol.text || /[\r\n\0]/u.test(symbol.text)) {
              throw new MalformedVision();
            }
            const marker = property(symbol).detectedBreak;
            const end = marker === undefined ? {} : object(marker);
            const addBreak = () => {
              if (end.type === "SPACE" || end.type === "SURE_SPACE") line += " ";
              if (end.type === "EOL_SURE_SPACE" || end.type === "HYPHEN" || end.type === "LINE_BREAK") save();
            };
            if (end.isPrefix === true) addBreak();
            line += symbol.text;
            minimum = Math.min(minimum, typeof score === "number" ? score : 0);
            if (end.isPrefix !== true) addBreak();
          }
          // A reconstructed line must match the original OCR text exactly.
        }
        save();
      }
    }
  }
  return { languages, confidenceByLine };
}

function candidate(input: unknown) {
  const responses = array(object(input).responses);
  if (responses.length !== 1) throw new MalformedVision();
  const image = object(responses[0]);
  if (image.error !== undefined) {
    const code = object(image.error).code;
    if (typeof code !== "number" || !Number.isInteger(code) || code < 1 || code > 16) {
      throw new MalformedVision();
    }
    throw new OcrAdapterError(code === 4 ? "TIMEOUT" : "PROVIDER_ERROR", [2, 4, 8, 10, 13, 14].includes(code));
  }
  if (image.fullTextAnnotation === undefined) return { status: "unreadable" };
  const annotation = object(image.fullTextAnnotation);
  const text = annotation.text;
  if (text === undefined || text === "") return { status: "unreadable" };
  if (typeof text !== "string" || text.length > 65536 || text.includes("\0")) throw new MalformedVision();
  const { languages, confidenceByLine } = textMetadata(array(annotation.pages));
  const unsupported = [...languages].find((language) => !["en", "te", "hi", "kn"].includes(language));
  if (unsupported) return { sourceLanguage: unsupported, rows: [] };
  const sourceLanguage = languages.size === 1 ? [...languages][0] : "unknown";
  const rows: MedicineRow[] = [];
  for (const line of text.split(/\r?\n/u)) {
    const row = medicineRow(line, sourceLanguage !== "unknown" &&
      (confidenceByLine.get(line.trim()) ?? 0) >= minimumWordConfidence);
    if (row) rows.push(row);
    if (rows.length > 100) throw new MalformedVision();
  }
  return { sourceLanguage, rows };
}

async function responseJson(response: Response): Promise<unknown> {
  const reader = response.body?.getReader();
  if (!reader) throw new MalformedVision();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let content = "";
  let bytes = 0;
  try {
    for (;;) {
      const chunk = await reader.read();
      if (chunk.done) break;
      bytes += chunk.value.length;
      if (bytes > maxResponseBytes) throw new MalformedVision();
      try {
        content += decoder.decode(chunk.value, { stream: true });
      } catch {
        throw new MalformedVision();
      }
    }
    try {
      return JSON.parse(content + decoder.decode());
    } catch {
      throw new MalformedVision();
    }
  } finally {
    // Cancel without awaiting a transport that has already missed its deadline.
    void reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

function base64(bytes: Uint8Array): string {
  const parts: string[] = [];
  // Multiples of three avoid introducing padding between encoded chunks.
  for (let offset = 0; offset < bytes.length; offset += 12288) {
    parts.push(btoa(String.fromCharCode(...bytes.subarray(offset, offset + 12288))));
  }
  return parts.join("");
}

export class GoogleVisionProvider implements OcrAdapter {
  readonly #dependencies: VisionDependencies;

  constructor(dependencies: VisionDependencies) {
    this.#dependencies = dependencies;
  }

  async recognize(image: OcrImage, signal: AbortSignal): Promise<unknown> {
    if (image.bytes.length === 0 || image.bytes.length > maxImageBytes) return { status: "unreadable" };
    try {
      signal.throwIfAborted();
      const token = await this.#dependencies.accessToken(signal);
      signal.throwIfAborted();
      if (typeof token !== "string" || !/^[A-Za-z0-9._~+/-]{1,4096}=*$/u.test(token) || token.length > 4096) {
        throw new OcrAdapterError("PROVIDER_ERROR", false);
      }
      const response = await this.#dependencies.transport(endpoint, {
        method: "POST", signal, redirect: "error", cache: "no-store",
        headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
        body: JSON.stringify({ requests: [{ image: { content: base64(image.bytes) },
          features: [{ type: "DOCUMENT_TEXT_DETECTION" }] }] }),
      });
      if (!response.ok) {
        void response.body?.cancel().catch(() => {});
        const timeout = response.status === 408 || response.status === 504;
        throw new OcrAdapterError(timeout ? "TIMEOUT" : "PROVIDER_ERROR",
          timeout || response.status === 429 || response.status >= 500);
      }
      return candidate(await responseJson(response));
    } catch (error) {
      if (error instanceof MalformedVision) return null;
      if (error instanceof OcrAdapterError) throw error;
      throw new OcrAdapterError(signal.aborted ? "TIMEOUT" : "PROVIDER_ERROR", true);
    }
  }
}
