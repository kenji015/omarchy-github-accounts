.pragma library

// Reads the GitHub CLI's hosts.yml and builds the account list from it.
//
// gh keeps one block per host. Since gh 2.40 every signed-in account sits
// under `users:` and `user:` names the active one; older files only carry
// `user:`. Tokens stay in the system keyring (or in the file as
// `oauth_token:`, which is skipped here and never leaves this parser).
//
//   github.com:
//       git_protocol: ssh
//       users:
//           alice:
//           alice-work:
//       user: alice

var MAX_TEXT = 64 * 1024
var MAX_HOSTS = 16
var MAX_USERS_PER_HOST = 32

// GitHub logins are letters, digits and hyphens; Enterprise managed users add
// an underscore suffix. Anything else is dropped, so nothing markup-shaped or
// shell-shaped ever reaches the label, the tooltip, or the gh command line.
function isSafeLogin(value) {
  return typeof value === "string" && /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(value)
}

function isSafeHost(value) {
  return typeof value === "string" && value.length <= 253
    && /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$/.test(value)
}

function unquote(value) {
  var text = String(value || "").trim()
  if (text.length >= 2 && ((text[0] === '"' && text[text.length - 1] === '"') || (text[0] === "'" && text[text.length - 1] === "'")))
    return text.slice(1, -1)
  return text
}

function stripComment(value) {
  var text = String(value || "")
  // A comment needs whitespace before the #, as in YAML.
  var match = text.match(/^(.*?)\s+#.*$/)
  return match ? match[1] : text
}

// Returns { accounts: [{ host, login, active }], activeLogin, activeHost }.
function parseHosts(text) {
  var source = String(text || "")
  if (source.length > MAX_TEXT) source = source.slice(0, MAX_TEXT)
  var lines = source.split(/\r?\n/)
  var hosts = []
  var current = null
  var hostIndent = -1
  var inUsers = false
  var userIndent = -1

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    if (/^\s*(#.*)?$/.test(line)) continue
    var match = line.match(/^( *)("[^"]*"|'[^']*'|[^\s:#"'][^:#]*?)\s*:(?:\s+(.*))?$/)
    if (!match) continue
    var indent = match[1].length
    var key = unquote(match[2])
    var value = unquote(stripComment(match[3] || ""))

    if (indent === 0) {
      current = null
      if (hosts.length >= MAX_HOSTS || !isSafeHost(key)) continue
      current = { host: key, users: [], active: "" }
      hosts.push(current)
      hostIndent = -1
      inUsers = false
      continue
    }
    if (!current) continue
    if (hostIndent < 0) hostIndent = indent

    if (indent === hostIndent) {
      inUsers = key === "users"
      userIndent = -1
      if (key === "user") current.active = value
      continue
    }
    if (inUsers && indent > hostIndent) {
      if (userIndent < 0) userIndent = indent
      if (indent === userIndent && isSafeLogin(key)
          && current.users.length < MAX_USERS_PER_HOST && current.users.indexOf(key) < 0)
        current.users.push(key)
    }
  }

  var accounts = []
  var activeLogin = ""
  var activeHost = ""
  for (var h = 0; h < hosts.length; h++) {
    var entry = hosts[h]
    var users = entry.users.slice()
    var active = isSafeLogin(entry.active) ? entry.active : ""
    // Files written before gh 2.40 have no users: block.
    if (active !== "" && users.indexOf(active) < 0) users.unshift(active)
    for (var u = 0; u < users.length; u++)
      accounts.push({ host: entry.host, login: users[u], active: users[u] === active })
    // github.com wins the bar label; otherwise the first host with an account.
    if (active !== "" && (activeLogin === "" || (entry.host === "github.com" && activeHost !== "github.com"))) {
      activeLogin = active
      activeHost = entry.host
    }
  }
  return { accounts: accounts, activeLogin: activeLogin, activeHost: activeHost }
}

function hostCount(accounts) {
  var seen = {}
  var count = 0
  for (var i = 0; i < accounts.length; i++) {
    if (!seen[accounts[i].host]) { seen[accounts[i].host] = true; count++ }
  }
  return count
}

// argv for Process, never a shell string: the values are validated anyway.
function switchCommand(host, login) {
  if (!isSafeHost(host) || !isSafeLogin(login)) return []
  return ["gh", "auth", "switch", "--hostname", host, "--user", login]
}

function configPath(env) {
  var ghDir = String(env.GH_CONFIG_DIR || "")
  if (ghDir !== "") return ghDir.replace(/\/+$/, "") + "/hosts.yml"
  var xdg = String(env.XDG_CONFIG_HOME || "")
  if (xdg !== "") return xdg.replace(/\/+$/, "") + "/gh/hosts.yml"
  return String(env.HOME || "") + "/.config/gh/hosts.yml"
}

// ---- Git identity per account ---------------------------------------------
//
// ~/.config/omarchy/github-accounts.json maps a GitHub login to the commit
// identity that goes with it:
//
//   { "alice": { "name": "Alice Example", "email": "alice@example.com" } }

// No control characters, no leading dash (git would read it as an option),
// and short enough to show in one line.
function isSafeName(value) {
  return typeof value === "string" && value.length > 0 && value.length <= 100
    && value.trim() === value && value[0] !== "-" && !/[\u0000-\u001f\u007f<>]/.test(value)
}

function isSafeEmail(value) {
  return typeof value === "string" && value.length <= 254
    && /^[A-Za-z0-9._%+-]+@[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$/.test(value)
    && value[0] !== "-"
}

function identitiesPath(env) {
  var xdg = String(env.XDG_CONFIG_HOME || "")
  var base = xdg !== "" ? xdg.replace(/\/+$/, "") : String(env.HOME || "") + "/.config"
  return base + "/omarchy/github-accounts.json"
}

// Returns { identities: { login: { name, email } }, error: "" | "invalid" }.
function parseIdentities(text) {
  var source = String(text || "")
  if (source.trim() === "") return { identities: {}, error: "" }
  if (source.length > MAX_TEXT) return { identities: {}, error: "invalid" }
  var data
  try { data = JSON.parse(source) } catch (e) { return { identities: {}, error: "invalid" } }
  if (!data || typeof data !== "object" || Array.isArray(data)) return { identities: {}, error: "invalid" }
  var identities = {}
  var count = 0
  for (var login in data) {
    if (!Object.prototype.hasOwnProperty.call(data, login)) continue
    if (count >= MAX_HOSTS * MAX_USERS_PER_HOST) break
    var entry = data[login]
    if (!isSafeLogin(login) || !entry || typeof entry !== "object") continue
    if (!isSafeName(entry.name) || !isSafeEmail(entry.email)) continue
    identities[login] = { name: entry.name, email: entry.email }
    count++
  }
  return { identities: identities, error: "" }
}

function identityFor(identities, login) {
  if (!identities || !isSafeLogin(login)) return null
  return Object.prototype.hasOwnProperty.call(identities, login) ? identities[login] : null
}

// A starting github-accounts.json: one entry per signed-in login, the active
// one filled with the current git identity, the rest left blank to fill in.
function identitiesTemplate(accounts, activeLogin, gitIdentity) {
  var data = {}
  for (var i = 0; i < (accounts || []).length; i++) {
    var login = accounts[i].login
    if (!isSafeLogin(login) || Object.prototype.hasOwnProperty.call(data, login)) continue
    var useGit = login === activeLogin && !!gitIdentity
    data[login] = {
      name: useGit && isSafeName(gitIdentity.name) ? gitIdentity.name : "",
      email: useGit && isSafeEmail(gitIdentity.email) ? gitIdentity.email : ""
    }
  }
  return JSON.stringify(data, null, 2) + "\n"
}

// Output of `git config --global --get-regexp ^user\.(name|email)$`.
function parseGitIdentity(text) {
  var lines = String(text || "").split(/\r?\n/)
  var result = { name: "", email: "" }
  for (var i = 0; i < lines.length; i++) {
    var match = lines[i].match(/^user\.(name|email) (.*)$/)
    if (match && match[2].length <= 254) result[match[1]] = match[2]
  }
  return result
}

function identityMatches(current, wanted) {
  return !!current && !!wanted && current.name === wanted.name && current.email === wanted.email
}

// One argv per git call, run in order; empty when the identity is unsafe.
function gitIdentityCommands(identity) {
  if (!identity || !isSafeName(identity.name) || !isSafeEmail(identity.email)) return []
  return [
    ["git", "config", "--global", "user.name", identity.name],
    ["git", "config", "--global", "user.email", identity.email]
  ]
}

// One line of gh's error output, short enough for the popup.
function shortError(text) {
  var lines = String(text || "").split(/\r?\n/).map(function(l) { return l.trim() }).filter(function(l) { return l !== "" })
  var line = lines.length ? lines[lines.length - 1] : ""
  return line.length > 160 ? line.slice(0, 157) + "…" : line
}
