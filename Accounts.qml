import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// The accounts state the bar widget and the full view share: gh's accounts,
// the saved git identities, git's current identity and the SSH key in use,
// and switching between accounts. Each user of it keeps its own instance;
// they all read the same files, so they agree.
Item {
  id: root
  visible: false

  // Whether to keep re-reading gh's file in the background (see the Timer).
  property bool watching: true

  readonly property var env: ({
    GH_CONFIG_DIR: Quickshell.env("GH_CONFIG_DIR"),
    XDG_CONFIG_HOME: Quickshell.env("XDG_CONFIG_HOME"),
    HOME: Quickshell.env("HOME")
  })
  readonly property string xdgConfig: env.XDG_CONFIG_HOME ? String(env.XDG_CONFIG_HOME).replace(/\/+$/, "") : env.HOME + "/.config"

  // gh accounts
  property var accounts: []
  property string activeLogin: ""
  property string activeHost: ""

  // Git identities: the wanted ones from github-accounts.json, the current
  // one from git's global config.
  property var identities: ({})
  property bool identitiesInvalid: false
  property bool identitiesExist: false
  property bool editAfterSave: false
  property string gitName: ""
  property string gitEmail: ""
  property string gitSshCommand: ""
  readonly property var gitIdentity: ({ name: gitName, email: gitEmail, sshCommand: gitSshCommand })
  // The key ssh picks by itself when git has no core.sshCommand.
  property var sshCandidates: []
  property string defaultSshKey: ""
  property bool agentHasKeys: false
  readonly property var ssh: Model.sshStatus(gitIdentity, identities, activeLogin, defaultSshKey, agentHasKeys)
  property bool gitLoaded: false
  property var gitQueue: []

  property string switchingTo: ""
  property string errorText: ""

  readonly property bool signedIn: activeLogin !== ""
  readonly property bool busy: switchProcess.running || gitWriteProcess.running || switchingTo !== ""
  readonly property bool showHosts: Model.hostCount(accounts) > 1
  readonly property var wantedIdentity: Model.identityFor(identities, activeLogin)
  readonly property bool identityMismatch: signedIn && wantedIdentity !== null && gitLoaded
    && !Model.identityMatches(gitIdentity, wantedIdentity)

  function applyHosts(text) {
    var parsed = Model.parseHosts(text)
    accounts = parsed.accounts
    activeLogin = parsed.activeLogin
    activeHost = parsed.activeHost
  }

  function applyIdentities(text) {
    var parsed = Model.parseIdentities(text, root.env.HOME)
    identities = parsed.identities
    identitiesInvalid = parsed.error !== ""
  }

  // Local only: `ssh -G` resolves the config without connecting.
  function refreshSshDefault() {
    if (sshConfigProcess.running || keyFindProcess.running || agentProcess.running) return
    sshConfigProcess.command = ["ssh", "-G", Model.isSafeHost(activeHost) ? activeHost : "github.com"]
    sshConfigProcess.running = true
  }

  function refreshGit() {
    refreshSshDefault()
    if (gitReadProcess.running || gitWriteProcess.running) return
    gitReadProcess.running = true
  }

  function refresh() {
    hostsFile.reload()
    identitiesFile.reload()
    refreshGit()
  }

  // Clicking another account switches gh, then sets its git identity.
  // Clicking the active account only puts its git identity back.
  function switchTo(account) {
    if (!account || busy) return
    errorText = ""
    if (account.active) {
      if (identityMismatch) {
        switchingTo = account.login
        applyIdentity(account.login)
      }
      return
    }
    var command = Model.switchCommand(account.host, account.login)
    if (command.length === 0) return
    switchingTo = account.login
    switchProcess.command = command
    switchProcess.running = true
  }

  function applyIdentity(login) {
    var commands = Model.gitIdentityCommands(Model.identityFor(identities, login), gitIdentity)
    if (commands.length === 0) { finish(); return }
    gitQueue = commands
    runNextGit()
  }

  function runNextGit() {
    if (gitQueue.length === 0) { finish(); return }
    gitWriteProcess.command = gitQueue[0]
    gitQueue = gitQueue.slice(1)
    gitWriteProcess.running = true
  }

  function finish() {
    gitQueue = []
    switchingTo = ""
    hostsFile.reload()
    // Called from a process's onExited, while it may still count as running.
    Qt.callLater(refreshGit)
  }

  function addAccount() {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "gh", "auth", "login"])
  }

  // The file is only ever created here, on the user's click, and only when
  // it doesn't exist yet: a starting point listing the signed-in accounts.
  function editIdentities() {
    if (identitiesExist) {
      openIdentities()
      return
    }
    editAfterSave = true
    identitiesFile.setText(Model.identitiesTemplate(accounts, activeLogin, gitIdentity))
  }

  function openIdentities() {
    Quickshell.execDetached(["omarchy-launch-editor", identitiesFile.path])
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // gh's own config: reading it is local and instant, where `gh auth status`
  // would ask GitHub over the network for every account.
  FileView {
    id: hostsFile
    path: Model.configPath(root.env)
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.applyHosts(text())
    onLoadFailed: root.applyHosts("")
  }

  FileView {
    id: identitiesFile
    path: Model.identitiesPath(root.env)
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    atomicWrites: true
    onLoaded: { root.identitiesExist = true; root.applyIdentities(text()) }
    onLoadFailed: { root.identitiesExist = false; root.applyIdentities("") }
    onSaved: {
      root.identitiesExist = true
      if (root.editAfterSave) { root.editAfterSave = false; root.openIdentities() }
    }
    onSaveFailed: root.editAfterSave = false
  }

  // git keeps its global config in one of these; watching both catches a
  // `git config --global` from a terminal without polling git.
  FileView {
    path: root.xdgConfig + "/git/config"
    watchChanges: true
    printErrors: false
    onFileChanged: root.refreshGit()
  }
  FileView {
    path: root.env.HOME + "/.gitconfig"
    watchChanges: true
    printErrors: false
    onFileChanged: root.refreshGit()
  }

  // gh may replace hosts.yml rather than write into it, which can drop the
  // file watch; a slow local re-read keeps the label honest after a switch
  // made in a terminal. It only reads a small file, never the network.
  Timer {
    interval: 30000
    repeat: true
    running: root.watching
    onTriggered: hostsFile.reload()
  }

  Component.onCompleted: refreshGit()

  Process {
    id: switchProcess
    running: false
    command: []
    stderr: StdioCollector { id: switchStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.errorText = Model.shortError(switchStderr.text) || strings.t("popup.switchFailedGeneric")
        root.finish()
      } else {
        root.applyIdentity(root.switchingTo)
      }
    }
  }

  Process {
    id: gitReadProcess
    running: false
    command: ["git", "config", "--global", "--get-regexp", "^(user\\.(name|email)|core\\.sshcommand)$"]
    stdout: StdioCollector { id: gitReadStdout; waitForEnd: true }
    // Exit 1 just means no identity is set.
    onExited: function(exitCode) {
      var parsed = Model.parseGitIdentity(exitCode === 0 ? gitReadStdout.text : "")
      root.gitName = parsed.name
      root.gitEmail = parsed.email
      root.gitSshCommand = parsed.sshCommand
      root.gitLoaded = true
    }
  }

  Process {
    id: sshConfigProcess
    running: false
    command: []
    stdout: StdioCollector { id: sshConfigStdout; waitForEnd: true }
    onExited: function(exitCode) {
      root.sshCandidates = exitCode === 0 ? Model.parseSshIdentityFiles(sshConfigStdout.text, root.env.HOME) : []
      var socket = exitCode === 0 ? Model.agentSocket(sshConfigStdout.text, Quickshell.env("SSH_AUTH_SOCK"), root.env.HOME) : ""
      if (socket === "") root.agentHasKeys = false
      else {
        agentProcess.environment = ({ SSH_AUTH_SOCK: socket })
        agentProcess.running = true
      }
      var command = Model.existingFilesCommand(root.sshCandidates)
      if (command.length === 0) { root.defaultSshKey = ""; return }
      keyFindProcess.command = command
      keyFindProcess.running = true
    }
  }

  // find prints the candidates that exist; missing ones only go to stderr.
  Process {
    id: keyFindProcess
    running: false
    command: []
    stdout: StdioCollector { id: keyFindStdout; waitForEnd: true }
    onExited: root.defaultSshKey = Model.firstExisting(root.sshCandidates, keyFindStdout.text)
  }

  // `ssh-add -l` exits 0 only when the agent holds at least one key; it lists
  // fingerprints, nothing secret, and the output isn't kept.
  Process {
    id: agentProcess
    running: false
    command: ["ssh-add", "-l"]
    onExited: function(exitCode) { root.agentHasKeys = exitCode === 0 }
  }

  Process {
    id: gitWriteProcess
    running: false
    command: []
    stderr: StdioCollector { id: gitWriteStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.errorText = Model.shortError(gitWriteStderr.text) || strings.t("popup.gitFailedGeneric")
        root.finish()
      } else {
        root.runNextGit()
      }
    }
  }
}
