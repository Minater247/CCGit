const fs = require("fs/promises");
const path = require("path");
const luamin = require("lua-format");

const ROOT = path.resolve(__dirname, "..");
const DIST = path.join(ROOT, "dist");
const MANIFEST = "git.idx";

function normalizeManifestPath(relPath) {
  if (typeof relPath !== "string" || relPath.trim() === "") {
    throw new Error(`Invalid manifest path: ${relPath}`);
  }

  const normalized = path.normalize(relPath).replaceAll(path.sep, "/");

  if (path.isAbsolute(normalized)) {
    throw new Error(`Manifest path must be relative: ${relPath}`);
  }

  if (normalized === ".." || normalized.startsWith("../")) {
    throw new Error(`Manifest path escapes repo root: ${relPath}`);
  }

  if (normalized === "dist" || normalized.startsWith("dist/")) {
    throw new Error(`Manifest path must not include dist: ${relPath}`);
  }

  return normalized;
}

function parseManifest(text) {
  const files = [];
  const stack = [];

  for (const rawLine of String(text || "").split(/\r?\n/)) {
    if (rawLine === "") {
      continue;
    }

    const match = rawLine.match(/^\t*/);
    const depth = match ? match[0].length : 0;
    const name = rawLine.slice(depth);

    stack.length = depth;

    if (name.endsWith("/")) {
      stack[depth] = name.slice(0, -1);
      continue;
    }

    files.push(normalizeManifestPath([...stack, name].join("/")));
  }

  return files;
}

async function writeDistFile(relPath, data) {
  const out = path.join(DIST, relPath);
  await fs.mkdir(path.dirname(out), { recursive: true });
  await fs.writeFile(out, data, "utf8");
}

async function main() {
  const manifestText = await fs.readFile(path.join(ROOT, MANIFEST), "utf8");
  const files = parseManifest(manifestText);

  await fs.rm(DIST, { recursive: true, force: true });
  await fs.mkdir(DIST, { recursive: true });
  await writeDistFile(MANIFEST, manifestText);

  let count = 0;

  for (const relPath of files) {
    const absPath = path.join(ROOT, relPath);
    const src = await fs.readFile(absPath, "utf8");

    let out = src;
    if (relPath.endsWith(".lua")) {
      out = luamin.Minify(src, {
        RenameVariables: true,
        RenameGlobals: false,
        Indentation: "\t",
      });
    }

    await writeDistFile(relPath, out);
    count++;
    console.log(`${relPath.endsWith(".lua") ? "minified" : "copied"}: ${relPath}`);
  }

  console.log(`done: ${count} file(s) plus ${MANIFEST} -> dist/`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
