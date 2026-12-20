import { GoogleVisionProvider, type VisionDependencies } from "./ocr-google-vision.ts";
import type { OcrAdapter } from "./ocr.ts";

/** Reads no ambient configuration and cannot enable network traffic by itself. */
export function selectOcrProvider(
  flag: string | undefined,
  fixture: OcrAdapter,
  vision?: VisionDependencies,
): OcrAdapter {
  if (flag === undefined || flag === "" || flag === "fixture") return fixture;
  if (flag !== "google-vision") throw new Error("Invalid KAN10_OCR_PROVIDER");
  if (typeof vision?.accessToken !== "function" || typeof vision.transport !== "function") {
    throw new Error("Google Vision requires an injected transport and access-token source");
  }
  return new GoogleVisionProvider(vision);
}
