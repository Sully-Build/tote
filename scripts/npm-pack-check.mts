// Checks what `npm publish` would upload for @sully-build/tote (REL1), run
// by scripts/check.sh.
//
// Runs `npm pack --dry-run --json` in npm/. Its `prepack` script builds
// dist/ first, so this is the file list of a real publish. It fails when the
// list holds anything but the licence, the README, package.json and the
// built .js and .d.ts files: a source map points at src/, which is not
// packed, and a test or a stray file is not ours to publish. It also fails
// when the code, the types, the README or the LICENSE is missing, so an
// empty or unlicensed package cannot ship.
//
// Usage: node scripts/npm-pack-check.mts
import { execFileSync } from "node:child_process";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

const allowed = [
  /^LICENSE$/,
  /^README\.md$/,
  /^package\.json$/,
  /^dist\/[A-Za-z0-9.-]+(\.d\.ts|\.js)$/,
];
const required = [
  "LICENSE",
  "README.md",
  "package.json",
  "dist/index.js",
  "dist/index.d.ts",
];

// prepack sends the build's output to stderr, but a lifecycle script that
// prints to stdout lands before the JSON in the same stream. Read from the
// first line that starts the JSON array, so such text gives a clear FAIL
// below instead of a parse error.
const out = execFileSync("npm", ["pack", "--dry-run", "--json"], {
  cwd: path.join(root, "npm"),
  encoding: "utf8",
  stdio: ["ignore", "pipe", "inherit"],
});
const jsonStart = out.search(/^\[/m);
if (jsonStart < 0) {
  console.log("FAIL npm pack --dry-run --json printed no JSON");
  process.exit(1);
}
const packs = JSON.parse(out.slice(jsonStart)) as {
  filename: string;
  files: { path: string }[];
}[];
const pack = packs[0];
if (pack === undefined) {
  console.log("FAIL npm pack --dry-run --json returned no package");
  process.exit(1);
}

const files = pack.files.map((f) => f.path).sort();
const failures: string[] = [];
for (const file of files) {
  if (!allowed.some((rule) => rule.test(file))) {
    failures.push(`not allowed in the package: ${file}`);
  }
}
for (const file of required) {
  if (!files.includes(file)) failures.push(`missing from the package: ${file}`);
}

console.log(`${pack.filename}: ${files.length} files`);
for (const file of files) console.log(`  ${file}`);
for (const failure of failures) console.log(`FAIL ${failure}`);
process.exit(failures.length === 0 ? 0 : 1);
