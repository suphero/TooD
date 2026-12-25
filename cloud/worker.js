// TooD's server on Cloudflare. The API itself is Blood (api/api.blood), compiled to api.wasm.
// This file checks the token, keeps the records, and passes calls on.
import { DurableObject } from "cloudflare:workers";
import api from "./api.wasm";
import { Logins, isPass } from "./login.js";

const MOST = 8 * 1024 * 1024; // bytes in one request
const encoder = new TextEncoder();
const decoder = new TextDecoder();

const refuse = (status, message) => Response.json({ error: message }, { status });

async function isToken(given, token) {
  if (!token || token.length < 32) return false; // without a proper secret nobody gets in
  const hash = (text) => crypto.subtle.digest("SHA-256", encoder.encode(text));
  const [a, b] = await Promise.all([hash(given), hash(token)]);
  return crypto.subtle.timingSafeEqual(a, b);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const call = `${request.method} ${url.pathname}`;
    // One person's list is one object, so changes from all their devices are put in one order.
    const records = env.RECORDS.getByName("tood");
    const key = (request.headers.get("Authorization") ?? "").replace(/^Bearer /i, "");
    const signingIn = call === "POST /v1/login"; // the only call without a key
    if (!signingIn && !(await isToken(key, env.TOOD_TOKEN)) && !(isPass(key) && (await records.knows(key)))) {
      return refuse(401, "Sign in at /v1/login, or send the token as 'Authorization: Bearer <token>'.");
    }
    if (signingIn && Number(request.headers.get("Content-Length") ?? MOST) > 4096) return refuse(413, "Too large.");
    if (Number(request.headers.get("Content-Length") ?? 0) > MOST) return refuse(413, "Too large.");
    const body = await request.text();
    if (body.length > MOST) return refuse(413, "Too large.");
    const [status, text] = await (LOGIN_CALLS.has(call)
      ? records.login(call, body, key)
      : records.call(request.method, url.pathname + url.search, body));
    const empty = status === 204 || text === "";
    return new Response(empty ? null : text, { status, headers: empty ? {} : { "Content-Type": "application/json" } });
  },
};

const LOGIN_CALLS = new Set(["POST /v1/login", "POST /v1/password", "DELETE /v1/password", "POST /v1/logout"]);
const KINDS = ["tasks", "projects", "sections"];

export class Records extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.logins = new Logins(this.sql);
    // A record is stored as the JSON that Blood wrote, so a new field needs no change here.
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS records (
        kind TEXT NOT NULL, id INTEGER NOT NULL, rev INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY (kind, id)
      ) WITHOUT ROWID;
      CREATE INDEX IF NOT EXISTS records_rev ON records (rev);
      CREATE TABLE IF NOT EXISTS counter (id INTEGER PRIMARY KEY CHECK (id = 1), rev INTEGER NOT NULL, next_id INTEGER NOT NULL);
      INSERT OR IGNORE INTO counter VALUES (1, 0, 1);
    `);
  }

  knows(pass) { return this.logins.knows(pass); }

  login(call, body, key) {
    switch (call) {
      case "POST /v1/login": return this.logins.signIn(body);
      case "POST /v1/password": return this.logins.change(body, key);
      case "DELETE /v1/password": return this.logins.remove();
      default: return this.logins.signOut(key);
    }
  }

  call(method, target, body) {
    try {
      return this.ctx.storage.transactionSync(() => this.run(JSON.stringify({ method, target, body })));
    } catch (e) {
      // Nothing was saved. The phone keeps its changes and sends them again.
      console.error(JSON.stringify({ message: "call failed", method, error: String(e) }));
      return [500, '{"error":"The server failed; nothing was saved."}'];
    }
  }

  /** Runs one call in a fresh instance, so no call can leave anything behind for the next. */
  run(call) {
    let wasm;
    let text = "500";
    let result = new Uint8Array();
    const bytes = (at, n) => new Uint8Array(wasm.memory.buffer, at >>> 0, n >>> 0);
    const imports = {
      tood_since: (seen) => (result = encoder.encode(this.since(Number(seen)))).length,
      tood_next_id: () => BigInt(this.counter().next_id),
      tood_write: (at, n, nextId) => (this.write(JSON.parse(decoder.decode(bytes(at, n))), Number(nextId)), 1),
      tood_take: (at, n) => bytes(at, n).set(result.subarray(0, n >>> 0)),
      tood_reply: (at, n) => { text = decoder.decode(bytes(at, n)); },
    };
    wasm = new WebAssembly.Instance(api, { env: imports }).exports;
    wasm.__wasm_call_ctors?.();
    const given = encoder.encode(call);
    const input = this.room(wasm, given.length);
    bytes(input, given.length).set(given);
    wasm.tood_handle(input, given.length);
    return [Number(text.slice(0, 3)), text.slice(3)];
  }

  room(wasm, n) {
    const at = wasm.blood_alloc(n, 16) >>> 0;
    if (!at) throw new Error("out of memory");
    return at;
  }

  counter() {
    return this.sql.exec("SELECT rev, next_id FROM counter").one();
  }

  since(seen) {
    const found = { tasks: [], projects: [], sections: [] };
    for (const r of this.sql.exec("SELECT kind, body FROM records WHERE rev > ? ORDER BY rev, id", seen)) found[r.kind].push(r.body);
    return `{"seen":${this.counter().rev},${KINDS.map((k) => `"${k}":[${found[k].join()}]`).join()}}`;
  }

  write(changes, nextId) {
    const rev = this.counter().rev + 1;
    this.sql.exec("UPDATE counter SET rev = ?, next_id = ?", rev, nextId);
    for (const kind of KINDS) {
      for (const record of changes[kind] ?? []) {
        this.sql.exec("INSERT OR REPLACE INTO records VALUES (?, ?, ?, ?)", kind, record.id, rev, JSON.stringify({ ...record, rev, edit: 0 }));
      }
    }
  }
}
