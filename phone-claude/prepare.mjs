// Rewrites \p{...} in a local copy of Claude Code's cli.js into plain character ranges.
// The iOS engine is built without Unicode tables, and refuses to parse those patterns.
// Usage: node prepare.mjs in.js out.js   (run on a computer whose Node has full Unicode support)
import { readFileSync, writeFileSync } from "node:fs";
const [, , from, to] = process.argv, source = readFileSync(from, "utf8"), known = {};
function ranges(name) {
  if (known[name]) return known[name];
  const has = new RegExp(`^\\p{${name}}$`, "u"), out = []; let start = -1;
  for (let c = 0; c <= 0x110000; c++) {
    const yes = c <= 0x10ffff && !(c >= 0xd800 && c <= 0xdfff) && has.test(String.fromCodePoint(c));
    if (yes && start < 0) start = c;
    if (!yes && start >= 0) { out.push([start, c - 1]); start = -1; }
  }
  return (known[name] = out);
}
function insideClass(at) {
  for (let i = at - 1; i > at - 160 && i >= 0; i--)
    if ((source[i] === "[" || source[i] === "]") && source[i - 1] !== "\\") return source[i] === "[";
  return false;
}
let count = 0;
const done = source.replace(/(\\{1,2})p\{([A-Za-z_]+)\}/g, (all, slash, name, at) => {
  count++;
  const one = (c) => `${slash}u{${c.toString(16)}}`, set = ranges(name).map(([a, b]) => (a === b ? one(a) : `${one(a)}-${one(b)}`)).join("");
  return insideClass(at) ? set : `[${set}]`;
});
writeFileSync(to, done);
console.log(`rewrote ${count} patterns (${Object.keys(known).join(", ")})`);
