import {existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from "fs";
import {tmpdir} from "os";
import {join} from "path";
import kzg from "../lib/kzg";

// The binding exposes the path resolver only for tests, outside its public types.
const {getTrustedSetupFilepath} = kzg as typeof kzg & {getTrustedSetupFilepath(filePath: unknown): string};

// All nonempty sequences of up to two points from each section's two-point alphabet.
const sequences = ["a", "B", "aa", "aB", "Ba", "BB"];
const cases = sequences.flatMap((lagrangeId) =>
  sequences.flatMap((g2Id) => sequences.map((monomialId) => ({lagrangeId, g2Id, monomialId})))
);

// Synthetic fixed-width hex payloads for the JS converter, never passed to native point validation.
function points(sequence: string, tag: string, bytes: number): string[] {
  return Array.from(sequence, (symbol) => (tag + symbol).padStart(2 * bytes, symbol === "a" ? "00" : "F0"));
}

function setupJson(lagrange: string[], g2: string[], monomial: string[]): string {
  const prefix = (point: string): string => "0x" + point;
  return JSON.stringify({
    g1_monomial: monomial.map(prefix),
    g1_lagrange: lagrange.map(prefix),
    g2_monomial: g2.map(prefix),
  });
}

describe("trusted setup JSON conversion", () => {
  let directory: string;
  let jsonPath: string;
  let textPath: string;

  beforeEach(() => {
    directory = mkdtempSync(join(tmpdir(), "c-kzg-"));
    jsonPath = join(directory, "setup v1.0.json");
    textPath = join(directory, "setup v1.0.txt");
  });

  afterEach(() => {
    rmSync(directory, {recursive: true, force: true});
  });

  it.each(cases)("checks Lagrange $lagrangeId, G2 $g2Id, monomial $monomialId", ({lagrangeId, g2Id, monomialId}) => {
    const lagrange = points(lagrangeId, "1", 48);
    const g2 = points(g2Id, "2", 96);
    const monomial = points(monomialId, "3", 48);
    const json = setupJson(lagrange, g2, monomial);
    writeFileSync(jsonPath, json);

    if (lagrange.length !== monomial.length) {
      expect(() => getTrustedSetupFilepath(jsonPath)).toThrow(TypeError);
      expect(existsSync(textPath)).toBe(false);
    } else {
      expect(getTrustedSetupFilepath(jsonPath)).toBe(textPath);
      expect(readFileSync(textPath, "utf8").split("\n")).toEqual([
        String(lagrange.length),
        String(g2.length),
        ...lagrange,
        ...g2,
        ...monomial,
      ]);
    }
    expect(readFileSync(jsonPath, "utf8")).toBe(json);
  });

  it("rejects a missing JSON source even if a previous text conversion exists", () => {
    writeFileSync(textPath, "previous conversion");
    expect(() => kzg.loadTrustedSetup(0, jsonPath)).toThrow(`No trusted setup found: ${jsonPath}`);
    expect(readFileSync(textPath, "utf8")).toBe("previous conversion");
  });

  it("requires a string even for a Buffer path accepted by the filesystem", () => {
    writeFileSync(textPath, "previous conversion");
    expect(() => getTrustedSetupFilepath(Buffer.from(textPath))).toThrow(
      "Must initialize kzg with the filePath to a txt/json trusted setup"
    );
  });

  it("preserves the last conversion on input errors and replaces it on a shorter retry", () => {
    const lagrange = points("aB".repeat(5), "1", 48);
    const g2 = points("B", "2", 96);
    const monomial = points("Ba".repeat(5), "3", 48);
    writeFileSync(jsonPath, setupJson(lagrange, g2, monomial));
    const previous = readFileSync(getTrustedSetupFilepath(jsonPath), "utf8");
    expect(previous.split("\n")).toEqual(["10", "1", ...lagrange, ...g2, ...monomial]);

    writeFileSync(jsonPath, "{");
    expect(() => kzg.loadTrustedSetup(0, jsonPath)).toThrow(SyntaxError);
    expect(readFileSync(textPath, "utf8")).toBe(previous);

    writeFileSync(jsonPath, setupJson([], g2, monomial));
    expect(() => kzg.loadTrustedSetup(0, jsonPath)).toThrow(
      "g1_lagrange & g1_monomial must have the same number of values"
    );
    expect(readFileSync(textPath, "utf8")).toBe(previous);

    writeFileSync(jsonPath, setupJson([lagrange[1]], g2, [monomial[1]]));
    expect(readFileSync(getTrustedSetupFilepath(jsonPath), "utf8").split("\n")).toEqual([
      "1",
      "1",
      lagrange[1],
      ...g2,
      monomial[1],
    ]);
  });
});
