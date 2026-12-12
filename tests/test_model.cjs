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
  assert.deepStrictEqual(plain(current), { name: "Alice Example", email: "alice@example.com", sshCommand: "" })
  assert.ok(Model.identityMatches(current, { name: "Alice Example", email: "alice@example.com" }))
  assert.ok(!Model.identityMatches(current, { name: "Alice Example", email: "alice@firma.de" }))
  assert.deepStrictEqual(plain(Model.parseGitIdentity("")), { name: "", email: "", sshCommand: "" })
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
    alice: { name: "Alice Example", email: "alice@example.com", sshKey: "" },
    "alice-work": { name: "", email: "", sshKey: "" }
  })
  assert.ok(text.endsWith("\n"))
})

test("template skips an unsafe git identity, and parsing a fresh template saves nothing yet", () => {
  const text = Model.identitiesTemplate([{ host: "github.com", login: "bob", active: true }], "bob", { name: "--evil", email: "nope" })
  assert.deepStrictEqual(JSON.parse(text), { bob: { name: "", email: "", sshKey: "" } })
  assert.deepStrictEqual(plain(Model.parseIdentities(text)), { identities: {}, error: "" })
  assert.strictEqual(Model.identitiesTemplate([], "", null), "{}\n")
})

// ---- SSH key per account ----

const HOME = "/home/alice"
const own = (path) => "ssh -i '" + path + "' -o IdentitiesOnly=yes"

test("sshKey: ~ expanded, absolute kept, missing is fine", () => {
  const ids = Model.parseIdentities(JSON.stringify({
    alice: { name: "Alice", email: "a@b.co", sshKey: "~/.ssh/id_ed25519_alice" },
    work: { name: "Alice", email: "a@work.co", sshKey: "/keys/work_key" },
    plain: { name: "Alice", email: "a@c.co" }
  }), HOME).identities
  assert.strictEqual(ids.alice.sshKey, "/home/alice/.ssh/id_ed25519_alice")
  assert.strictEqual(ids.work.sshKey, "/keys/work_key")
  assert.strictEqual(ids.plain.sshKey, "")
  assert.ok(!ids.alice.sshKeyInvalid && !ids.plain.sshKeyInvalid)
})

test("sshKey: shell-shaped or odd paths are refused, entry kept", () => {
  for (const bad of ["~/.ssh/my key", "~/.ssh/k'; rm -rf ~; '", "$HOME/.ssh/k", "~/.ssh/`id`", "relative/key",
                     "/a/../etc/shadow", "~user/.ssh/k", "/k\nx", 42]) {
    const ids = Model.parseIdentities(JSON.stringify({ alice: { name: "Alice", email: "a@b.co", sshKey: bad } }), HOME).identities
    assert.strictEqual(ids.alice.sshKey, "", String(bad))
    assert.ok(ids.alice.sshKeyInvalid, String(bad))
  }
  // A HOME that isn't a plain path can't be used to expand ~ either.
  const ids = Model.parseIdentities('{"alice":{"name":"A","email":"a@b.co","sshKey":"~/.ssh/k"}}', "/home/x y").identities
  assert.ok(ids.alice.sshKeyInvalid)
})

test("own sshCommand recognized, a hand-written one is not", () => {
  assert.ok(Model.isOwnSshCommand(own("/home/alice/.ssh/k")))
  assert.strictEqual(Model.keyPathOf(own("/home/alice/.ssh/k")), "/home/alice/.ssh/k")
  assert.ok(!Model.isOwnSshCommand("ssh -i ~/.ssh/k"))
  assert.ok(!Model.isOwnSshCommand("ssh -i '/k' -o IdentitiesOnly=yes -v"))
  assert.strictEqual(Model.keyPathOf("ssh -F /my/config"), "")
})

test("git output with core.sshcommand", () => {
  const current = Model.parseGitIdentity("user.name Alice\nuser.email a@b.co\ncore.sshcommand " + own("/k/a") + "\n")
  assert.strictEqual(current.sshCommand, own("/k/a"))
})

test("switching to an account with a key sets core.sshCommand", () => {
  const wanted = { name: "Alice", email: "a@b.co", sshKey: "/k/a", sshKeyInvalid: false }
  const current = { name: "Alice", email: "a@b.co", sshCommand: "" }
  assert.deepStrictEqual(plain(Model.gitIdentityCommands(wanted, current)).slice(2), [
    ["git", "config", "--global", "core.sshCommand", own("/k/a")]
  ])
  assert.ok(!Model.identityMatches(current, wanted))
  assert.ok(Model.identityMatches({ name: "Alice", email: "a@b.co", sshCommand: own("/k/a") }, wanted))
  assert.ok(!Model.identityMatches({ name: "Alice", email: "a@b.co", sshCommand: own("/k/other") }, wanted))
})

test("switching to an account without a key clears only the widget's own sshCommand", () => {
  const wanted = { name: "Bob", email: "b@b.co", sshKey: "", sshKeyInvalid: false }
  const ours = { name: "Bob", email: "b@b.co", sshCommand: own("/k/a") }
  assert.deepStrictEqual(plain(Model.gitIdentityCommands(wanted, ours)).slice(2), [
    ["git", "config", "--global", "--unset", "core.sshCommand"]
  ])
  assert.ok(!Model.identityMatches(ours, wanted))
  const theirs = { name: "Bob", email: "b@b.co", sshCommand: "ssh -F /my/config" }
  assert.strictEqual(Model.gitIdentityCommands(wanted, theirs).length, 2)
  assert.ok(Model.identityMatches(theirs, wanted))
})

test("an unusable sshKey leaves SSH as it is", () => {
  const wanted = { name: "Bob", email: "b@b.co", sshKey: "", sshKeyInvalid: true }
  const ours = { name: "Bob", email: "b@b.co", sshCommand: own("/k/a") }
  assert.strictEqual(Model.gitIdentityCommands(wanted, ours).length, 2)
  assert.ok(Model.identityMatches(ours, wanted))
})

test("template carries over the widget's own key for the active account", () => {
  const text = Model.identitiesTemplate([{ host: "github.com", login: "alice", active: true }], "alice",
    { name: "Alice", email: "a@b.co", sshCommand: own("/home/alice/.ssh/k") })
  assert.strictEqual(JSON.parse(text).alice.sshKey, "/home/alice/.ssh/k")
  const other = Model.identitiesTemplate([{ host: "github.com", login: "alice", active: true }], "alice",
    { name: "Alice", email: "a@b.co", sshCommand: "ssh -F /my/config" })
  assert.strictEqual(JSON.parse(other).alice.sshKey, "")
})

// ---- Default SSH key ----

const sshG = [
  "user alice", "hostname github.com", "identitiesonly no",
  "identityfile ~/.ssh/id_rsa", "identityfile ~/.ssh/id_ecdsa", "identityfile ~/.ssh/id_ed25519",
  "identityfile ~/.ssh/my key", "identityfile /etc/ssh/$(id)", "identityfile ~/.ssh/id_rsa"
].join("\n")

test("ssh -G identity files: expanded, deduplicated, odd ones skipped", () => {
  assert.deepStrictEqual(plain(Model.parseSshIdentityFiles(sshG, HOME)), [
    "/home/alice/.ssh/id_rsa", "/home/alice/.ssh/id_ecdsa", "/home/alice/.ssh/id_ed25519"
  ])
  assert.deepStrictEqual(plain(Model.parseSshIdentityFiles("", HOME)), [])
})

test("find command only takes plain absolute paths", () => {
  assert.deepStrictEqual(plain(Model.existingFilesCommand(["/a/k", "-delete", "rel", "/b/k"])),
    ["find", "-L", "/a/k", "/b/k", "-maxdepth", "0", "-type", "f"])
  assert.deepStrictEqual(plain(Model.existingFilesCommand([])), [])
})

test("first existing key follows ssh's order, not find's", () => {
  const candidates = ["/h/.ssh/id_rsa", "/h/.ssh/id_ecdsa", "/h/.ssh/id_ed25519"]
  assert.strictEqual(Model.firstExisting(candidates, "/h/.ssh/id_ed25519\n/h/.ssh/id_ecdsa\n"), "/h/.ssh/id_ecdsa")
  assert.strictEqual(Model.firstExisting(candidates, ""), "")
})

test("ssh status: default key without an owner", () => {
  const st = Model.sshStatus({ sshCommand: "" }, {}, "kenji", "/h/.ssh/id_ed25519")
  assert.deepStrictEqual(plain(st), { kind: "default", key: "/h/.ssh/id_ed25519", owner: "", wrongAccount: false })
})

test("ssh status: default key saved for another account warns", () => {
  const ids = { mm: { name: "M", email: "m@b.co", sshKey: "/h/.ssh/id_ed25519" }, kenji: { name: "K", email: "k@b.co", sshKey: "" } }
  const st = Model.sshStatus({ sshCommand: "" }, ids, "kenji", "/h/.ssh/id_ed25519")
  assert.strictEqual(st.owner, "mm")
  assert.ok(st.wrongAccount)
  assert.ok(!Model.sshStatus({ sshCommand: "" }, ids, "mm", "/h/.ssh/id_ed25519").wrongAccount)
})

test("ssh status: own and custom sshCommand", () => {
  const ids = { mm: { name: "M", email: "m@b.co", sshKey: "/h/.ssh/id_ed25519" } }
  const st = Model.sshStatus({ sshCommand: own("/h/.ssh/id_ed25519") }, ids, "mm", "/h/.ssh/id_rsa")
  assert.deepStrictEqual(plain(st), { kind: "own", key: "/h/.ssh/id_ed25519", owner: "mm", wrongAccount: false })
  assert.strictEqual(Model.sshStatus({ sshCommand: "ssh -F /x" }, ids, "mm", "/h/.ssh/id_ed25519").kind, "custom")
  assert.strictEqual(Model.sshStatus({ sshCommand: "" }, ids, "mm", "").kind, "none")
  assert.strictEqual(Model.fileName("/h/.ssh/id_ed25519"), "id_ed25519")
})

// ---- ssh-agent ----

test("agent socket: SSH_AUTH_SOCK by default, IdentityAgent wins, none disables", () => {
  assert.strictEqual(Model.agentSocket("hostname github.com", "/run/user/1000/ssh-agent.socket", HOME), "/run/user/1000/ssh-agent.socket")
  assert.strictEqual(Model.agentSocket("identityagent SSH_AUTH_SOCK", "/run/a.sock", HOME), "/run/a.sock")
  assert.strictEqual(Model.agentSocket("identityagent ~/.1password/agent.sock", "/run/a.sock", HOME), "/home/alice/.1password/agent.sock")
  assert.strictEqual(Model.agentSocket("identityagent none", "/run/a.sock", HOME), "")
  assert.strictEqual(Model.agentSocket("hostname github.com", "", HOME), "")
  assert.strictEqual(Model.agentSocket("identityagent /tmp/$(id)", "", HOME), "")
})

test("ssh status: an agent with keys is named instead of a guessed file", () => {
  assert.deepStrictEqual(plain(Model.sshStatus({ sshCommand: "" }, {}, "kenji", "/h/.ssh/id_ed25519", true)),
    { kind: "agent", key: "", owner: "", wrongAccount: false })
  assert.strictEqual(Model.sshStatus({ sshCommand: "" }, {}, "kenji", "/h/.ssh/id_ed25519", false).kind, "default")
  // The widget's own key still wins: IdentitiesOnly makes ssh use exactly it.
  assert.strictEqual(Model.sshStatus({ sshCommand: own("/h/k") }, {}, "kenji", "", true).kind, "own")
})

console.log(`${passed} passed`)
