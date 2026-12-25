// Signing in with a username and a password, beside the token from cloud/deploy.sh.
// Whoever signs in gets a pass: a random key for that one device. Only hashes are stored here.
const ROUNDS = 100_000; // the most that Workers allow for PBKDF2
const MOST_PASSES = 50;
const FREE_TRIES = 5;
const MINUTE = 60_000;
const encoder = new TextEncoder();

const hex = (bytes) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
const sha256 = async (text) => hex(await crypto.subtle.digest("SHA-256", encoder.encode(text)));
const refusal = (message) => JSON.stringify({ error: message });

/** Whether a key could be a pass at all, so that other wrong keys never reach the records. */
export const isPass = (key) => /^p_[0-9a-f]{64}$/.test(key);

async function stretch(password, salt) {
  const key = await crypto.subtle.importKey("raw", encoder.encode(password), "PBKDF2", false, ["deriveBits"]);
  return crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", salt, iterations: ROUNDS }, key, 256);
}

function read(body) {
  try {
    const { name, password } = JSON.parse(body);
    if (typeof name === "string" && typeof password === "string") return { name: name.trim().toLowerCase(), password: password.normalize("NFC") };
  } catch {}
  return null;
}

export class Logins {
  constructor(sql) {
    this.sql = sql;
    sql.exec(`
      CREATE TABLE IF NOT EXISTS login (id INTEGER PRIMARY KEY CHECK (id = 1), name TEXT NOT NULL, salt BLOB NOT NULL, hash BLOB NOT NULL);
      CREATE TABLE IF NOT EXISTS passes (hash TEXT PRIMARY KEY, made INTEGER NOT NULL) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS tries (id INTEGER PRIMARY KEY CHECK (id = 1), wrong INTEGER NOT NULL, last INTEGER NOT NULL, until INTEGER NOT NULL);
      INSERT OR IGNORE INTO tries VALUES (1, 0, 0, 0);
    `);
  }

  async knows(pass) {
    return this.sql.exec("SELECT 1 FROM passes WHERE hash = ?", await sha256(pass)).toArray().length > 0;
  }

  async signIn(body) {
    const given = read(body);
    if (!given || given.password.length > 200) return [400, refusal("Send a name and a password.")];
    const now = Date.now();
    const t = this.sql.exec("SELECT wrong, last, until FROM tries").one();
    if (now < t.until) return [429, refusal("Too many wrong tries. Wait a while.")];
    // Counted as wrong before the slow part, so that tries sent together are all counted.
    const wrong = (now - t.last > 60 * MINUTE ? 0 : t.wrong) + 1;
    const wait = wrong < FREE_TRIES ? 0 : Math.min(15 * MINUTE, 2 ** (wrong - FREE_TRIES) * (MINUTE / 2));
    this.sql.exec("UPDATE tries SET wrong = ?, last = ?, until = ?", wrong, now, wait && now + wait);
    const [saved] = this.sql.exec("SELECT name, salt, hash FROM login").toArray();
    // Without a login, or with another name, it takes as long and says the same.
    const hash = await stretch(given.password, saved ? saved.salt : new Uint8Array(16));
    const right = crypto.subtle.timingSafeEqual(hash, saved ? saved.hash : new Uint8Array(32));
    if (!saved || !right || saved.name !== given.name) return [401, refusal("Wrong username or password.")];
    const pass = "p_" + hex(crypto.getRandomValues(new Uint8Array(32)));
    const kept = await sha256(pass);
    this.sql.exec("UPDATE tries SET wrong = 0, until = 0");
    this.sql.exec("INSERT INTO passes VALUES (?, ?)", kept, now);
    this.sql.exec("DELETE FROM passes WHERE hash NOT IN (SELECT hash FROM passes ORDER BY made DESC LIMIT ?)", MOST_PASSES);
    return [200, JSON.stringify({ token: pass })];
  }

  /** Sets or changes the login. Every other device that signed in with the old one has to sign in again. */
  async change(body, key) {
    const given = read(body);
    if (!given || !/^\S{1,30}$/u.test(given.name)) return [400, refusal("The username must be one word of up to 30 characters.")];
    if (given.password.length < 10 || given.password.length > 200) return [400, refusal("The password needs at least 10 characters.")];
    const salt = crypto.getRandomValues(new Uint8Array(16));
    const hash = await stretch(given.password, salt);
    const own = await sha256(key);
    this.sql.exec("INSERT OR REPLACE INTO login VALUES (1, ?, ?, ?)", given.name, salt, hash);
    this.sql.exec("DELETE FROM passes WHERE hash <> ?", own);
    this.sql.exec("UPDATE tries SET wrong = 0, until = 0");
    return [204, ""];
  }

  /** Turns signing in with a password off; the token still works. */
  remove() {
    this.sql.exec("DELETE FROM login");
    this.sql.exec("DELETE FROM passes");
    return [204, ""];
  }

  async signOut(key) {
    this.sql.exec("DELETE FROM passes WHERE hash = ?", await sha256(key));
    return [204, ""];
  }
}
