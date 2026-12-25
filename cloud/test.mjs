// Checks the Worker end to end on this Mac: `node cloud/test.mjs URL TOKEN`. It adds and deletes tasks,
// so cloud/test.sh runs it against a throwaway local copy, never the real server.
import assert from "node:assert/strict";
const [base, token] = process.argv.slice(2);
assert.match(base, /^http:\/\/(127\.0\.0\.1|localhost):/, "only for a local copy");

const send = (method, path, body, auth = `Bearer ${token}`) =>
  fetch(base + path, { method, headers: { Authorization: auth }, body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body) });
const ok = async (method, path, body, status = 200) => {
  const r = await send(method, path, body);
  const text = await r.text();
  assert.equal(r.status, status, `${method} ${path}: ${r.status} ${text.slice(0, 200)}`);
  return text ? JSON.parse(text) : undefined;
};

assert.equal((await send("GET", "/v1/tasks", undefined, "")).status, 401);
assert.equal((await send("GET", "/v1/tasks", undefined, "Bearer " + "x".repeat(64))).status, 401);
assert.deepEqual(await ok("GET", "/v1/tasks"), []);

const t = await ok("POST", "/v1/quick", { text: "Write report tomorrow 3pm p1 #Work @office ş", today: 20812 }, 201);
assert.equal(t.due, 20813); assert.equal(t.minute, 900); assert.equal(t.priority, 1); assert.deepEqual(t.labels, ["office"]);
const [work] = await ok("GET", "/v1/projects");
assert.equal(work.name, "Work"); assert.equal(t.project, work.id);
const section = await ok("POST", `/v1/projects/${work.id}/sections`, { name: "Waiting" }, 201);
assert.equal((await ok("GET", "/v1/sections")).length, 1);
await ok("DELETE", `/v1/sections/${section.id}`, undefined, 204);
const done = await ok("POST", `/v1/tasks/${t.id}/complete`, { today: 20812 });
assert.equal(done.done, true); assert.equal(done.finished, 20812);

for (const [method, path, body, status] of [
  ["DELETE", "/v1/tasks/999", undefined, 404], ["GET", "/nope", undefined, 404], ["PATCH", "/v1/tasks", "{}", 405],
  ["POST", "/v1/quick", { text: "tomorrow p1", today: 1 }, 422],
]) assert.equal((await send(method, path, body)).status, status, `${method} ${path}`);
const bad = await send("POST", "/v1/quick", "not json");
assert.ok(bad.status >= 400 && bad.status < 500, `bad JSON: ${bad.status}`);

// Two phones: what one sends, the other gets, and a deletion travels too.
const D = 2 ** 20;
const first = await ok("POST", "/v1/sync", { seen: 0, tasks: [{ id: 3 * D + 1, title: "Robert'); DROP TABLE records;-- 🌱", edit: 5 }] });
const other = await ok("POST", "/v1/sync", { seen: 0 });
const got = other.tasks.find((x) => x.id === 3 * D + 1);
assert.equal(got.title, "Robert'); DROP TABLE records;-- 🌱"); assert.equal(got.rev, first.seen);
assert.equal((await ok("POST", "/v1/sync", { seen: other.seen })).tasks.length, 0);
await ok("DELETE", `/v1/tasks/${got.id}`, undefined, 204);
assert.equal((await ok("POST", "/v1/sync", { seen: other.seen })).tasks[0].gone, true);

const many = Array.from({ length: 1000 }, (_, i) => ({ id: 4 * D + i + 1, title: `Task number ${i}`, note: "n".repeat(100), edit: 1 }));
const time = async (f) => { const a = performance.now(); const r = await f(); return [r, Math.round(performance.now() - a)]; };
const [, up] = await time(() => ok("POST", "/v1/sync", { seen: 0, tasks: many }));
const [all, down] = await time(() => ok("POST", "/v1/sync", { seen: 0 }));
assert.ok(all.tasks.length >= 1000);
const [, idle] = await time(() => ok("POST", "/v1/sync", { seen: all.seen }));
const [, quick] = await time(() => ok("POST", "/v1/quick", { text: "One more", today: 1 }, 201));
console.log(`all checks passed; 1000 tasks up ${up} ms, down ${down} ms, idle sync ${idle} ms, quick add ${quick} ms`);
