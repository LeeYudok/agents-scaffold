/**
 * Python json.dumps 와 같은 바이트를 내는 직렬화 (#239).
 * 훅이 Python 에서 옮겨 왔으므로 출력 형식(", "·": " 구분자, ensure_ascii)을 그대로 맞춘다.
 */

export type Json = null | boolean | number | string | Json[] | { [k: string]: Json };

/** ensure_ascii=True 일 때처럼 ASCII 밖의 UTF-16 코드 단위를 \uXXXX 로 바꾼다. */
function asciiOnly(s: string): string {
  return s.replace(/[\u0080-￿]/g, (c) => "\\u" + c.charCodeAt(0).toString(16).padStart(4, "0"));
}

/** json.dumps(v, ensure_ascii=ascii) — 한 줄, ", "·": " 구분자. */
export function pyDumps(v: Json, ascii = false): string {
  const enc = (s: string) => (ascii ? asciiOnly(JSON.stringify(s)) : JSON.stringify(s));
  if (typeof v === "string") return enc(v);
  if (Array.isArray(v)) return `[${v.map((x) => pyDumps(x, ascii)).join(", ")}]`;
  if (v !== null && typeof v === "object") {
    return `{${Object.entries(v).map(([k, x]) => `${enc(k)}: ${pyDumps(x, ascii)}`).join(", ")}}`;
  }
  if (v === true) return "true";
  if (v === false) return "false";
  return JSON.stringify(v);
}

/** Python 문자열 슬라이스 s[:n] — 코드 포인트 단위. */
export function head(s: string, n: number): string {
  return Array.from(s).slice(0, n).join("");
}
