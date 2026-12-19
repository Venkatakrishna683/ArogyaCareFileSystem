import { visionResponse } from './fixtures/vision-response.mjs';
import assert from 'node:assert/strict';
import test from 'node:test';
import { extractOcr } from '../supabase/functions/_shared/ocr.ts';
import { GoogleVisionProvider } from '../supabase/functions/_shared/ocr-google-vision.ts';
import { selectOcrProvider } from '../supabase/functions/_shared/ocr-provider.ts';
import { sha256Hex } from '../supabase/functions/_shared/sha256.ts';
import { FixtureProvider } from '../supabase/workers/ocr-fixture.ts';
import { readable } from './fixtures/ocr-fixtures.mjs';

const image = { bytes: new Uint8Array([1, 2, 3]), mime: 'image/png' };
const cases = [
  ['en', 'Medicine: Fictional-Zorvex-A | Dose: 2 mg | Duration: 5 days', '5 days'],
  ['te', 'మందు: కల్పిత జోర్వెక్స్ బి | మోతాదు: ౨ mg | వ్యవధి: ౫ రోజులు', '౫ రోజులు'],
  ['hi', 'दवा: काल्पनिक ज़ॉरवेक्स सी | खुराक: २ mg | अवधि: ५ दिन', '५ दिन'],
  ['kn', 'ಔಷಧಿ: ಕಾಲ್ಪನಿಕ ಝೋರ್ವೆಕ್ಸ್ ಡಿ | ಡೋಸ್: ೨ mg | ಅವಧಿ: ೫ ದಿನಗಳು', '೫ ದಿನಗಳು'],
];

const noNetwork = () => { throw new Error('Unexpected network'); };
const token = async () => 'mock-token';
const mockProvider = (body, status = 200) => new GoogleVisionProvider({
  accessToken: token, transport: async () => Response.json(body, { status }),
});
const manual = (code, canRetry = false) => ({
  status: 'manual_entry_required', error: { code }, canRetry,
});

for (const [language, text, printedDuration] of cases) {
  test('Vision document detection preserves evidence in ' + language, async () => {
    let calls = 0;
    const provider = selectOcrProvider('google-vision', { recognize: noNetwork }, {
      accessToken: token,
      transport: async (url, request) => {
        calls += 1;
        assert.equal(url, 'https://vision.googleapis.com/v1/images:annotate');
        assert.equal(request.method, 'POST');
        assert.equal(request.redirect, 'error');
        assert.equal(request.headers.Authorization, 'Bearer mock-token');
        assert.ok(request.signal instanceof AbortSignal);
        assert.deepEqual(JSON.parse(request.body), { requests: [{
          image: { content: 'AQID' }, features: [{ type: 'DOCUMENT_TEXT_DETECTION' }],
        }] });
        return Response.json(visionResponse(text, language === 'en' ? ['en-US'] : [language]));
      },
    });
    const { status, result } = await extractOcr(provider, image);
    assert.equal(status, 'draft_ready');
    assert.equal(calls, 1);
    assert.equal(result.schemaVersion, 1);
    assert.equal(result.sourceLanguage, language);
    assert.equal(result.rows.length, 1);
    const [row] = result.rows;
    const [name, dose] = text.split(' | ').map((part) => part.split(': ')[1]);
    assert.deepEqual(row.name, { value: name, reviewFlag: 'none', provenance: { snippet: name } });
    assert.deepEqual(row.dose, { value: dose, reviewFlag: 'none', provenance: { snippet: dose } });
    assert.deepEqual(row.duration_days, { value: 5, reviewFlag: 'none', provenance: { snippet: printedDuration } });
  });
}

test('fixture mode defaults to the existing provider without touching transport or credentials', async () => {
  const digest = await sha256Hex(image.bytes);
  const fixture = new FixtureProvider(new Map([[digest, { image, output: readable[0] }]]));
  const deps = { accessToken: noNetwork, transport: noNetwork };
  for (const flag of [undefined, '', 'fixture']) {
    assert.equal(selectOcrProvider(flag, fixture, deps), fixture);
    assert.equal((await extractOcr(selectOcrProvider(flag, fixture, deps), image)).status, 'draft_ready');
  }
  for (const flag of ['google', 'true', ' Google-Vision ']) {
    assert.throws(() => selectOcrProvider(flag, fixture, deps), /Invalid KAN10_OCR_PROVIDER/);
  }
  assert.throws(() => selectOcrProvider('google-vision', fixture), /requires an injected/);
  assert.throws(() => selectOcrProvider('google-vision', fixture, { transport: noNetwork }), /requires an injected/);
});

test('mixed scripts, low confidence and missing confidence preserve uncertain evidence', async () => {
  const text = 'మందు: కల్పిత జోర్వెక్స్ బి | Dose: 2 mg | अवधि: ५ दिन';
  for (const [languages, confidence] of [[['te', 'en', 'hi'], 0.98], [['te'], 0.4], [[], 0.98]]) {
    const { result } = await extractOcr(mockProvider(visionResponse(text, languages, confidence)), image);
    const [row] = result.rows;
    if (languages.length !== 1) assert.equal(result.sourceLanguage, 'unknown');
    assert.deepEqual(row.duration_days, { value: null, reviewFlag: 'uncertain', provenance: { snippet: '५ दिन' } });
    assert.equal(row.name.value, null);
    assert.equal(row.dose.value, null);
  }
  const metadataMissing = { responses: [{ fullTextAnnotation: { text: cases[0][1] } }] };
  const outcome = await extractOcr(mockProvider(metadataMissing), image);
  assert.equal(outcome.result.rows[0].name.reviewFlag, 'uncertain');
});

test('ambiguous units, conflicting labels and absent fields never produce guesses', async () => {
  const text = 'Medicine: Fictional-A or Fictional-B | Dose: 2 or 3 mg | Duration: 1 week\n'
    + 'Medicine: Fictional-C | Medicine: Fictional-D\nMedicine: Fictional-E';
  const { result } = await extractOcr(mockProvider(visionResponse(text)), image);
  assert.ok(Object.values(result.rows[0]).every((field) => field.value === null && field.reviewFlag === 'uncertain'));
  assert.equal(result.rows[1].name.value, null);
  assert.deepEqual(result.rows[2].dose, { value: null, reviewFlag: 'missing', provenance: null });
  assert.equal(result.rows[0].duration_days.provenance.snippet, '1 week');
});

test('an ambiguous medicine or an unlabeled segment withholds otherwise clear dosing', async () => {
  const text = 'Medicine: Fictional-A or Fictional-B | Dose: 2 mg | Duration: 5 days\n'
    + 'Medicine: Fictional-C | Dose: 2 mg | Duration: 5 days | unclear instructions\n'
    + 'Dose: 2 mg | Duration: 5 days';
  const { result } = await extractOcr(mockProvider(visionResponse(text)), image);
  for (const row of result.rows) {
    assert.deepEqual(row.dose, { value: null, reviewFlag: 'uncertain', provenance: { snippet: '2 mg' } });
    assert.equal(row.duration_days.value, null);
  }
});

test('unsupported, empty, malformed, and unrelated OCR output are safe', async () => {
  assert.deepEqual(await extractOcr(mockProvider(visionResponse(cases[0][1], ['fr'])), image), manual('UNSUPPORTED_LANGUAGE'));
  for (const input of [{ responses: [{}] }, visionResponse(''), visionResponse('unstructured text')]) {
    assert.deepEqual(await extractOcr(mockProvider(input), image), manual('UNREADABLE_IMAGE'));
  }
  for (const input of [{ responses: [] }, null, { responses: [{ fullTextAnnotation: { text: [] } }] },
    { responses: [{ fullTextAnnotation: { text: 'a', pages: 1 } }] },
    visionResponse(Array(101).fill(cases[0][1]).join('\n'))]) {
    assert.deepEqual(await extractOcr(mockProvider(input), image), manual('MALFORMED_OUTPUT'));
  }
  for (const body of ['{', 'x'.repeat(2 * 1024 * 1024 + 1)]) {
    const provider = new GoogleVisionProvider({ accessToken: token, transport: async () => new Response(body) });
    assert.deepEqual(await extractOcr(provider, image), manual('MALFORMED_OUTPUT'));
  }
});

test('HTTP and per-image errors are sanitized and classified', async () => {
  for (const [status, code, retry] of [[400, 'PROVIDER_ERROR', false], [401, 'PROVIDER_ERROR', false],
    [403, 'PROVIDER_ERROR', false], [408, 'TIMEOUT', true], [429, 'PROVIDER_ERROR', true],
    [500, 'PROVIDER_ERROR', true], [503, 'PROVIDER_ERROR', true], [504, 'TIMEOUT', true]]) {
    assert.deepEqual(await extractOcr(mockProvider({ secretDiagnostic: 'provider raw body' }, status), image), manual(code, retry));
  }
  for (const [grpcCode, code, retry] of [[4, 'TIMEOUT', true], [8, 'PROVIDER_ERROR', true],
    [14, 'PROVIDER_ERROR', true], [7, 'PROVIDER_ERROR', false]]) {
    const body = { responses: [{ ...visionResponse(cases[0][1]).responses[0], error: { code: grpcCode, message: 'raw' } }] };
    assert.deepEqual(await extractOcr(mockProvider(body), image), manual(code, retry));
  }
  assert.deepEqual(await extractOcr(new GoogleVisionProvider({
    accessToken: async () => 'bad\nvalue', transport: noNetwork,
  }), image), manual('PROVIDER_ERROR'));
  assert.deepEqual(await extractOcr(new GoogleVisionProvider({
    accessToken: token, transport: async () => { throw new Error('raw network error'); },
  }), image), manual('PROVIDER_ERROR', true));
});

test('the existing deadline aborts the injected transport', async () => {
  let aborted = false;
  const provider = new GoogleVisionProvider({
    accessToken: token,
    transport: (_url, { signal }) => new Promise((_, reject) => {
      signal.addEventListener('abort', () => {
        aborted = true;
        reject(new Error('raw timeout'));
      }, { once: true });
    }),
  });
  assert.deepEqual(await extractOcr(provider, image, 20), manual('TIMEOUT', true));
  assert.equal(aborted, true);
});

test('free-form and multiline prescriptions do not invent schedule or quantity fields', async () => {
  const read = text => extractOcr(mockProvider(visionResponse(text)), image);
  for (const text of ['Tab. Fictional-A 500 mg 1-0-1 x 5 days', '1. Fictional-B 10 mg twice daily for 7 days (14 tablets)']) {
    assert.deepEqual(await read(text), manual('UNREADABLE_IMAGE'));
  }
  const { result } = await read('Medicine: Fictional-C\nDose: 1 tablet\nDuration: 5 days');
  assert.equal(result.rows[0].name.value, 'Fictional-C');
  assert.ok(result.rows.every(row => row.dose.value === null && row.duration_days.value === null));

  const labeled = await read('Medicine: Fictional-D | Dose: 1 tablet | Duration: 5 days | Frequency: twice daily | Qty: 10');
  const [row] = labeled.result.rows;
  assert.deepEqual(Object.keys(row).sort(), ['dose', 'duration_days', 'name']);
  assert.ok(Object.values(row).every(field => field.value === null && field.reviewFlag === 'uncertain'));
  assert.equal(row.dose.provenance.snippet, '1 tablet');
  const plain = await read('Medicine: Fictional-D | Dose: 1 tablet | Duration: 5 days');
  assert.equal(plain.result.rows[0].dose.value, '1 tablet');
  assert.equal(plain.result.rows[0].duration_days.value, 5);
});

test('a labeled line containing instructions is uncertain, not a verified medicine name', async () => {
  for (const name of ['Fictional-A 500 mg 1-0-1 x 5 days', 'Fictional-B twice daily for 7 days',
    'Fictional-C 1-0-1', 'Fictional-D 10 tablets']) {
    const { result } = await extractOcr(mockProvider(visionResponse('Medicine: ' + name + ' | Dose: 1 tablet')), image);
    assert.deepEqual(result.rows[0].name, { value: null, reviewFlag: 'uncertain', provenance: { snippet: name } });
    assert.equal(result.rows[0].dose.value, null);
  }
});
