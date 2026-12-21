// Run: node tests/model.test.js
const fs = require("fs"), path = require("path"), vm = require("vm"), assert = require("assert")
const M = {}
vm.createContext(M)
vm.runInContext(fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8"), M)

const NOW = 1000000
function status(over) {
  return M.parseStatus(JSON.stringify(Object.assign({
    ok: true, now: NOW, user: "me", units: {}, limine: {}, tools: {},
    boot: { backend: "systemd-boot", entriesReadable: true, entries: [1, 2] },
    configs: [{ name: "root", subvolume: "/", readable: true, count: 2, config: { allowUsers: "me you", numberLimit: 5 },
      snapshots: [{ number: 1, epoch: NOW - 9000 }, { number: 2, epoch: NOW - 1000 }] }]
  }, over)))
}
const boot = (entries, readable = true) => ({ boot: { backend: "systemd-boot", entriesReadable: readable, entries } })

const tests = {
  "healthy systemd-boot machine is ok"() { assert.strictEqual(M.health(status()).level, "ok") },
  "newest snapshot without a boot entry is critical and fixable"() {
    const h = M.health(status(boot([1])))
    assert.strictEqual(h.level, "critical")
    assert.strictEqual(M.fixableIssues(h.issues)[0].unit, "omarchy-boot-sync.service")
  },
  "a snapshot still being published is not a fault"() {
    const s = status(boot([1])); s.now = NOW - 990
    assert.strictEqual(M.health(s).level, "ok")
  },
  "an unreadable entry list is not reported as missing entries"() {
    assert.strictEqual(M.health(status(boot([], false))).level, "ok")
  },
  "stopped limine sync is critical"() {
    const u = "limine-snapper-sync.service"
    const h = M.health(status({ boot: { backend: "limine" }, units: { [u]: { unit: u, present: true, active: "inactive" } } }))
    assert.strictEqual(h.level, "critical")
  },
  "timeline timer only matters to a config that wants it"() {
    const u = "snapper-timeline.timer", units = { [u]: { unit: u, present: true, active: "inactive" } }
    assert.strictEqual(M.health(status({ units })).level, "ok")
    const s = status({ units }); s.configs[0].config.timelineCreate = true
    assert.strictEqual(M.health(s).level, "critical")
  },
  "garbage and older helper output do not throw"() {
    assert.strictEqual(M.parseStatus("{nope").ok, false)
    assert.strictEqual(M.health(M.parseStatus("")).level, "critical")
    assert.strictEqual(M.health(status({ boot: undefined })).level, "ok")
  },
  "markup in descriptions is defused"() {
    assert.ok(!/[<>]/.test(M.sanitize('<img src="http://x">')))
    assert.ok(M.sanitize("x".repeat(5000)).length <= 200)
  },
  "shell quoting survives quotes"() { assert.strictEqual(M.shellQuote("a'b"), "'a'\\''b'") },
  "only listed users may modify"() {
    const c = status().configs[0]
    assert.ok(M.allowsUser(c, "me")); assert.ok(!M.allowsUser(c, "m"))
  }
}
for (const [name, run] of Object.entries(tests)) { run(); console.log("ok -", name) }
