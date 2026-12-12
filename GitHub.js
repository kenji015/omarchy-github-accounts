.pragma library

// Data for the full view, fetched with the GitHub CLI as the active account.
// Everything here comes from the network, so every field is bounded and
// checked before the view shows it or a command uses it.

var MAX_RESPONSE = 4 * 1024 * 1024
var MAX_COMMITS = 30
var MAX_REPO_COMMITS = 100
var MAX_REPOS = 500
var MAX_WEEKS = 54

var CALENDAR_QUERY = "query($login: String!) { user(login: $login) { contributionsCollection { contributionCalendar { totalContributions weeks { contributionDays { date contributionCount contributionLevel } } } } } }"

function isSafeLogin(value) {
  return typeof value === "string" && /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(value)
}

function isSafeHost(value) {
  return typeof value === "string" && value.length <= 253
    && /^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$/.test(value)
}

// owner/name as GitHub allows them; "." and ".." are not repository names.
function isSafeRepo(value) {
  if (typeof value !== "string") return false
  var match = value.match(/^([A-Za-z0-9][A-Za-z0-9_-]{0,63})\/([A-Za-z0-9._-]{1,100})$/)
  return !!match && match[2] !== "." && match[2] !== ".."
}

// Only https links into the account's own host (or GitHub's avatar host) are
// opened or loaded.
function isSafeUrl(value, host, allowAvatars) {
  if (typeof value !== "string" || value.length > 2048 || /[\s"'<>\\]/.test(value)) return false
  var match = value.match(/^https:\/\/([^\/?#]+)(\/[^#]*)?$/)
  if (!match) return false
  var urlHost = match[1].toLowerCase()
  if (urlHost === String(host || "").toLowerCase()) return true
  if (allowAvatars && (urlHost === "avatars.githubusercontent.com" || /^avatars\d*\.githubusercontent\.com$/.test(urlHost))) return true
  return false
}

function text(value, max) {
  if (typeof value !== "string") return ""
  var clean = value.replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, "").trim()
  return clean.length > max ? clean.slice(0, max - 1) + "…" : clean
}

function count(value) {
  return typeof value === "number" && isFinite(value) && value >= 0 ? Math.floor(value) : 0
}

function isoDate(value) {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}(T[0-9:.]+(Z|[+-]\d{2}:?\d{2})?)?$/.test(value) ? value : ""
}

function parseJson(source) {
  var raw = String(source || "")
  if (raw === "" || raw.length > MAX_RESPONSE) return null
  try { return JSON.parse(raw) } catch (e) { return null }
}

// ---- Commands -----------------------------------------------------------------
// argv lists, never shell strings. GH_HOST in the process environment picks the
// host, so a GitHub Enterprise account works the same way.

function profileCommand() {
  return ["gh", "api", "user"]
}

function calendarCommand(login) {
  if (!isSafeLogin(login)) return []
  return ["gh", "api", "graphql", "-f", "query=" + CALENDAR_QUERY, "-f", "login=" + login]
}

// Commit search covers the repositories the active account can read.
function commitsCommand(login) {
  if (!isSafeLogin(login)) return []
  return ["gh", "api", "-X", "GET", "search/commits",
          "-f", "q=author:" + login, "-f", "sort=author-date", "-f", "order=desc",
          "-f", "per_page=" + MAX_COMMITS]
}

function reposCommand(login) {
  if (!isSafeLogin(login)) return []
  return ["gh", "repo", "list", login, "--limit", String(MAX_REPOS), "--json",
          "name,nameWithOwner,description,visibility,pushedAt,primaryLanguage,stargazerCount,isFork,isArchived,url"]
}

// The latest commits on one repository's default branch.
function repoCommitsCommand(repo) {
  if (!isSafeRepo(repo)) return []
  return ["gh", "api", "-X", "GET", "repos/" + repo + "/commits", "-f", "per_page=" + MAX_REPO_COMMITS]
}

function cloneCommand(repo, target) {
  if (!isSafeRepo(repo) || typeof target !== "string" || target === "") return []
  return ["gh", "repo", "clone", repo, target]
}

// ---- Responses ----------------------------------------------------------------

function parseProfile(source, host) {
  var data = parseJson(source)
  if (!data || typeof data !== "object" || !isSafeLogin(data.login)) return null
  return {
    login: data.login,
    name: text(data.name, 100),
    bio: text(data.bio, 300),
    avatarUrl: isSafeUrl(data.avatar_url, host, true) ? data.avatar_url : "",
    htmlUrl: isSafeUrl(data.html_url, host, false) ? data.html_url : "",
    publicRepos: count(data.public_repos),
    privateRepos: count(data.total_private_repos),
    followers: count(data.followers),
    following: count(data.following)
  }
}

var LEVELS = { NONE: 0, FIRST_QUARTILE: 1, SECOND_QUARTILE: 2, THIRD_QUARTILE: 3, FOURTH_QUARTILE: 4 }

// { total, weeks: [[{ date, count, level 0..4 }]] }, oldest week first.
function parseCalendar(source) {
  var data = parseJson(source)
  var calendar = data && data.data && data.data.user && data.data.user.contributionsCollection
    && data.data.user.contributionsCollection.contributionCalendar
  if (!calendar || !Array.isArray(calendar.weeks)) return null
  var weeks = []
  var from = Math.max(0, calendar.weeks.length - MAX_WEEKS)
  for (var w = from; w < calendar.weeks.length; w++) {
    var days = calendar.weeks[w] && Array.isArray(calendar.weeks[w].contributionDays) ? calendar.weeks[w].contributionDays : []
    var week = []
    for (var d = 0; d < days.length && d < 7; d++) {
      var day = days[d] || {}
      var date = isoDate(day.date)
      if (date === "") continue
      week.push({
        date: date,
        count: count(day.contributionCount),
        level: Object.prototype.hasOwnProperty.call(LEVELS, day.contributionLevel) ? LEVELS[day.contributionLevel] : 0
      })
    }
    weeks.push(week)
  }
  return { total: count(calendar.totalContributions), weeks: weeks }
}

function parseCommits(source, host) {
  var data = parseJson(source)
  if (!data || !Array.isArray(data.items)) return null
  var commits = []
  for (var i = 0; i < data.items.length && commits.length < MAX_COMMITS; i++) {
    var item = data.items[i] || {}
    var repo = item.repository && item.repository.full_name
    var commit = item.commit || {}
    if (!isSafeRepo(repo)) continue
    var message = typeof commit.message === "string" ? commit.message.split(/\r?\n/)[0] : ""
    commits.push({
      repo: repo,
      message: text(message, 200),
      sha: typeof item.sha === "string" && /^[0-9a-f]{7,64}$/.test(item.sha) ? item.sha.slice(0, 7) : "",
      date: isoDate(commit.author && commit.author.date),
      url: isSafeUrl(item.html_url, host, false) ? item.html_url : ""
    })
  }
  return commits
}

// [{ message, author, sha, date, url }], newest first.
function parseRepoCommits(source, host) {
  var data = parseJson(source)
  if (!Array.isArray(data)) return null
  var commits = []
  for (var i = 0; i < data.length && commits.length < MAX_REPO_COMMITS; i++) {
    var item = data[i] || {}
    var commit = item.commit || {}
    var gitAuthor = commit.author || {}
    var message = typeof commit.message === "string" ? commit.message.split(/\r?\n/)[0] : ""
    commits.push({
      message: text(message, 200),
      author: item.author && isSafeLogin(item.author.login) ? item.author.login : text(gitAuthor.name, 60),
      sha: typeof item.sha === "string" && /^[0-9a-f]{7,64}$/.test(item.sha) ? item.sha.slice(0, 7) : "",
      date: isoDate(gitAuthor.date),
      url: isSafeUrl(item.html_url, host, false) ? item.html_url : ""
    })
  }
  return commits
}

// GitHub answers 409 for a repository without commits.
function isEmptyRepoError(source) {
  return /HTTP 409/.test(String(source || ""))
}

function parseRepos(source, host) {
  var data = parseJson(source)
  if (!Array.isArray(data)) return null
  var repos = []
  for (var i = 0; i < data.length && repos.length < MAX_REPOS; i++) {
    var repo = data[i] || {}
    if (!isSafeRepo(repo.nameWithOwner)) continue
    repos.push({
      name: repo.nameWithOwner.split("/")[1],
      nameWithOwner: repo.nameWithOwner,
      description: text(repo.description, 300),
      isPrivate: repo.visibility === "PRIVATE" || repo.visibility === "INTERNAL",
      pushedAt: isoDate(repo.pushedAt),
      language: text(repo.primaryLanguage && repo.primaryLanguage.name, 40),
      stars: count(repo.stargazerCount),
      isFork: repo.isFork === true,
      isArchived: repo.isArchived === true,
      url: isSafeUrl(repo.url, host, false) ? repo.url : ""
    })
  }
  return repos
}

function filterRepos(repos, query) {
  var needle = String(query || "").trim().toLowerCase()
  if (needle === "") return repos || []
  return (repos || []).filter(function(r) {
    return r.name.toLowerCase().indexOf(needle) >= 0 || r.description.toLowerCase().indexOf(needle) >= 0
      || r.language.toLowerCase().indexOf(needle) >= 0
  })
}

// ---- Cloning ------------------------------------------------------------------
// The folder is the user's to choose; it goes to gh as one argv entry, so
// spaces are fine. ~ is expanded here, and the result must be absolute.

function expandFolder(value, home) {
  var path = String(value || "").trim()
  if (path === "" || path.length > 1024 || /[\u0000-\u001f\u007f]/.test(path)) return ""
  if (path === "~" || path.indexOf("~/") === 0) {
    if (!home || home[0] !== "/") return ""
    path = home.replace(/\/+$/, "") + path.slice(1)
  }
  if (path[0] !== "/" || /(^|\/)\.\.(\/|$)/.test(path)) return ""
  return path.length > 1 ? path.replace(/\/+$/, "") : path
}

function cloneTarget(folder, home, repoName) {
  var base = expandFolder(folder, home)
  if (base === "" || typeof repoName !== "string" || !/^[A-Za-z0-9._-]{1,100}$/.test(repoName)
      || repoName === "." || repoName === "..") return ""
  return (base === "/" ? "" : base) + "/" + repoName
}

// The folder as the user typed it, with the home directory shown as ~.
function displayFolder(path, home) {
  var value = String(path || "")
  var base = String(home || "").replace(/\/+$/, "")
  if (base !== "" && (value === base || value.indexOf(base + "/") === 0)) return "~" + value.slice(base.length)
  return value
}

function statePath(env) {
  var xdg = String(env.XDG_STATE_HOME || "")
  var base = xdg !== "" ? xdg.replace(/\/+$/, "") : String(env.HOME || "") + "/.local/state"
  return base + "/omarchy/github-accounts.json"
}

// Remembered between sessions: only the last clone folder.
function parseState(source) {
  var data = parseJson(source)
  var folder = data && typeof data.lastCloneFolder === "string" ? data.lastCloneFolder : ""
  return { lastCloneFolder: folder.length <= 1024 && !/[\u0000-\u001f\u007f]/.test(folder) ? folder : "" }
}

function stateText(lastCloneFolder) {
  return JSON.stringify({ lastCloneFolder: String(lastCloneFolder || "") }, null, 2) + "\n"
}

function shortError(source) {
  var lines = String(source || "").split(/\r?\n/).map(function(l) { return l.trim() }).filter(function(l) { return l !== "" })
  var line = lines.length ? lines[lines.length - 1] : ""
  return line.length > 200 ? line.slice(0, 199) + "…" : line
}
