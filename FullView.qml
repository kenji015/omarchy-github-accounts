import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "GitHub.js" as GitHub
import "Model.js" as Model

// The full view: the active account's profile, its contribution calendar and
// recent commits, and its repositories with cloning. Summoned from the bar
// widget's card; Esc or a click outside the card closes it.
//
// It fetches from GitHub through `gh` as the active account, only while open:
// on opening, on switching accounts, and on Refresh. Responses are bounded and
// checked in GitHub.js; every text is drawn as plain text.
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  readonly property string pluginId: (manifest && manifest.id) || "io.github.kenji015.github-accounts"
  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string host: Model.isSafeHost(acc.activeHost) ? acc.activeHost : "github.com"
  readonly property var ghEnvironment: ({ GH_HOST: root.host })

  // Fetched data, null until loaded; *Error holds a short message.
  property var profile: null
  property var calendar: null
  property var commits: null
  property var repos: null
  property string profileError: ""
  property string calendarError: ""
  property string commitsError: ""
  property string reposError: ""
  readonly property bool loading: profileProcess.running || calendarProcess.running || commitsProcess.running || reposProcess.running

  // Cloning: the repo whose folder field is open, the folder typed, and the
  // last result per repo ({ ok, text, path }).
  property string cloneRepo: ""
  property string cloneFolder: ""
  property string lastCloneFolder: ""
  property string cloningRepo: ""
  property var cloneResults: ({})
  property string repoQuery: ""

  // Below the activity: "commits" or "repos", and in the latter the repo whose
  // own commits are open (null for the list).
  property string tab: "commits"
  property var openRepo: null
  property var repoCommits: null
  property string repoCommitsError: ""

  readonly property var shownRepos: repos ? GitHub.filterRepos(repos, repoQuery) : []

  // Colors: the menu surface, as the shell's other overlays use.
  readonly property color background: Commons.Color.menu.background
  readonly property color foreground: Commons.Color.menu.text
  readonly property color dim: Qt.darker(foreground, 1.5)
  readonly property color accent: Commons.Color.accent
  readonly property var borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))

  function open(payloadJson) {
    opened = true
    acc.refresh()
    load()
    Qt.callLater(function() { if (root.opened) keyCatcher.forceActiveFocus() })
  }

  function close() {
    opened = false
    cloneRepo = ""
    repoQuery = ""
    openRepo = null
  }

  function dismiss() {
    if (shell && typeof shell.hide === "function") shell.hide(pluginId)
    else close()
  }

  // Each request remembers the login it was made for; an answer for an
  // account that is no longer active is dropped.
  function start(process, command, login) {
    if (command.length === 0) return
    if (process.running) process.running = false
    process.forLogin = login
    process.command = command
    process.environment = root.ghEnvironment
    process.running = true
  }

  function load() {
    var login = acc.activeLogin
    profile = null; calendar = null; commits = null; repos = null
    profileError = ""; calendarError = ""; commitsError = ""; reposError = ""
    cloneRepo = ""
    openRepo = null; repoCommits = null; repoCommitsError = ""
    if (!opened || login === "") return
    start(profileProcess, GitHub.profileCommand(), login)
    start(calendarProcess, GitHub.calendarCommand(login), login)
    start(commitsProcess, GitHub.commitsCommand(login), login)
    start(reposProcess, GitHub.reposCommand(login), login)
  }

  function failure(stderrText) {
    return GitHub.shortError(stderrText) || strings.t("full.loadFailed")
  }

  function openUrl(url) {
    if (GitHub.isSafeUrl(url, root.host, false)) Quickshell.execDetached(["xdg-open", url])
  }

  function formatDate(iso) {
    if (!iso) return ""
    // A bare calendar day is a local date, not midnight UTC.
    var day = String(iso).match(/^(\d{4})-(\d{2})-(\d{2})$/)
    var date = day ? new Date(Number(day[1]), Number(day[2]) - 1, Number(day[3])) : new Date(iso)
    return isNaN(date.getTime()) ? "" : date.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
  }

  function toggleClone(repo) {
    if (cloningRepo !== "") return
    if (cloneRepo === repo.nameWithOwner) { cloneRepo = ""; return }
    cloneRepo = repo.nameWithOwner
    cloneFolder = lastCloneFolder
  }

  function cloneNow(repo) {
    if (cloningRepo !== "") return
    var target = GitHub.cloneTarget(cloneFolder, home, repo.name)
    if (target === "") {
      setCloneResult(repo.nameWithOwner, false, strings.t("full.cloneBadFolder"), "")
      return
    }
    var command = GitHub.cloneCommand(repo.nameWithOwner, target)
    if (command.length === 0) return
    lastCloneFolder = cloneFolder.trim()
    stateFile.setText(GitHub.stateText(lastCloneFolder))
    setCloneResult(repo.nameWithOwner, null, "", target)
    cloningRepo = repo.nameWithOwner
    cloneProcess.target = target
    cloneProcess.command = command
    cloneProcess.environment = root.ghEnvironment
    cloneProcess.running = true
  }

  function setCloneResult(repo, ok, message, path) {
    var next = ({})
    for (var k in cloneResults) next[k] = cloneResults[k]
    next[repo] = { ok: ok, text: message, path: path }
    cloneResults = next
  }

  function showTab(name) {
    tab = name
    openRepo = null
    body.contentY = 0
  }

  // Opens a repository's own commit list, fetched each time it is opened.
  function showRepo(repo) {
    openRepo = repo
    repoCommits = null
    repoCommitsError = ""
    body.contentY = 0
    repoCommitsProcess.forRepo = repo.nameWithOwner
    start(repoCommitsProcess, GitHub.repoCommitsCommand(repo.nameWithOwner), acc.activeLogin)
  }

  function closeRepo() {
    openRepo = null
    if (repoCommitsProcess.running) repoCommitsProcess.running = false
    body.contentY = 0
  }

  // The account's own repos go without the owner.
  function shortRepo(nameWithOwner) {
    return nameWithOwner.indexOf(acc.activeLogin + "/") === 0 ? nameWithOwner.slice(acc.activeLogin.length + 1) : nameWithOwner
  }

  function accountValue(account) { return account.host + "/" + account.login }


  Accounts {
    id: acc
    watching: root.opened
    onActiveLoginChanged: if (root.opened) root.load()
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  FileView {
    id: stateFile
    path: GitHub.statePath({ XDG_STATE_HOME: Quickshell.env("XDG_STATE_HOME"), HOME: root.home })
    printErrors: false
    atomicWrites: true
    onLoaded: root.lastCloneFolder = GitHub.parseState(text()).lastCloneFolder
  }

  component Fetch: Process {
    property string forLogin: ""
    property alias out: outCollector.text
    property alias err: errCollector.text
    running: false
    stdout: StdioCollector { id: outCollector; waitForEnd: true }
    stderr: StdioCollector { id: errCollector; waitForEnd: true }
  }

  Fetch {
    id: profileProcess
    onExited: function(exitCode) {
      if (forLogin !== acc.activeLogin) return
      var parsed = exitCode === 0 ? GitHub.parseProfile(out, root.host) : null
      if (parsed) root.profile = parsed
      else root.profileError = root.failure(err)
    }
  }

  Fetch {
    id: calendarProcess
    onExited: function(exitCode) {
      if (forLogin !== acc.activeLogin) return
      var parsed = exitCode === 0 ? GitHub.parseCalendar(out) : null
      if (parsed) root.calendar = parsed
      else root.calendarError = root.failure(err)
    }
  }

  Fetch {
    id: commitsProcess
    onExited: function(exitCode) {
      if (forLogin !== acc.activeLogin) return
      var parsed = exitCode === 0 ? GitHub.parseCommits(out, root.host) : null
      if (parsed) root.commits = parsed
      else root.commitsError = root.failure(err)
    }
  }

  Fetch {
    id: reposProcess
    onExited: function(exitCode) {
      if (forLogin !== acc.activeLogin) return
      var parsed = exitCode === 0 ? GitHub.parseRepos(out, root.host) : null
      if (parsed) root.repos = parsed
      else root.reposError = root.failure(err)
    }
  }

  Fetch {
    id: repoCommitsProcess
    property string forRepo: ""
    onExited: function(exitCode) {
      if (forLogin !== acc.activeLogin || !root.openRepo || forRepo !== root.openRepo.nameWithOwner) return
      var parsed = exitCode === 0 ? GitHub.parseRepoCommits(out, root.host) : null
      if (parsed) root.repoCommits = parsed
      else if (GitHub.isEmptyRepoError(err)) root.repoCommits = []
      else root.repoCommitsError = root.failure(err)
    }
  }

  Fetch {
    id: cloneProcess
    property string target: ""
    onExited: function(exitCode) {
      var repo = root.cloningRepo
      root.cloningRepo = ""
      if (exitCode === 0) {
        root.setCloneResult(repo, true, strings.t("full.cloned").arg(GitHub.displayFolder(target, root.home)), target)
        Quickshell.execDetached(["omarchy-notification-send", "-g", "\u{F02A4}",
          strings.t("full.clonedTitle"), GitHub.displayFolder(target, root.home)])
      } else {
        root.setCloneResult(repo, false, root.failure(err), target)
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component SectionTitle: Label {
    font.pixelSize: Style.font.subtitle
    font.bold: true
    Layout.fillWidth: true
    Layout.topMargin: Style.space(14)
  }

  component Status: Label {
    color: root.dim
    font.pixelSize: Style.font.bodySmall
    wrapMode: Text.Wrap
    Layout.fillWidth: true
  }

  component IconButton: Button {
    foreground: root.foreground
    horizontalPadding: Style.spacing.controlPaddingX
    verticalPadding: Style.spacing.controlPaddingY
  }

  // One commit: a dim lead (repository or author), the message, sha and date.
  // A click opens it on GitHub.
  component CommitRow: Rectangle {
    id: commitRow
    property var commit: ({})
    property string lead: ""
    Layout.fillWidth: true
    Layout.preferredHeight: Style.spacing.popupRowHeight
    radius: Style.cornerRadius
    color: commitMouse.containsMouse && commit.url ? Style.hoverFill : "transparent"

    RowLayout {
      anchors.fill: parent
      anchors.leftMargin: Style.space(8)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(10)

      Label {
        Layout.preferredWidth: Style.space(170)
        text: commitRow.lead
        color: root.dim
        font.pixelSize: Style.font.bodySmall
      }
      Label {
        Layout.fillWidth: true
        text: commitRow.commit.message || ""
      }
      Label {
        text: commitRow.commit.sha || ""
        color: root.dim
        font.pixelSize: Style.font.caption
      }
      Label {
        text: root.formatDate(commitRow.commit.date)
        color: root.dim
        font.pixelSize: Style.font.bodySmall
      }
    }

    MouseArea {
      id: commitMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: commitRow.commit.url ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: root.openUrl(commitRow.commit.url)
    }
  }

  // An entry of the sidebar beside the lists.
  component TabRow: Rectangle {
    id: tabRow
    property string icon: ""
    property string label: ""
    property string countText: ""
    property bool selected: false
    signal activated()
    Layout.fillWidth: true
    Layout.preferredHeight: Style.spacing.popupRowHeight
    radius: Style.cornerRadius
    color: selected ? Style.selectedFillFor(root.foreground, root.accent)
      : tabMouse.containsMouse ? Style.hoverFill : "transparent"

    RowLayout {
      anchors.fill: parent
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(8)
      Label { text: tabRow.icon; color: tabRow.selected ? root.accent : root.foreground }
      Label { Layout.fillWidth: true; text: tabRow.label; font.bold: tabRow.selected }
      Label { text: tabRow.countText; color: root.dim; font.pixelSize: Style.font.bodySmall }
    }

    MouseArea {
      id: tabMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: tabRow.activated()
    }
  }

  // A repository's name with its badges, description and details.
  component RepoSummary: ColumnLayout {
    id: summary
    property var repo: ({})
    property bool large: false
    spacing: Style.space(2)

    RowLayout {
      spacing: Style.space(6)
      Label {
        text: summary.repo.name || ""
        font.bold: true
        font.pixelSize: summary.large ? Style.font.subtitle : Style.font.body
        Layout.maximumWidth: Style.space(420)
      }
      Label {
        visible: !!summary.repo.isPrivate
        text: "\u{F0341} " + strings.t("full.private")
        color: root.dim
        font.pixelSize: Style.font.caption
      }
      Label {
        visible: !!summary.repo.isFork
        text: "\u{F04C1} " + strings.t("full.fork")
        color: root.dim
        font.pixelSize: Style.font.caption
      }
      Label {
        visible: !!summary.repo.isArchived
        text: "\u{F120E} " + strings.t("full.archived")
        color: root.dim
        font.pixelSize: Style.font.caption
      }
    }

    Label {
      Layout.fillWidth: true
      visible: text !== ""
      text: summary.repo.description || ""
      color: root.dim
      font.pixelSize: Style.font.bodySmall
      wrapMode: summary.large ? Text.Wrap : Text.NoWrap
    }

    Label {
      Layout.fillWidth: true
      text: [
        summary.repo.language || "",
        summary.repo.stars > 0 ? "\u{F04D2} " + Commons.I18n.formatNumber(summary.repo.stars) : "",
        summary.repo.pushedAt ? strings.t("full.updated").arg(root.formatDate(summary.repo.pushedAt)) : ""
      ].filter(function(part) { return part !== "" }).join("   ·   ")
      color: root.dim
      font.pixelSize: Style.font.caption
    }
  }

  // The Clone button for one repository.
  component CloneButton: IconButton {
    property var repo: ({})
    iconText: "\u{F01DA}"
    text: root.cloningRepo === repo.nameWithOwner ? strings.t("full.cloning") : strings.t("full.clone")
    enabled: root.cloningRepo === ""
    selected: root.cloneRepo === repo.nameWithOwner
    onClicked: root.toggleClone(repo)
  }

  // The folder field and the result line of cloning one repository.
  component CloneControls: ColumnLayout {
    id: cloneControls
    property var repo: ({})
    readonly property bool cloneOpen: !!repo.nameWithOwner && root.cloneRepo === repo.nameWithOwner
    readonly property var result: (repo.nameWithOwner && root.cloneResults[repo.nameWithOwner]) || null
    Layout.fillWidth: true
    spacing: Style.space(4)
    visible: cloneOpen || (result !== null && result.ok !== null)

    RowLayout {
      visible: cloneControls.cloneOpen
      Layout.fillWidth: true
      Layout.leftMargin: Style.space(10)
      spacing: Style.space(8)

      Label {
        text: strings.t("full.cloneInto")
        color: root.dim
        font.pixelSize: Style.font.bodySmall
      }

      TextField {
        Layout.fillWidth: true
        foreground: root.foreground
        placeholderText: strings.t("full.folderPlaceholder")
        text: root.cloneFolder
        onTextChanged: if (cloneControls.cloneOpen) root.cloneFolder = text
        onAccepted: root.cloneNow(cloneControls.repo)
        onVisibleChanged: if (visible) forceActiveFocus()
      }

      Label {
        Layout.maximumWidth: Style.space(260)
        text: {
          var target = GitHub.cloneTarget(root.cloneFolder, root.home, cloneControls.repo.name)
          return target !== "" ? "→ " + GitHub.displayFolder(target, root.home) : ""
        }
        color: root.dim
        font.pixelSize: Style.font.caption
      }

      IconButton {
        text: strings.t("full.cloneHere")
        enabled: root.cloningRepo === "" && GitHub.cloneTarget(root.cloneFolder, root.home, cloneControls.repo.name) !== ""
        onClicked: root.cloneNow(cloneControls.repo)
      }
    }

    RowLayout {
      visible: cloneControls.result !== null && cloneControls.result.ok !== null
      Layout.fillWidth: true
      Layout.leftMargin: Style.space(10)
      spacing: Style.space(8)

      Status {
        text: cloneControls.result ? cloneControls.result.text : ""
        color: cloneControls.result && cloneControls.result.ok === false ? Commons.Color.urgent : root.dim
      }

      IconButton {
        visible: !!cloneControls.result && cloneControls.result.ok === true
        iconText: "\u{F0DCF}"
        text: strings.t("full.openFolder")
        onClicked: Quickshell.execDetached(["xdg-open", cloneControls.result.path])
      }
    }
  }

  OverlayWindow {
    id: window
    shown: root.opened
    WlrLayershell.namespace: "omarchy-github-accounts"

    Rectangle {
      anchors.fill: parent
      color: Commons.Color.menu.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      anchors.centerIn: parent
      width: Math.min(parent.width - Style.space(48), Style.space(980))
      height: Math.min(parent.height - Style.space(48), Style.space(860))
      radius: Style.cornerRadius
      color: root.background
      borderSpec: root.borderSpec
      padding: Style.space(20)

      // Clicks on the card stay on the card.
      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyCatcher
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        focus: true
        Keys.onEscapePressed: {
          if (accountPicker.popupOpen) accountPicker.close()
          else if (root.openRepo) root.closeRepo()
          else root.dismiss()
        }

        ColumnLayout {
          anchors.fill: parent
          spacing: Style.space(12)

          // ---- Header: account, profile, actions ----------------------------
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(14)

            BorderSurface {
              Layout.preferredWidth: Style.space(64)
              Layout.preferredHeight: Style.space(64)
              Layout.alignment: Qt.AlignTop
              radius: Style.cornerRadius
              color: Style.normalFillFor(root.foreground, root.accent)
              borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

              SizedImage {
                id: avatar
                anchors.fill: parent
                anchors.margins: Style.space(2)
                crop: true
                url: root.opened && root.profile && root.profile.avatarUrl ? root.profile.avatarUrl : ""
                visible: String(url) !== ""
              }

              Label {
                anchors.centerIn: parent
                visible: avatar.status !== Image.Ready
                text: "\u{F02A4}"
                font.pixelSize: Style.font.displayLarge
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              Layout.alignment: Qt.AlignTop
              spacing: Style.space(6)

              RowLayout {
                spacing: Style.space(6)

                Dropdown {
                  id: accountPicker
                  Layout.preferredWidth: Style.space(240)
                  showLabel: false
                  enabled: !acc.busy && acc.accounts.length > 0
                  options: acc.accounts.map(function(a) {
                    return { value: root.accountValue(a), label: acc.showHosts ? a.login + "  ·  " + a.host : a.login }
                  })
                  value: acc.signedIn ? acc.activeHost + "/" + acc.activeLogin : ""
                  onChanged: function(value) {
                    for (var i = 0; i < acc.accounts.length; i++) {
                      if (root.accountValue(acc.accounts[i]) === value) { acc.switchTo(acc.accounts[i]); return }
                    }
                  }
                }

                IconButton {
                  iconText: "\u{F0415}"
                  tooltipText: strings.t("full.addAccount")
                  onClicked: acc.addAccount()
                }

                Label {
                  visible: acc.busy
                  text: strings.t("popup.switching").arg(acc.switchingTo)
                  color: root.dim
                  font.pixelSize: Style.font.bodySmall
                }
              }

              Label {
                Layout.fillWidth: true
                visible: text !== ""
                text: root.profile ? root.profile.name : ""
                font.pixelSize: Style.font.subtitle
                font.bold: true
              }

              Label {
                Layout.fillWidth: true
                visible: text !== ""
                text: root.profile ? root.profile.bio : ""
                color: root.dim
                wrapMode: Text.Wrap
                maximumLineCount: 2
              }

              Label {
                Layout.fillWidth: true
                visible: root.profile !== null
                text: root.profile
                  ? strings.t("full.stats")
                      .arg(Commons.I18n.formatNumber(root.profile.publicRepos + root.profile.privateRepos))
                      .arg(Commons.I18n.formatNumber(root.profile.followers))
                      .arg(Commons.I18n.formatNumber(root.profile.following))
                  : ""
                color: root.dim
                font.pixelSize: Style.font.bodySmall
              }

              Status { visible: root.profileError !== ""; text: root.profileError; color: Commons.Color.urgent }
              Status { visible: !acc.signedIn; text: strings.t("tooltip.none") }
            }

            RowLayout {
              Layout.alignment: Qt.AlignTop
              spacing: Style.space(6)

              IconButton {
                iconText: "\u{F03CC}"
                text: strings.t("full.openOnGitHub")
                enabled: !!root.profile && root.profile.htmlUrl !== ""
                onClicked: root.openUrl(root.profile.htmlUrl)
              }
              IconButton {
                iconText: "\u{F0450}"
                tooltipText: strings.t("full.refresh")
                enabled: !root.loading && acc.signedIn
                onClicked: root.load()
              }
              IconButton {
                iconText: "\u{F0156}"
                tooltipText: strings.t("full.close")
                onClicked: root.dismiss()
              }
            }
          }

          PanelSeparator { Layout.fillWidth: true; foreground: root.foreground }

          // ---- Activity calendar (stays in place) -------------------------
          SectionTitle {
            Layout.topMargin: 0
            text: root.calendar
              ? strings.tn("full.activity", root.calendar.total).arg(Commons.I18n.formatNumber(root.calendar.total))
              : strings.t("full.activityTitle")
          }

          Status {
            visible: root.calendar === null
            text: root.calendarError !== "" ? root.calendarError : strings.t("full.loading")
          }

          Item {
            id: heatmap
            visible: root.calendar !== null
            Layout.fillWidth: true
            property var hoveredDay: null
            readonly property int weeks: root.calendar ? root.calendar.weeks.length : 0
            readonly property real gap: Style.space(3)
            readonly property real cell: weeks > 0 ? Math.max(4, Math.min(Style.space(14), Math.floor((width - (weeks - 1) * gap) / weeks))) : 0
            Layout.preferredHeight: cell * 7 + gap * 6

            Row {
              spacing: heatmap.gap
              Repeater {
                model: root.calendar ? root.calendar.weeks : []
                Column {
                  required property var modelData
                  spacing: heatmap.gap
                  Repeater {
                    model: parent.modelData
                    Rectangle {
                      required property var modelData
                      width: heatmap.cell
                      height: heatmap.cell
                      radius: Math.max(1, heatmap.cell / 5)
                      color: modelData.level === 0
                        ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08)
                        : Qt.rgba(root.accent.r, root.accent.g, root.accent.b, [0, 0.3, 0.5, 0.75, 1][modelData.level])

                      // One shared line under the grid names the hovered
                      // day, rather than a tooltip per cell.
                      MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: heatmap.hoveredDay = parent.modelData
                        onExited: if (heatmap.hoveredDay === parent.modelData) heatmap.hoveredDay = null
                      }
                    }
                  }
                }
              }
            }
          }

          Status {
            visible: root.calendar !== null
            text: heatmap.hoveredDay
              ? strings.tn("full.dayContributions", heatmap.hoveredDay.count)
                  .arg(Commons.I18n.formatNumber(heatmap.hoveredDay.count))
                  .arg(root.formatDate(heatmap.hoveredDay.date))
              : strings.t("full.hoverDay")
          }

          PanelSeparator { Layout.fillWidth: true; foreground: root.foreground }

          // ---- Sidebar and the list it picks ------------------------------
          RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Style.space(12)

            ColumnLayout {
              Layout.preferredWidth: Style.space(190)
              Layout.maximumWidth: Style.space(190)
              Layout.fillWidth: false
              Layout.fillHeight: true
              spacing: Style.space(4)

              TabRow {
                icon: "\u{F0718}"
                label: strings.t("full.commitsTitle")
                countText: root.commits ? Commons.I18n.formatNumber(root.commits.length) : ""
                selected: root.tab === "commits"
                onActivated: root.showTab("commits")
              }

              TabRow {
                icon: "\u{F0645}"
                label: strings.t("full.reposTitle")
                countText: root.repos ? Commons.I18n.formatNumber(root.repos.length) : ""
                selected: root.tab === "repos"
                onActivated: root.showTab("repos")
              }

              Item { Layout.fillHeight: true }
            }

            Rectangle {
              Layout.preferredWidth: 1
              Layout.fillHeight: true
              color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)
            }

            Flickable {
              id: body
              Layout.fillWidth: true
              Layout.fillHeight: true
              clip: true
              contentWidth: width
              contentHeight: content.implicitHeight
              boundsBehavior: Flickable.StopAtBounds

              ColumnLayout {
                id: content
                width: body.width
                spacing: Style.space(8)

                // ---- Recent commits across the account ----
                ColumnLayout {
                  visible: root.tab === "commits"
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  Status {
                    visible: root.commits === null || root.commits.length === 0
                    text: root.commitsError !== "" ? root.commitsError
                      : root.commits === null ? strings.t("full.loading")
                      : strings.t("full.noCommits")
                  }

                  Repeater {
                    model: root.commits || []
                    CommitRow {
                      required property var modelData
                      commit: modelData
                      lead: root.shortRepo(modelData.repo)
                    }
                  }
                }

                // ---- Repository list ----
                ColumnLayout {
                  visible: root.tab === "repos" && root.openRepo === null
                  Layout.fillWidth: true
                  spacing: Style.space(8)

                  TextField {
                    Layout.fillWidth: true
                    visible: root.repos !== null && root.repos.length > 0
                    foreground: root.foreground
                    placeholderText: strings.t("full.filterRepos")
                    text: root.repoQuery
                    onTextChanged: root.repoQuery = text
                  }

                  Status {
                    visible: root.repos === null || root.shownRepos.length === 0
                    text: root.reposError !== "" ? root.reposError
                      : root.repos === null ? strings.t("full.loading")
                      : root.repos.length === 0 ? strings.t("full.noRepos")
                      : strings.t("full.noMatch")
                  }

                  Repeater {
                    model: root.shownRepos

                    ColumnLayout {
                      id: repoEntry
                      required property var modelData
                      Layout.fillWidth: true
                      spacing: Style.space(4)

                      BorderSurface {
                        Layout.fillWidth: true
                        Layout.preferredHeight: repoRow.implicitHeight + Style.space(16)
                        radius: Style.cornerRadius
                        color: root.cloneRepo === repoEntry.modelData.nameWithOwner ? Style.selectedFillFor(root.foreground, root.accent)
                          : repoMouse.containsMouse ? Style.hoverFill : "transparent"
                        borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                        // A click on the row opens the repository's commits;
                        // the Clone button sits above it.
                        MouseArea {
                          id: repoMouse
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.showRepo(repoEntry.modelData)
                        }

                        RowLayout {
                          id: repoRow
                          anchors.left: parent.left
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          anchors.leftMargin: Style.space(10)
                          anchors.rightMargin: Style.space(8)
                          spacing: Style.space(10)

                          RepoSummary {
                            Layout.fillWidth: true
                            repo: repoEntry.modelData
                          }

                          CloneButton { repo: repoEntry.modelData }
                        }
                      }

                      CloneControls { repo: repoEntry.modelData }
                    }
                  }
                }

                // ---- One repository's commits ----
                ColumnLayout {
                  visible: root.tab === "repos" && root.openRepo !== null
                  Layout.fillWidth: true
                  spacing: Style.space(8)

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(8)

                    IconButton {
                      iconText: "\u{F004D}"
                      text: strings.t("full.back")
                      onClicked: root.closeRepo()
                    }

                    Item { Layout.fillWidth: true }

                    IconButton {
                      iconText: "\u{F03CC}"
                      text: strings.t("full.openOnGitHub")
                      enabled: !!root.openRepo && root.openRepo.url !== ""
                      onClicked: root.openUrl(root.openRepo.url)
                    }

                    CloneButton { repo: root.openRepo || ({}) }
                  }

                  RepoSummary {
                    Layout.fillWidth: true
                    Layout.leftMargin: Style.space(8)
                    repo: root.openRepo || ({})
                    large: true
                  }

                  CloneControls { repo: root.openRepo || ({}) }

                  SectionTitle {
                    Layout.topMargin: Style.space(6)
                    Layout.leftMargin: Style.space(8)
                    text: root.repoCommits && root.repoCommits.length > 0
                      ? strings.tn("full.repoCommits", root.repoCommits.length).arg(Commons.I18n.formatNumber(root.repoCommits.length))
                      : strings.t("full.commitsTitle")
                  }

                  Status {
                    Layout.leftMargin: Style.space(8)
                    visible: root.repoCommits === null || root.repoCommits.length === 0
                    text: root.repoCommitsError !== "" ? root.repoCommitsError
                      : root.repoCommits === null ? strings.t("full.loading")
                      : strings.t("full.noRepoCommits")
                  }

                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(4)
                    Repeater {
                      model: root.repoCommits || []
                      CommitRow {
                        required property var modelData
                        commit: modelData
                        lead: modelData.author
                      }
                    }
                  }
                }

                Item { Layout.preferredHeight: Style.space(8) }
              }
            }
          }
        }
      }
    }
  }
}
