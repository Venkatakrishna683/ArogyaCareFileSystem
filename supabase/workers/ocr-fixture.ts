import { extractOcr, type OcrAdapter, type OcrImage } from "../functions/_shared/ocr.ts";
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

export interface WorkerConnection {
  query(sql: string, params?: unknown[]): Promise<{ rows: Array<Record<string, unknown>> }>;
}

type Claim = {
  jobId: string;
  leaseFence: string;
  imageProof: { sha256: string; mime: string; size: number };
};

/** Run one claim using a connection dedicated to the restricted database role. */
export async function runFixtureOcrOnce(db: WorkerConnection, provider: FixtureProvider) {
  const role = await db.query("select current_user as role");
  if (role.rows[0]?.role !== "kan10_worker") throw new Error("Restricted OCR worker role required");

  const claim = (await db.query("select kan10_private.claim_ocr() as value")).rows[0]?.value as Claim | null;
  if (!claim) return null;

  const { jobId, leaseFence, imageProof } = claim;
  const fail = async (code: string) =>
    (await db.query("select kan10_private.fail_ocr($1, $2, $3) as value", [jobId, leaseFence, code])).rows[0]?.value;

  const image = provider.imageFor(imageProof.sha256);
  if (!image) return await fail("UNREADABLE_IMAGE");
  if (image.mime !== imageProof.mime || image.bytes.length !== imageProof.size) return await fail("IMAGE_CHANGED");
  const digest = await sha256Hex(image.bytes);
  if (digest !== imageProof.sha256) return await fail("IMAGE_CHANGED");

  const outcome = await extractOcr(provider, image);
  if (outcome.status === "manual_entry_required") return await fail(outcome.error.code);
  return (await db.query("select kan10_private.complete_ocr($1, $2, $3, $4) as value",
    [jobId, leaseFence, digest, outcome.result])).rows[0]?.value;
}
