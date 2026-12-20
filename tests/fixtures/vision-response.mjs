export function visionResponse(text, languages = ['en'], confidence = 0.98) {
  return { responses: [{ fullTextAnnotation: { text, pages: [{
    property: { detectedLanguages: languages.map((languageCode) => ({ languageCode })) },
    blocks: [{ paragraphs: text.split('\n').map((line) => ({ words: line.split(' ').map((word) => ({
      confidence, symbols: [...word].map((text, i, letters) => ({
        text, ...(i === letters.length - 1 ? { property: { detectedBreak: { type: 'SPACE' } } } : {}),
      })),
    })) })) }],
  }] } }] };
}
