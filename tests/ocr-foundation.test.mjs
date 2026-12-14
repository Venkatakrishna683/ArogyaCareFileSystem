import assert from "node:assert/strict";
import test from "node:test";
import { extractOcr, normalizeOcrOutput } from "../supabase/functions/_shared/ocr.ts";
import {
  fixtureAdapter, malformed, missing, mixedScript, readable, timeoutAdapter, unreadable,
} from "./fixtures/ocr-fixtures.mjs";

const image = { bytes: new Uint8Array(), mime: "image/png" };
const manual = (code, canRetry = false) => ({
  status: "manual_entry_required", error: { code }, canRetry,
});

for (const input of readable) {
  test("preserves language and printed evidence for " + input.sourceLanguage, async () => {
    assert.deepEqual(await extractOcr(fixtureAdapter(input), image), {
      status: "draft_ready", result: { schemaVersion: 1, ...input },
    });
  });
}

test("keeps mixed-script uncertainty and drops guessed values", () => {
  const { result } = normalizeOcrOutput(mixedScript);
  assert.equal(result.sourceLanguage, "unknown");
  for (const key of ["dose", "duration_days"]) {
    assert.deepEqual(result.rows[0][key], { ...mixedScript.rows[0][key], value: null });
  }
});

test("returns explicit nulls for missing fields", () => {
  const { result } = normalizeOcrOutput(missing);
  for (const key of ["dose", "duration_days"]) {
    assert.deepEqual(result.rows[0][key], { value: null, reviewFlag: "missing", provenance: null });
  }
});

test("rejects unsupported languages without publishing rows", () => {
  assert.deepEqual(normalizeOcrOutput({ ...readable[0], sourceLanguage: "fr" }), manual("UNSUPPORTED_LANGUAGE"));
});

test("rejects malformed or unbounded output atomically", () => {
  const name = readable[0].rows[0].name;
  const invalid = [
    malformed, null, "raw provider error", { rows: "wrong" }, { rows: Array(101).fill({}) },
    { rows: Array(1) }, { sourceLanguage: 3, rows: [] },
    { rows: [{ name: { ...name, value: "x".repeat(251) } }] },
    { rows: [{ name: { ...name, provenance: { snippet: "x".repeat(251) } } }] },
    { rows: [{ name: { ...name, provenance: null } }] },
    { rows: [{ name: { ...name, reviewFlag: "maybe" } }] },
    { rows: [{ name: { ...name, provenance: {
      snippet: "text", box: { x: 0.75, y: 0, width: 0.5, height: 0.25 },
    } } }] },
    { rows: [{ name }, { duration_days: { ...name, value: 1.5 } }] },
    { rows: [{ name, unexpected: true }] },
  ];
  for (const input of invalid) assert.deepEqual(normalizeOcrOutput(input), manual("MALFORMED_OUTPUT"));
});

test("unreadable or evidenceless results allow manual entry", async () => {
  for (const input of [unreadable, { rows: [] }, { rows: [{}] }]) {
    assert.deepEqual(await extractOcr(fixtureAdapter(input), image), manual("UNREADABLE_IMAGE"));
  }
});

test("timeout aborts the adapter and produces a retryable error", async () => {
  let aborted = false;
  const adapter = timeoutAdapter(() => { aborted = true; });
  assert.deepEqual(await extractOcr(adapter, image, 10), manual("TIMEOUT", true));
  assert.equal(aborted, true);
});

test("provider exceptions expose only a safe error code", async () => {
  const adapter = { async recognize() { throw new Error("raw provider diagnostic"); } };
  assert.deepEqual(await extractOcr(adapter, image), manual("PROVIDER_ERROR", true));
});
