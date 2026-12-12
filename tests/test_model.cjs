// Run: node tests/test_model.cjs
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const Model = {}
vm.createContext(Model)
vm.runInContext(source, Model)

const plain = (value) => JSON.parse(JSON.stringify(value))
let passed = 0
function test(name, fn) { fn(); passed++; console.log("ok -", name) }

test("current gh format with several accounts", () => {
  const parsed = Model.parseHosts([
    "github.com:",
    "    git_protocol: ssh",
    "    users:",
    "        alice:",
    "        alice-work:",
    "            git_protocol: https",
    "    user: alice-work",
    ""
  ].join("\n"))
  assert.deepStrictEqual(plain(parsed), {
    accounts: [
      { host: "github.com", login: "alice", active: false },
      { host: "github.com", login: "alice-work", active: true }
    ],
    activeLogin: "alice-work",
    activeHost: "github.com"
  })
})

test("legacy file without users: block, token line ignored", () => {
  const parsed = Model.parseHosts("github.com:\n  oauth_token: gho_secret\n  user: bob\n  git_protocol: https\n")
  assert.deepStrictEqual(plain(parsed.accounts), [{ host: "github.com", login: "bob", active: true }])
  assert.ok(!JSON.stringify(parsed).includes("gho_secret"))
})

test("github.com wins the label over an enterprise host listed first", () => {
  const parsed = Model.parseHosts("ghe.example.com:\n  users:\n    carol_corp:\n  user: carol_corp\ngithub.com:\n  users:\n    carol:\n  user: carol\n")
  assert.strictEqual(parsed.activeLogin, "carol")
  assert.strictEqual(parsed.activeHost, "github.com")
  assert.strictEqual(Model.hostCount(parsed.accounts), 2)
})

test("quoted values and comments", () => {
  const parsed = Model.parseHosts("\"github.com\":\n  users:\n    'dave': # main\n  user: \"dave\" # active\n")
  assert.strictEqual(parsed.activeLogin, "dave")
})

test("empty or missing file", () => {
  assert.deepStrictEqual(plain(Model.parseHosts("")), { accounts: [], activeLogin: "", activeHost: "" })
  assert.deepStrictEqual(plain(Model.parseHosts(undefined)).accounts, [])
})

test("markup-shaped and shell-shaped names are dropped", () => {
  const parsed = Model.parseHosts([
    "github.com:",
    "  users:",
    "    \"<img src=https://example.invalid/t>\":",
    "    \"x; rm -rf ~\":",
    "    \"$(id)\":",
    "    eve:",
    "  user: \"<b>eve</b>\"",
    "\"<i>host</i>\":",
    "  user: mallory"
  ].join("\n"))
  assert.deepStrictEqual(plain(parsed.accounts), [{ host: "github.com", login: "eve", active: false }])
  assert.strictEqual(parsed.activeLogin, "")
})

test("switch command is an argv list and refuses unsafe values", () => {
  assert.deepStrictEqual(plain(Model.switchCommand("github.com", "alice")),
    ["gh", "auth", "switch", "--hostname", "github.com", "--user", "alice"])
  assert.deepStrictEqual(plain(Model.switchCommand("github.com", "--help")), [])
  assert.deepStrictEqual(plain(Model.switchCommand("github.com", "a b")), [])
  assert.deepStrictEqual(plain(Model.switchCommand("evil.com;id", "alice")), [])
})

test("config path follows GH_CONFIG_DIR, then XDG_CONFIG_HOME, then HOME", () => {
  assert.strictEqual(Model.configPath({ GH_CONFIG_DIR: "/x/gh/", HOME: "/h" }), "/x/gh/hosts.yml")
  assert.strictEqual(Model.configPath({ XDG_CONFIG_HOME: "/c", HOME: "/h" }), "/c/gh/hosts.yml")
  assert.strictEqual(Model.configPath({ HOME: "/h" }), "/h/.config/gh/hosts.yml")
})

test("short error keeps the last line, bounded", () => {
  assert.strictEqual(Model.shortError("noise\nfailed to switch\n\n"), "failed to switch")
  assert.strictEqual(Model.shortError("x".repeat(500)).length, 158)
})

test("bounds on huge input", () => {
  let text = ""
  for (let h = 0; h < 40; h++) {
    text += `h${h}.example.com:\n  users:\n`
    for (let u = 0; u < 100; u++) text += `    u${u}:\n`
  }
  const parsed = Model.parseHosts(text)
  assert.ok(parsed.accounts.length <= 16 * 32)
})

test("identities file: valid entries kept, bad ones dropped", () => {
  const parsed = Model.parseIdentities(JSON.stringify({
    alice: { name: "Alice Example", email: "alice@example.com" },
    "alice-work": { name: "Alice Example", email: "alice@firma.de" },
    "<b>x</b>": { name: "X", email: "x@example.com" },
    opt: { name: "--add core.pager=evil", email: "a@b.co" },
    markup: { name: "<img src=https://example.invalid/t>", email: "a@b.co" },
    newline: { name: "Eve\n[core]", email: "eve@example.com" },
    bademail: { name: "Bob", email: "-bob@example.com" },
    noemail: { name: "Bob" }
  }))
  assert.strictEqual(parsed.error, "")
  assert.deepStrictEqual(Object.keys(parsed.identities).sort(), ["alice", "alice-work"])
})

test("identities file: empty, missing, broken", () => {
  assert.deepStrictEqual(plain(Model.parseIdentities("")), { identities: {}, error: "" })
  assert.strictEqual(Model.parseIdentities("{ nope").error, "invalid")
  assert.strictEqual(Model.parseIdentities("[1,2]").error, "invalid")
})

test("identityFor ignores prototype keys", () => {
  const ids = Model.parseIdentities('{"alice":{"name":"A","email":"a@b.co"}}').identities
  assert.strictEqual(Model.identityFor(ids, "constructor"), null)
  assert.strictEqual(Model.identityFor(ids, "alice").email, "a@b.co")
  assert.strictEqual(Model.identityFor(ids, "bob"), null)
})

test("git identity output parsed and compared", () => {
  const current = Model.parseGitIdentity("user.name Alice Example\nuser.email alice@example.com\n")
  assert.deepStrictEqual(plain(current), { name: "Alice Example", email: "alice@example.com" })
  assert.ok(Model.identityMatches(current, { name: "Alice Example", email: "alice@example.com" }))
  assert.ok(!Model.identityMatches(current, { name: "Alice Example", email: "alice@firma.de" }))
  assert.deepStrictEqual(plain(Model.parseGitIdentity("")), { name: "", email: "" })
})

test("git commands are argv lists, refused for unsafe identities", () => {
  assert.deepStrictEqual(plain(Model.gitIdentityCommands({ name: "Alice Example", email: "alice@example.com" })), [
    ["git", "config", "--global", "user.name", "Alice Example"],
    ["git", "config", "--global", "user.email", "alice@example.com"]
  ])
  assert.deepStrictEqual(plain(Model.gitIdentityCommands({ name: "-x", email: "a@b.co" })), [])
  assert.deepStrictEqual(plain(Model.gitIdentityCommands(null)), [])
})

test("identities path follows XDG_CONFIG_HOME", () => {
  assert.strictEqual(Model.identitiesPath({ XDG_CONFIG_HOME: "/c/", HOME: "/h" }), "/c/omarchy/github-accounts.json")
  assert.strictEqual(Model.identitiesPath({ HOME: "/h" }), "/h/.config/omarchy/github-accounts.json")
})

test("template lists each login once, fills only the active one", () => {
  const accounts = [
    { host: "github.com", login: "alice", active: true },
    { host: "github.com", login: "alice-work", active: false },
    { host: "ghe.example.com", login: "alice", active: true }
  ]
  const text = Model.identitiesTemplate(accounts, "alice", { name: "Alice Example", email: "alice@example.com" })
  assert.deepStrictEqual(JSON.parse(text), {
    alice: { name: "Alice Example", email: "alice@example.com" },
    "alice-work": { name: "", email: "" }
  })
  assert.ok(text.endsWith("\n"))
})

test("template skips an unsafe git identity, and parsing a fresh template saves nothing yet", () => {
  const text = Model.identitiesTemplate([{ host: "github.com", login: "bob", active: true }], "bob", { name: "--evil", email: "nope" })
  assert.deepStrictEqual(JSON.parse(text), { bob: { name: "", email: "" } })
  assert.deepStrictEqual(plain(Model.parseIdentities(text)), { identities: {}, error: "" })
  assert.strictEqual(Model.identitiesTemplate([], "", null), "{}\n")
})

console.log(`${passed} passed`)
