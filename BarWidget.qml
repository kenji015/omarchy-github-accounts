import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "io.github.kenji015.github-accounts"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property string githubGlyph: "\u{F02A4}"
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
  property bool popupOpen: false

  readonly property bool signedIn: activeLogin !== ""
  readonly property bool busy: switchProcess.running || gitWriteProcess.running || switchingTo !== ""
  readonly property bool showHosts: Model.hostCount(accounts) > 1
  readonly property var wantedIdentity: Model.identityFor(identities, activeLogin)
  readonly property bool identityMismatch: signedIn && wantedIdentity !== null && gitLoaded
    && !Model.identityMatches(gitIdentity, wantedIdentity)

  function close() { popupOpen = false }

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
    close()
    root.bar.run("omarchy-launch-floating-terminal-with-presentation gh auth login")
  }

  // The file is only ever created here, on the user's click, and only when
  // it doesn't exist yet: a starting point listing the signed-in accounts.
  function editIdentities() {
    close()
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
    running: root.visible && !!root.bar && !root.bar.sessionLocked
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

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.signedIn && !(root.bar && root.bar.vertical) ? root.githubGlyph + "  " + root.activeLogin : root.githubGlyph
    active: root.identityMismatch
    dimmed: !root.signedIn || root.busy
    tooltipText: root.popupOpen ? ""
      : !root.signedIn ? strings.t("tooltip.none")
      : root.identityMismatch ? strings.t("tooltip.mismatch").arg(root.activeLogin)
      : strings.t("tooltip.active").arg(root.activeLogin).arg(root.activeHost)
    onTooltipHoveredChanged: if (tooltipHovered) root.refresh()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) {
        if (!root.popupOpen) root.refresh()
        root.popupOpen = !root.popupOpen
      }
    }
  }

  component Note: Text {
    width: parent ? parent.width : 0
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    color: Qt.darker(Commons.Color.popups.text, 1.4)
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Math.max(Style.space(260), addRow.contentWidth, editRow.contentWidth))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(6)

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: strings.t("popup.title")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
        elide: Text.ElideRight
      }

      Note {
        visible: root.accounts.length === 0
        text: strings.t("popup.none")
      }

      Column {
        id: accountList
        width: parent.width
        spacing: Style.space(2)

        Repeater {
          model: root.accounts

          Column {
            id: entry
            required property var modelData
            required property int index
            width: accountList.width

            readonly property bool firstOfHost: index === 0 || root.accounts[index - 1].host !== modelData.host

            Text {
              visible: root.showHosts && entry.firstOfHost
              width: parent.width
              topPadding: entry.index === 0 ? 0 : Style.space(6)
              bottomPadding: Style.space(2)
              textFormat: Text.PlainText
              text: entry.modelData.host
              color: Qt.darker(Commons.Color.popups.text, 1.5)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }

            PopupMenuRow {
              text: root.switchingTo === entry.modelData.login
                ? strings.t("popup.switching").arg(entry.modelData.login)
                : entry.modelData.login
              checked: entry.modelData.active
              onTriggered: root.switchTo(entry.modelData)
            }
          }
        }
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      Note {
        visible: root.gitLoaded
        text: root.gitEmail !== "" || root.gitName !== ""
          ? strings.t("popup.gitIdentity").arg(root.gitName).arg(root.gitEmail)
          : strings.t("popup.gitIdentityNone")
      }

      // The key git pushes with: the widget's own, ssh's default pick, or
      // a core.sshCommand of the user's, which is left alone.
      Note {
        visible: root.gitLoaded && root.ssh.kind !== "none"
        text: root.ssh.kind === "custom" ? strings.t("popup.sshCustom")
          : root.ssh.kind === "agent" ? strings.t("popup.sshAgent")
          : root.ssh.kind === "own"
            ? (root.ssh.owner !== "" ? strings.t("popup.sshKeyOwner").arg(Model.fileName(root.ssh.key)).arg(root.ssh.owner)
                                     : strings.t("popup.sshKey").arg(Model.fileName(root.ssh.key)))
            : (root.ssh.owner !== "" ? strings.t("popup.sshDefaultOwner").arg(Model.fileName(root.ssh.key)).arg(root.ssh.owner)
                                     : strings.t("popup.sshDefault").arg(Model.fileName(root.ssh.key)))
      }

      Note {
        visible: root.gitLoaded && root.ssh.wrongAccount
        color: Commons.Color.urgent
        text: strings.t("popup.sshWrongAccount").arg(root.activeLogin).arg(root.ssh.owner)
      }

      Note {
        visible: root.wantedIdentity !== null && root.wantedIdentity.sshKeyInvalid
        color: Commons.Color.urgent
        text: strings.t("popup.sshKeyInvalid").arg(root.activeLogin)
      }

      Note {
        visible: root.identityMismatch
        color: Commons.Color.urgent
        text: strings.t("popup.mismatch").arg(root.activeLogin)
      }

      Note {
        visible: root.signedIn && root.wantedIdentity === null && !root.identitiesInvalid
        text: strings.t("popup.noIdentity").arg(root.activeLogin)
      }

      Note {
        visible: root.identitiesInvalid
        color: Commons.Color.urgent
        text: strings.t("popup.identitiesInvalid")
      }

      Note {
        visible: root.errorText !== ""
        color: Commons.Color.urgent
        text: strings.t("popup.switchFailed").arg(root.errorText)
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      PopupMenuRow {
        id: addRow
        text: strings.t("popup.add")
        onTriggered: root.addAccount()
      }

      PopupMenuRow {
        id: editRow
        text: strings.t("popup.editIdentities")
        onTriggered: root.editIdentities()
      }

      Note {
        color: Qt.darker(Commons.Color.popups.text, 1.6)
        font.pixelSize: Style.font.caption
        text: strings.t("popup.hint")
      }
    }
  }
}
