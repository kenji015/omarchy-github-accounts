// Run: node tests/test_github.cjs
const fs = require("fs")
const path = require("path")
const vm = require("vm")
const assert = require("assert")

const source = fs.readFileSync(path.join(__dirname, "..", "GitHub.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const G = {}
vm.createContext(G)
vm.runInContext(source, G)

const plain = (value) => JSON.parse(JSON.stringify(value))
let passed = 0
function test(name, fn) { fn(); passed++; console.log("ok -", name) }

test("profile: fields kept, bounded, links checked", () => {
  const p = G.parseProfile(JSON.stringify({
    login: "alice", name: "Alice\u0007 Example", bio: "x".repeat(400),
    avatar_url: "https://avatars.githubusercontent.com/u/1?v=4", html_url: "https://github.com/alice",
    public_repos: 16, total_private_repos: null, followers: 2, following: -3
  }), "github.com")
  assert.strictEqual(p.login, "alice")
  assert.strictEqual(p.name, "Alice Example")
  assert.strictEqual(p.bio.length, 300)
  assert.strictEqual(p.avatarUrl, "https://avatars.githubusercontent.com/u/1?v=4")
  assert.strictEqual(p.htmlUrl, "https://github.com/alice")
  assert.strictEqual(p.privateRepos, 0)
  assert.strictEqual(p.following, 0)
})

test("profile: bad login or foreign links refused", () => {
  assert.strictEqual(G.parseProfile('{"login":"<b>x</b>"}', "github.com"), null)
  assert.strictEqual(G.parseProfile("not json", "github.com"), null)
  const p = G.parseProfile(JSON.stringify({ login: "a", avatar_url: "https://evil.example/t.png", html_url: "javascript:alert(1)" }), "github.com")
  assert.strictEqual(p.avatarUrl, "")
  assert.strictEqual(p.htmlUrl, "")
})

test("urls: only https into the account's host", () => {
  assert.ok(G.isSafeUrl("https://github.com/a/b/commit/abc", "github.com", false))
  assert.ok(G.isSafeUrl("https://ghe.corp/a/b", "ghe.corp", false))
  assert.ok(!G.isSafeUrl("http://github.com/a", "github.com", false))
  assert.ok(!G.isSafeUrl("https://github.com.evil.example/a", "github.com", false))
  assert.ok(!G.isSafeUrl("https://github.com/a b", "github.com", false))
  assert.ok(!G.isSafeUrl("https://avatars.githubusercontent.com/u/1", "github.com", false))
  assert.ok(G.isSafeUrl("https://avatars2.githubusercontent.com/u/1", "github.com", true))
})

test("calendar: levels mapped, weeks bounded", () => {
  const weeks = []
  for (let w = 0; w < 60; w++) weeks.push({ contributionDays: [
    { date: "2026-01-01", contributionCount: 3, contributionLevel: "SECOND_QUARTILE" },
    { date: "bad", contributionCount: 1, contributionLevel: "NONE" },
    { date: "2026-01-02", contributionCount: 0, contributionLevel: "WEIRD" }
  ] })
  const c = G.parseCalendar(JSON.stringify({ data: { user: { contributionsCollection: { contributionCalendar: { totalContributions: 42, weeks } } } } }))
  assert.strictEqual(c.total, 42)
  assert.strictEqual(c.weeks.length, 54)
  assert.deepStrictEqual(plain(c.weeks[0]), [
    { date: "2026-01-01", count: 3, level: 2 },
    { date: "2026-01-02", count: 0, level: 0 }
  ])
  assert.strictEqual(G.parseCalendar('{"data":{"user":null}}'), null)
})

test("commits: first line of the message, short sha, checked links", () => {
  const items = [
    { sha: "0123456789abcdef", html_url: "https://github.com/alice/app/commit/0123456", repository: { full_name: "alice/app" },
      commit: { message: "Fix login\n\nLong body", author: { date: "2026-12-10T08:00:00Z" } } },
    { sha: "zz", html_url: "https://evil.example/x", repository: { full_name: "alice/../x" }, commit: { message: "bad" } },
    { sha: "abcdef0", html_url: "https://evil.example/x", repository: { full_name: "alice/web" }, commit: { message: "<img src=x>" } }
  ]
  const c = G.parseCommits(JSON.stringify({ total_count: 3, items }), "github.com")
  assert.strictEqual(c.length, 2)
  assert.deepStrictEqual(plain(c[0]), { repo: "alice/app", message: "Fix login", sha: "0123456", date: "2026-12-10T08:00:00Z", url: "https://github.com/alice/app/commit/0123456" })
  assert.strictEqual(c[1].url, "")
  assert.strictEqual(c[1].message, "<img src=x>")   // shown as plain text by the view
})

test("repos: parsed, private flagged, filtered", () => {
  const r = G.parseRepos(JSON.stringify([
    { name: "app", nameWithOwner: "alice/app", description: "My app", visibility: "PRIVATE", pushedAt: "2026-12-07T20:54:20Z",
      primaryLanguage: { name: "TypeScript" }, stargazerCount: 1, isFork: false, isArchived: false, url: "https://github.com/alice/app" },
    { name: "x", nameWithOwner: "alice/..", visibility: "PUBLIC" },
    { name: "dots", nameWithOwner: "alice/my.dots", visibility: "PUBLIC", primaryLanguage: null, url: "https://github.com/alice/my.dots" }
  ]), "github.com")
  assert.strictEqual(r.length, 2)
  assert.strictEqual(r[0].isPrivate, true)
  assert.strictEqual(r[0].language, "TypeScript")
  assert.strictEqual(r[1].name, "my.dots")
  assert.strictEqual(r[1].language, "")
  assert.deepStrictEqual(plain(G.filterRepos(r, "type")).map((x) => x.name), ["app"])
  assert.strictEqual(G.filterRepos(r, "").length, 2)
  assert.strictEqual(G.parseRepos('{"not":"a list"}', "github.com"), null)
})

test("commands are argv lists and refuse unsafe input", () => {
  assert.deepStrictEqual(plain(G.calendarCommand("alice")).slice(0, 4), ["gh", "api", "graphql", "-f"])
  assert.strictEqual(G.calendarCommand("alice")[6], "login=alice")
  assert.deepStrictEqual(plain(G.calendarCommand("a;b")), [])
  assert.ok(G.commitsCommand("alice").includes("q=author:alice"))
  assert.deepStrictEqual(plain(G.reposCommand("--help")), [])
  assert.deepStrictEqual(plain(G.cloneCommand("alice/app", "/home/alice/Projects/app")), ["gh", "repo", "clone", "alice/app", "/home/alice/Projects/app"])
  assert.deepStrictEqual(plain(G.cloneCommand("alice/app; rm -rf ~", "/x")), [])
  assert.deepStrictEqual(plain(G.cloneCommand("alice/app", "")), [])
})

test("clone target: ~ expanded, spaces allowed, .. and relative refused", () => {
  const home = "/home/alice"
  assert.strictEqual(G.cloneTarget("~/Projects", home, "app"), "/home/alice/Projects/app")
  assert.strictEqual(G.cloneTarget("~/My Code/", home, "app"), "/home/alice/My Code/app")
  assert.strictEqual(G.cloneTarget("/srv/git", home, "my.dots"), "/srv/git/my.dots")
  assert.strictEqual(G.cloneTarget("/", home, "app"), "/app")
  assert.strictEqual(G.cloneTarget("~", home, "app"), "/home/alice/app")
  assert.strictEqual(G.cloneTarget("", home, "app"), "")
  assert.strictEqual(G.cloneTarget("Projects", home, "app"), "")
  assert.strictEqual(G.cloneTarget("~/a/../../etc", home, "app"), "")
  assert.strictEqual(G.cloneTarget("~/x\ny", home, "app"), "")
  assert.strictEqual(G.cloneTarget("~/Projects", home, ".."), "")
  assert.strictEqual(G.displayFolder("/home/alice/Projects", home), "~/Projects")
  assert.strictEqual(G.displayFolder("/srv/git", home), "/srv/git")
})

test("state: last clone folder round-trips, junk ignored", () => {
  assert.strictEqual(G.parseState(G.stateText("~/Projects")).lastCloneFolder, "~/Projects")
  assert.strictEqual(G.parseState("").lastCloneFolder, "")
  assert.strictEqual(G.parseState('{"lastCloneFolder":"a\\nb"}').lastCloneFolder, "")
  assert.strictEqual(G.statePath({ HOME: "/h" }), "/h/.local/state/omarchy/github-accounts.json")
  assert.strictEqual(G.statePath({ XDG_STATE_HOME: "/s/", HOME: "/h" }), "/s/omarchy/github-accounts.json")
})

test("repo commits: command checked, author login or name, links checked", () => {
  assert.deepStrictEqual(plain(G.repoCommitsCommand("alice/my.repo")),
    ["gh", "api", "-X", "GET", "repos/alice/my.repo/commits", "-f", "per_page=100"])
  assert.deepStrictEqual(plain(G.repoCommitsCommand("alice/../x")), [])
  assert.deepStrictEqual(plain(G.repoCommitsCommand("alice/..")), [])
  const c = G.parseRepoCommits(JSON.stringify([
    { sha: "abcdef0123456789", html_url: "https://github.com/alice/r/commit/abcdef0",
      commit: { message: "Fix it\n\nlong body", author: { name: "Alice", date: "2026-12-01T10:00:00Z" } },
      author: { login: "alice" } },
    { sha: "nothex", html_url: "https://evil.example/x",
      commit: { message: "<img src=x>", author: { name: "Someone Else", date: "yesterday" } }, author: null }
  ]), "github.com")
  assert.strictEqual(c.length, 2)
  assert.strictEqual(c[0].message, "Fix it")
  assert.strictEqual(c[0].author, "alice")
  assert.strictEqual(c[0].sha, "abcdef0")
  assert.strictEqual(c[1].author, "Someone Else")
  assert.strictEqual(c[1].sha, "")
  assert.strictEqual(c[1].date, "")
  assert.strictEqual(c[1].url, "")
  assert.strictEqual(G.parseRepoCommits('{"message":"Not Found"}', "github.com"), null)
  assert.strictEqual(G.parseRepoCommits(JSON.stringify(new Array(150).fill({})), "github.com").length, 100)
  assert.ok(G.isEmptyRepoError("gh: Git Repository is empty. (HTTP 409)"))
  assert.ok(!G.isEmptyRepoError("gh: Not Found (HTTP 404)"))
})

console.log(`${passed} passed`)
