// Loaded before Claude Code. Fills in what the iOS engine lacks: WebAssembly that doesn't crash, fetch, and basic Intl.
"use strict";
// Running WebAssembly crashes on iOS. Node's web classes start compiling some as they load, and only its fetch
// (replaced below) ever uses the result, so that compile simply never finishes.
const no = () => { throw new Error("WebAssembly is not available on this phone"); };
globalThis.WebAssembly = { compile: () => new Promise(() => {}), instantiate: async () => no(), compileStreaming: async () => no(), instantiateStreaming: async () => no(),
  validate: () => false, Module: class { constructor() { no(); } }, Instance: class { constructor() { no(); } }, Memory: class { constructor() { no(); } }, Table: class {}, RuntimeError: class extends Error {} };

const http = require("http"), https = require("https"), zlib = require("zlib"), { Readable } = require("stream");
globalThis.fetch = async function fetch(input, init = {}) {
  const request = new Request(input, init.body && typeof init.body === "object" && !init.duplex ? { ...init, duplex: "half" } : init);
  const body = request.body ? Buffer.from(await request.arrayBuffer()) : null, signal = init.signal || request.signal;
  let url = new URL(request.url), method = request.method;
  for (let hops = 0; ; hops++) {
    const headers = Object.fromEntries(request.headers);
    if (hops && url.origin !== new URL(request.url).origin) { delete headers.authorization; delete headers["x-api-key"]; delete headers.cookie; }
    headers["accept-encoding"] = "gzip, deflate"; if (body && method !== "GET") headers["content-length"] = String(body.length);
    const reply = await new Promise((ok, bad) => {
      if (signal?.aborted) return bad(signal.reason);
      const r = (url.protocol === "http:" ? http : https).request(url, { method, headers }, ok);
      const stop = () => r.destroy(signal.reason instanceof Error ? signal.reason : new DOMException("Aborted", "AbortError"));
      signal?.addEventListener("abort", stop, { once: true });
      r.on("close", () => signal?.removeEventListener("abort", stop));
      r.on("error", (e) => bad(signal?.aborted ? signal.reason : Object.assign(new TypeError("fetch failed"), { cause: e })));
      r.end(method === "GET" || method === "HEAD" ? undefined : body);
    });
    const next = reply.headers.location;
    if (next && [301, 302, 303, 307, 308].includes(reply.statusCode) && request.redirect === "follow" && hops < 10) {
      reply.resume(); url = new URL(next, url); if (reply.statusCode === 303 || (reply.statusCode < 303 && method === "POST")) method = "GET"; continue;
    }
    const out = new Headers();
    for (let i = 0; i < reply.rawHeaders.length; i += 2) if (!/^(content-encoding|content-length|transfer-encoding)$/i.test(reply.rawHeaders[i])) out.append(reply.rawHeaders[i], reply.rawHeaders[i + 1]);
    const kind = reply.headers["content-encoding"], flush = { flush: zlib.constants.Z_SYNC_FLUSH };
    const plain = kind === "gzip" ? reply.pipe(zlib.createGunzip(flush)) : kind === "deflate" ? reply.pipe(zlib.createInflate(flush)) : reply;
    if (plain !== reply) reply.on("error", (e) => plain.destroy(e));
    const empty = method === "HEAD" || [204, 205, 304].includes(reply.statusCode);
    if (empty) reply.resume();
    const answer = new Response(empty ? null : Readable.toWeb(plain), { status: reply.statusCode, statusText: reply.statusMessage, headers: out });
    Object.defineProperty(answer, "url", { value: url.href }); return answer;
  }
};

if (typeof Intl === "undefined") {
  const zone = process.env.TZ || "UTC", pad = (n) => String(n).padStart(2, "0");
  class Base { constructor(l, o = {}) { this.o = o; } resolvedOptions() { return { locale: "en-US", timeZone: zone, ...this.o }; } static supportedLocalesOf() { return ["en-US"]; } }
  globalThis.Intl = {
    Segmenter: class extends Base { segment(text) { const word = this.o.granularity === "word"; return { *[Symbol.iterator]() { let index = 0; for (const s of word ? text.match(/[\w']+|\s+|[^\w\s]/gu) || [] : text) { yield { segment: s, index, input: text, isWordLike: /\w/.test(s) }; index += s.length; } } }; } },
    DateTimeFormat: class extends Base { format(d = new Date()) { d = new Date(d); return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`; } formatToParts(d) { return [{ type: "literal", value: this.format(d) }]; } },
    NumberFormat: class extends Base { format(n) { const max = this.o.maximumFractionDigits ?? 3; return String(+Number(n).toFixed(max)).replace(/\B(?<!\.\d*)(?=(\d{3})+(?!\d))/g, ","); } },
    RelativeTimeFormat: class extends Base { format(n, unit) { return n < 0 ? `${-n} ${unit}s ago` : `in ${n} ${unit}s`; } formatToParts(n, u) { return [{ type: "literal", value: this.format(n, u) }]; } },
    Collator: class extends Base { compare(a, b) { return a < b ? -1 : a > b ? 1 : 0; } },
    PluralRules: class extends Base { select(n) { return n === 1 ? "one" : "other"; } },
    ListFormat: class extends Base { format(list) { return [...list].join(", "); } },
    getCanonicalLocales: (l) => [].concat(l || []),
  };
}
for (const [name, find] of [["isWellFormed", (s) => !/[\ud800-\udfff]/u.test(s)], ["toWellFormed", (s) => s.replace(/[\ud800-\udfff]/gu, "\ufffd")]])
  if (!String.prototype[name]) Object.defineProperty(String.prototype, name, { value() { return find(String(this)); }, configurable: true, writable: true });
