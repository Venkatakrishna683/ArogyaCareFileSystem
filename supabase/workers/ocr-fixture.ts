import { runOcrOnce, type WorkerConnection } from "./ocr-worker.ts";
import type { OcrAdapter, OcrImage } from "../functions/_shared/ocr.ts";
import { sha256Hex } from "../functions/_shared/sha256.ts";

type Fixture = { image: OcrImage; output: unknown };

/** Only recognizes bytes registered by the synthetic test harness. */
export class FixtureProvider implements OcrAdapter {
  readonly #fixtures: ReadonlyMap<string, Fixture>;

  constructor(fixtures: ReadonlyMap<string, Fixture>) {
    this.#fixtures = fixtures;
  }

  imageFor(digest: string): OcrImage | undefined {
    return this.#fixtures.get(digest)?.image;
  }

  async recognize(image: OcrImage, signal: AbortSignal): Promise<unknown> {
    signal.throwIfAborted();
    const fixture = this.#fixtures.get(await sha256Hex(image.bytes));
    return structuredClone(fixture ? fixture.output : { status: "unreadable" });
  }
}

export type { WorkerConnection } from "./ocr-worker.ts";

/** Explicit fixture-only entry point, independent of the host environment. */
export function runFixtureOcrOnce(db: WorkerConnection, fixture: FixtureProvider) {
  return runOcrOnce(db, { env: {}, fixture });
}
