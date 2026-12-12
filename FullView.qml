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
  property bool allCommits: false
  readonly property int commitPreview: 10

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
    allCommits = false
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

          // ---- Scrolling body ----------------------------------------------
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

              // ---- Activity calendar ----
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

              // ---- Recent commits ----
              SectionTitle { text: strings.t("full.commitsTitle") }

              Status {
                visible: root.commits === null || root.commits.length === 0
                text: root.commitsError !== "" ? root.commitsError
                  : root.commits === null ? strings.t("full.loading")
                  : strings.t("full.noCommits")
              }

              Repeater {
                model: root.commits ? (root.allCommits ? root.commits : root.commits.slice(0, root.commitPreview)) : []

                Rectangle {
                  id: commitRow
                  required property var modelData
                  Layout.fillWidth: true
                  Layout.preferredHeight: Style.spacing.popupRowHeight
                  radius: Style.cornerRadius
                  color: commitMouse.containsMouse && modelData.url !== "" ? Style.hoverFill : "transparent"

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(8)
                    anchors.rightMargin: Style.space(8)
                    spacing: Style.space(10)

                    Label {
                      Layout.preferredWidth: Style.space(200)
                      // The account's own repos go without the owner.
                      text: commitRow.modelData.repo.indexOf(acc.activeLogin + "/") === 0
                        ? commitRow.modelData.repo.slice(acc.activeLogin.length + 1) : commitRow.modelData.repo
                      color: root.dim
                      font.pixelSize: Style.font.bodySmall
                    }
                    Label {
                      Layout.fillWidth: true
                      text: commitRow.modelData.message
                    }
                    Label {
                      text: commitRow.modelData.sha
                      color: root.dim
                      font.pixelSize: Style.font.caption
                    }
                    Label {
                      text: root.formatDate(commitRow.modelData.date)
                      color: root.dim
                      font.pixelSize: Style.font.bodySmall
                    }
                  }

                  MouseArea {
                    id: commitMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: commitRow.modelData.url !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.openUrl(commitRow.modelData.url)
                  }
                }
              }

              IconButton {
                visible: !!root.commits && root.commits.length > root.commitPreview
                text: root.allCommits ? strings.t("full.fewerCommits")
                  : strings.t("full.moreCommits").arg(Commons.I18n.formatNumber(root.commits ? root.commits.length : 0))
                onClicked: root.allCommits = !root.allCommits
              }

              // ---- Repositories ----
              RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: Style.space(14)
                spacing: Style.space(10)

                SectionTitle {
                  Layout.topMargin: 0
                  text: root.repos
                    ? strings.t("full.reposTitleCount").arg(Commons.I18n.formatNumber(root.repos.length))
                    : strings.t("full.reposTitle")
                }

                TextField {
                  Layout.preferredWidth: Style.space(240)
                  visible: root.repos !== null && root.repos.length > 0
                  foreground: root.foreground
                  placeholderText: strings.t("full.filterRepos")
                  text: root.repoQuery
                  onTextChanged: root.repoQuery = text
                }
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
                  readonly property bool cloneOpen: root.cloneRepo === modelData.nameWithOwner
                  readonly property var result: root.cloneResults[modelData.nameWithOwner] || null
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  BorderSurface {
                    Layout.fillWidth: true
                    Layout.preferredHeight: repoRow.implicitHeight + Style.space(16)
                    radius: Style.cornerRadius
                    color: repoEntry.cloneOpen ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"
                    borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                    RowLayout {
                      id: repoRow
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.leftMargin: Style.space(10)
                      anchors.rightMargin: Style.space(8)
                      spacing: Style.space(10)

                      ColumnLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(2)

                        RowLayout {
                          spacing: Style.space(6)
                          Label {
                            text: repoEntry.modelData.name
                            font.bold: true
                            Layout.maximumWidth: Style.space(360)
                            MouseArea {
                              anchors.fill: parent
                              cursorShape: repoEntry.modelData.url !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                              onClicked: root.openUrl(repoEntry.modelData.url)
                            }
                          }
                          Label {
                            visible: repoEntry.modelData.isPrivate
                            text: "\u{F0341} " + strings.t("full.private")
                            color: root.dim
                            font.pixelSize: Style.font.caption
                          }
                          Label {
                            visible: repoEntry.modelData.isFork
                            text: "\u{F04C1} " + strings.t("full.fork")
                            color: root.dim
                            font.pixelSize: Style.font.caption
                          }
                          Label {
                            visible: repoEntry.modelData.isArchived
                            text: "\u{F120E} " + strings.t("full.archived")
                            color: root.dim
                            font.pixelSize: Style.font.caption
                          }
                        }

                        Label {
                          Layout.fillWidth: true
                          visible: text !== ""
                          text: repoEntry.modelData.description
                          color: root.dim
                          font.pixelSize: Style.font.bodySmall
                        }

                        Label {
                          Layout.fillWidth: true
                          text: [
                            repoEntry.modelData.language,
                            repoEntry.modelData.stars > 0 ? "\u{F04D2} " + Commons.I18n.formatNumber(repoEntry.modelData.stars) : "",
                            repoEntry.modelData.pushedAt !== "" ? strings.t("full.updated").arg(root.formatDate(repoEntry.modelData.pushedAt)) : ""
                          ].filter(function(part) { return part !== "" }).join("   ·   ")
                          color: root.dim
                          font.pixelSize: Style.font.caption
                        }
                      }

                      IconButton {
                        iconText: "\u{F01DA}"
                        text: root.cloningRepo === repoEntry.modelData.nameWithOwner ? strings.t("full.cloning") : strings.t("full.clone")
                        enabled: root.cloningRepo === ""
                        selected: repoEntry.cloneOpen
                        onClicked: root.toggleClone(repoEntry.modelData)
                      }
                    }
                  }

                  // Folder field, shown for the repo being cloned.
                  RowLayout {
                    visible: repoEntry.cloneOpen
                    Layout.fillWidth: true
                    Layout.leftMargin: Style.space(10)
                    spacing: Style.space(8)

                    Label {
                      text: strings.t("full.cloneInto")
                      color: root.dim
                      font.pixelSize: Style.font.bodySmall
                    }

                    TextField {
                      id: folderField
                      Layout.fillWidth: true
                      foreground: root.foreground
                      placeholderText: strings.t("full.folderPlaceholder")
                      text: root.cloneFolder
                      onTextChanged: if (repoEntry.cloneOpen) root.cloneFolder = text
                      onAccepted: root.cloneNow(repoEntry.modelData)
                      onVisibleChanged: if (visible) forceActiveFocus()
                    }

                    Label {
                      Layout.maximumWidth: Style.space(260)
                      text: {
                        var target = GitHub.cloneTarget(root.cloneFolder, root.home, repoEntry.modelData.name)
                        return target !== "" ? "→ " + GitHub.displayFolder(target, root.home) : ""
                      }
                      color: root.dim
                      font.pixelSize: Style.font.caption
                    }

                    IconButton {
                      text: strings.t("full.cloneHere")
                      enabled: root.cloningRepo === "" && GitHub.cloneTarget(root.cloneFolder, root.home, repoEntry.modelData.name) !== ""
                      onClicked: root.cloneNow(repoEntry.modelData)
                    }
                  }

                  RowLayout {
                    visible: repoEntry.result !== null && repoEntry.result.ok !== null
                    Layout.fillWidth: true
                    Layout.leftMargin: Style.space(10)
                    spacing: Style.space(8)

                    Status {
                      text: repoEntry.result ? repoEntry.result.text : ""
                      color: repoEntry.result && repoEntry.result.ok === false ? Commons.Color.urgent : root.dim
                    }

                    IconButton {
                      visible: !!repoEntry.result && repoEntry.result.ok === true
                      iconText: "\u{F0DCF}"
                      text: strings.t("full.openFolder")
                      onClicked: Quickshell.execDetached(["xdg-open", repoEntry.result.path])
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
