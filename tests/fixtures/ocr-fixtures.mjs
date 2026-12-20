const field = (value, snippet = String(value)) => ({
  value, reviewFlag: "none",
  provenance: { snippet, box: { x: 0.125, y: 0.25, width: 0.25, height: 0.125 } },
});

export const readable = [
  ["en", "Fictional-Zorvex-A", "2 test units", "5 days"],
  ["te", "కల్పిత జోర్వెక్స్ బి", "౨ పరీక్ష యూనిట్లు", "౫ రోజులు"],
  ["hi", "काल्पनिक ज़ॉरवेक्स सी", "२ परीक्षण इकाइयाँ", "५ दिन"],
  ["kn", "ಕಾಲ್ಪನಿಕ ಝೋರ್ವೆಕ್ಸ್ ಡಿ", "೨ ಪರೀಕ್ಷಾ ಘಟಕಗಳು", "೫ ದಿನಗಳು"],
].map(([sourceLanguage, name, dose, duration]) => ({
  sourceLanguage,
  rows: [{ name: field(name), dose: field(dose), duration_days: field(5, duration) }],
}));

const uncertain = (value, snippet) => ({ value, reviewFlag: "uncertain", provenance: { snippet } });
export const mixedScript = {
  rows: [{
    name: field("Fictional-Zorvex-E"),
    dose: uncertain("2 test units", "? పరీక్ష యూనిట్లు"),
    duration_days: uncertain(5, "? दिन"),
  }],
};
export const missing = { rows: [{ name: field("Fictional-Zorvex-F") }] };
export const malformed = { rows: [{ duration_days: field("five") }] };
export const unreadable = { status: "unreadable" };
export const fixtureAdapter = (output) => ({ async recognize() { return structuredClone(output); } });

export function timeoutAdapter(onAbort) {
  return {
    recognize(_image, signal) {
      return new Promise((_, reject) => {
        signal.addEventListener("abort", () => {
          onAbort();
          reject(signal.reason);
        }, { once: true });
      });
    },
  };
}
