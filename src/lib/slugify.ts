const COMBINING_MARK_START = 0x0300;
const COMBINING_MARK_END = 0x036f;

// Latinos que o NFD não decompõe: nestes o traço faz parte do glifo, não é uma
// combining mark separável. Sem o mapa eles caem no [^a-z0-9] e viram
// separador — "Đorđe" saía como "or-e".
const NON_DECOMPOSABLE: Record<string, string> = {
  ø: "o",
  đ: "d",
  ð: "d",
  ł: "l",
  ß: "ss",
  æ: "ae",
  œ: "oe",
  þ: "th",
};

function transliterate(value: string): string {
  return Array.from(value)
    .map((char) => NON_DECOMPOSABLE[char.toLowerCase()] ?? char)
    .join("");
}

function stripDiacritics(value: string): string {
  return Array.from(value.normalize("NFD"))
    .filter((char) => {
      const code = char.codePointAt(0) ?? 0;
      return code < COMBINING_MARK_START || code > COMBINING_MARK_END;
    })
    .join("");
}

export function slugify(value: string): string {
  return stripDiacritics(transliterate(value))
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-+|-+$/g, "");
}
