import { appendFileSync, existsSync, readdirSync, readFileSync } from "node:fs";
import { join, relative } from "node:path";

const out = process.env.UPHILL_METRICS;
if (!out) {
  console.error("UPHILL_METRICS is not set");
  process.exit(1);
}

const root = process.cwd();
const outLines: string[] = [];

function quote(value: string): string {
  return `"${value.replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;
}

function walk(dir: string): string[] {
  if (!existsSync(dir)) return [];
  const result: string[] = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (["node_modules", "dist", "target", ".git", ".jj", "coverage", ".zig-cache", "zig-out", "zig-pkg", "lib"].includes(entry.name)) {
      continue;
    }
    const full = join(dir, entry.name);
    if (entry.isDirectory()) result.push(...walk(full));
    else result.push(full);
  }
  return result.sort();
}

function stripZigCommentsAndTests(raw: string): string {
  // First strip // line comments and \\ multiline string contents (preserving newlines)
  const noComments = raw
    .split("\n")
    .map((line) => {
      const trimmed = line.trimStart();
      if (trimmed.startsWith("\\\\")) return "";
      let inStr: string | null = null;
      for (let i = 0; i < line.length; i++) {
        const ch = line[i]!;
        if (inStr) {
          if (ch === "\\" && i + 1 < line.length) {
            i++;
            continue;
          }
          if (ch === inStr) inStr = null;
          continue;
        }
        if (ch === '"' || ch === "'") {
          inStr = ch;
          continue;
        }
        if (ch === "/" && line[i + 1] === "/") return line.slice(0, i);
      }
      return line;
    })
    .join("\n");

  // Blank individual inline `test ... { ... }` blocks instead of truncating at the first test
  const out = noComments.split("");
  const testRe = /(?:^|\n)[ \t]*(?:pub\s+)?test\b[^\n{;]*\{/g;
  let m: RegExpExecArray | null;
  while ((m = testRe.exec(noComments)) !== null) {
    const braceIdx = m.index + m[0].length - 1;
    let depth = 0;
    let inStr: string | null = null;
    let i = braceIdx;
    for (; i < noComments.length; i++) {
      const ch = noComments[i]!;
      if (inStr) {
        if (ch === "\\" && i + 1 < noComments.length) {
          i++;
          continue;
        }
        if (ch === inStr) inStr = null;
        continue;
      }
      if (ch === '"' || ch === "'") {
        inStr = ch;
        continue;
      }
      if (ch === "{") depth++;
      else if (ch === "}") {
        depth--;
        if (depth === 0) break;
      }
    }
    for (let k = m.index; k <= Math.min(i, out.length - 1); k++) {
      if (out[k] !== "\n") out[k] = " ";
    }
  }
  return out.join("");
}

function stripRustComments(raw: string): string {
  let out = "";
  let i = 0;
  let inStr = false;
  while (i < raw.length) {
    const ch = raw[i]!;
    const next = raw[i + 1];
    if (inStr) {
      out += ch;
      if (ch === "\\" && next !== undefined) {
        out += next;
        i += 2;
        continue;
      }
      if (ch === '"') inStr = false;
      i++;
      continue;
    }
    if (ch === "/" && next === "/") {
      while (i < raw.length && raw[i] !== "\n") {
        out += " ";
        i++;
      }
      continue;
    }
    if (ch === "/" && next === "*") {
      let depth = 1;
      out += "  ";
      i += 2;
      while (i < raw.length && depth > 0) {
        if (raw[i] === "/" && raw[i + 1] === "*") {
          depth++;
          out += "  ";
          i += 2;
        } else if (raw[i] === "*" && raw[i + 1] === "/") {
          depth--;
          out += "  ";
          i += 2;
        } else {
          out += raw[i] === "\n" ? "\n" : " ";
          i++;
        }
      }
      continue;
    }
    if (ch === '"') inStr = true;
    out += ch;
    i++;
  }
  return out;
}

function findMatchingDelim(code: string, start: number, open: string, close: string): number {
  let depth = 0;
  let inStr: string | null = null;
  for (let i = start; i < code.length; i++) {
    const ch = code[i]!;
    if (inStr) {
      if (ch === "\\" && i + 1 < code.length) {
        i++;
        continue;
      }
      if (ch === inStr) inStr = null;
      continue;
    }
    if (ch === '"' || ch === "'") {
      inStr = ch;
      continue;
    }
    if (ch === open) depth++;
    else if (ch === close) {
      depth--;
      if (depth === 0) return i;
    }
  }
  return -1;
}

function findFirstLine(content: string, regex: RegExp): { line: number; match: string } | null {
  const lines = content.split("\n");
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i]!.match(regex);
    if (m) return { line: i + 1, match: m[0] };
  }
  return null;
}

function checkLongZigFunctions(prodCode: string): { name: string; line: number; length: number } | null {
  // Custom brace-depth measurement for Zig functions (TigerStyle 70-line limit).
  // Skips comptime generic type constructors (`fn Foo(...) type { return struct { ... }; }`).
  const fnRe = /(?:^|\n)[ \t]*(?:pub\s+)?(?:inline\s+|export\s+)?fn\s+([A-Za-z0-9_]+)\s*\(/g;
  let worst: { name: string; line: number; length: number } | null = null;
  let m: RegExpExecArray | null;
  while ((m = fnRe.exec(prodCode)) !== null) {
    const startIdx = m.index;
    const startLine = prodCode.slice(0, startIdx).split("\n").length;
    const openParen = m.index + m[0].length - 1;
    const closeParen = findMatchingDelim(prodCode, openParen, "(", ")");
    if (closeParen === -1) continue;

    // Advance past return type (including inline error{...} sets) to body `{` or prototype `;`
    let scan = closeParen + 1;
    let bodyBrace = -1;
    while (scan < prodCode.length) {
      const ch = prodCode[scan]!;
      if (ch === ";") break;
      if (ch === "{") {
        const before = prodCode.slice(Math.max(closeParen + 1, scan - 40), scan).trimEnd();
        if (/(?:error|struct|union|enum(?:\([^)]*\))?)$/.test(before)) {
          const endInline = findMatchingDelim(prodCode, scan, "{", "}");
          if (endInline === -1) break;
          scan = endInline + 1;
          continue;
        }
        bodyBrace = scan;
        break;
      }
      scan++;
    }
    if (bodyBrace === -1) continue;

    // Skip comptime generic type constructors: `fn Foo(...) type { return struct { ... }; }`
    const retType = prodCode.slice(closeParen + 1, bodyBrace).trim();
    if (retType === "type") continue;

    const endBrace = findMatchingDelim(prodCode, bodyBrace, "{", "}");
    if (endBrace === -1) continue;
    const len = prodCode.slice(startIdx, endBrace + 1).split("\n").length;
    if (len > 70 && (!worst || len > worst.length)) {
      worst = { name: m[1]!, line: startLine, length: len };
    }
  }
  return worst;
}

// Group Zig files by module unit (top-level subdir under primitives/ or crypto/, or top-level domain)
const zigSrc = join(root, "packages/voltaire-zig/src");
const zigFiles = walk(zigSrc).filter((f) => f.endsWith(".zig") && !f.includes("test") && !f.includes("bench"));
const zigGroups = new Map<string, string[]>();
for (const file of zigFiles) {
  const rel = relative(zigSrc, file);
  const parts = rel.split("/");
  const group =
    parts.length >= 3 && (parts[0] === "primitives" || parts[0] === "crypto")
      ? `${parts[0]}/${parts[1]}`
      : parts.length >= 2
        ? parts[0]!
        : "root";
  const list = zigGroups.get(group) ?? [];
  list.push(file);
  zigGroups.set(group, list);
}

for (const [group, files] of [...zigGroups.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
  let panicNote: string | null = null;
  let importNote: string | null = null;
  let fnNote: string | null = null;

  for (const file of files) {
    const rel = relative(root, file);
    const raw = readFileSync(file, "utf8");
    const prod = stripZigCommentsAndTests(raw);

    if (!panicNote) {
      const hit = findFirstLine(prod, /@panic\s*\(|\bcatch\s+unreachable\b/);
      if (hit) panicNote = `${rel}:${hit.line}: ${hit.match}`;
    }
    if (!importNote) {
      const hit = findFirstLine(
        prod,
        /@import\(\s*"\.\.\/(?:primitives|crypto|precompiles|evm|state-manager|blockchain|jsonrpc)\//,
      );
      if (hit) importNote = `${rel}:${hit.line}: cross-module relative ${hit.match}`;
    }
    if (!fnNote) {
      const longFn = checkLongZigFunctions(prod);
      if (longFn) fnNote = `${rel}:${longFn.line}: fn ${longFn.name} is ${longFn.length} lines (> 70)`;
    }
  }

  outLines.push(
    panicNote
      ? `zig-no-panic ${quote(group)} fail note ${quote(panicNote)}`
      : `zig-no-panic ${quote(group)} pass`,
  );
  outLines.push(
    importNote
      ? `zig-module-imports ${quote(group)} fail note ${quote(importNote)}`
      : `zig-module-imports ${quote(group)} pass`,
  );
  outLines.push(
    fnNote
      ? `zig-function-length ${quote(group)} fail note ${quote(fnNote)}`
      : `zig-function-length ${quote(group)} pass`,
  );
}

// Internal Rust crypto wrappers in voltaire-zig
const rsFiles = [
  ...walk(join(root, "packages/voltaire-zig/src")).filter((f) => f.endsWith(".rs")),
].sort();

for (const file of rsFiles) {
  const rel = relative(root, file);
  const raw = readFileSync(file, "utf8");
  const prodRaw = raw.split(/#\[cfg\(test\)\]/)[0] ?? raw;
  const prod = stripRustComments(prodRaw);

  const unwrapHit = findFirstLine(prod, /\.unwrap\(\)|\.expect\s*\(|\b(?:panic|todo|unimplemented)!\s*\(/);
  if (unwrapHit) {
    outLines.push(`rust-no-unwrap-panic ${quote(rel)} fail note ${quote(`line ${unwrapHit.line}: ${unwrapHit.match}`)}`);
  } else {
    outLines.push(`rust-no-unwrap-panic ${quote(rel)} pass`);
  }

  const unsafeCount = (prod.match(/\bunsafe\s*(?:\{|(?:extern\s+(?:"[^"]*"\s+)?)?fn\b)/g) ?? []).length;
  outLines.push(`rust-unsafe-blocks ${quote(rel)} ${unsafeCount}`);
}

appendFileSync(out, `${outLines.join("\n")}\n`);
