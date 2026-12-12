import QtQuick
import Quickshell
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
  property bool popupOpen: false

  function close() { popupOpen = false }

  // The full view is this plugin's own panel; a plugin may summon itself.
  function openFullView() {
    if (root.bar && root.bar.shell) root.bar.shell.summon("io.github.kenji015.github-accounts", "{}")
  }

  Accounts {
    id: acc
    watching: root.visible && !!root.bar && !root.bar.sessionLocked
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: acc.signedIn && !(root.bar && root.bar.vertical) ? root.githubGlyph + "  " + acc.activeLogin : root.githubGlyph
    active: acc.identityMismatch
    dimmed: !acc.signedIn || acc.busy
    tooltipText: root.popupOpen ? ""
      : !acc.signedIn ? strings.t("tooltip.none")
      : acc.identityMismatch ? strings.t("tooltip.mismatch").arg(acc.activeLogin)
      : strings.t("tooltip.active").arg(acc.activeLogin).arg(acc.activeHost)
    onTooltipHoveredChanged: if (tooltipHovered) acc.refresh()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) {
        if (!root.popupOpen) acc.refresh()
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
    contentWidth: popup.fittedContentWidth(Math.max(Style.space(260), fullViewRow.contentWidth, addRow.contentWidth, editRow.contentWidth))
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
        visible: acc.accounts.length === 0
        text: strings.t("popup.none")
      }

      Column {
        id: accountList
        width: parent.width
        spacing: Style.space(2)

        Repeater {
          model: acc.accounts

          Column {
            id: entry
            required property var modelData
            required property int index
            width: accountList.width

            readonly property bool firstOfHost: index === 0 || acc.accounts[index - 1].host !== modelData.host

            Text {
              visible: acc.showHosts && entry.firstOfHost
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
              text: acc.switchingTo === entry.modelData.login
                ? strings.t("popup.switching").arg(entry.modelData.login)
                : entry.modelData.login
              checked: entry.modelData.active
              onTriggered: acc.switchTo(entry.modelData)
            }
          }
        }
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      Note {
        visible: acc.gitLoaded
        text: acc.gitEmail !== "" || acc.gitName !== ""
          ? strings.t("popup.gitIdentity").arg(acc.gitName).arg(acc.gitEmail)
          : strings.t("popup.gitIdentityNone")
      }

      // The key git pushes with: the widget's own, ssh's default pick, or
      // a core.sshCommand of the user's, which is left alone.
      Note {
        visible: acc.gitLoaded && acc.ssh.kind !== "none"
        text: acc.ssh.kind === "custom" ? strings.t("popup.sshCustom")
          : acc.ssh.kind === "agent" ? strings.t("popup.sshAgent")
          : acc.ssh.kind === "own"
            ? (acc.ssh.owner !== "" ? strings.t("popup.sshKeyOwner").arg(Model.fileName(acc.ssh.key)).arg(acc.ssh.owner)
                                     : strings.t("popup.sshKey").arg(Model.fileName(acc.ssh.key)))
            : (acc.ssh.owner !== "" ? strings.t("popup.sshDefaultOwner").arg(Model.fileName(acc.ssh.key)).arg(acc.ssh.owner)
                                     : strings.t("popup.sshDefault").arg(Model.fileName(acc.ssh.key)))
      }

      Note {
        visible: acc.gitLoaded && acc.ssh.wrongAccount
        color: Commons.Color.urgent
        text: strings.t("popup.sshWrongAccount").arg(acc.activeLogin).arg(acc.ssh.owner)
      }

      Note {
        visible: acc.wantedIdentity !== null && acc.wantedIdentity.sshKeyInvalid
        color: Commons.Color.urgent
        text: strings.t("popup.sshKeyInvalid").arg(acc.activeLogin)
      }

      Note {
        visible: acc.identityMismatch
        color: Commons.Color.urgent
        text: strings.t("popup.mismatch").arg(acc.activeLogin)
      }

      Note {
        visible: acc.signedIn && acc.wantedIdentity === null && !acc.identitiesInvalid
        text: strings.t("popup.noIdentity").arg(acc.activeLogin)
      }

      Note {
        visible: acc.identitiesInvalid
        color: Commons.Color.urgent
        text: strings.t("popup.identitiesInvalid")
      }

      Note {
        visible: acc.errorText !== ""
        color: Commons.Color.urgent
        text: strings.t("popup.switchFailed").arg(acc.errorText)
      }

      PanelSeparator { foreground: Commons.Color.popups.text }

      PopupMenuRow {
        id: fullViewRow
        text: strings.t("popup.fullView")
        onTriggered: { root.close(); root.openFullView() }
      }

      PopupMenuRow {
        id: addRow
        text: strings.t("popup.add")
        onTriggered: { root.close(); acc.addAccount() }
      }

      PopupMenuRow {
        id: editRow
        text: strings.t("popup.editIdentities")
        onTriggered: { root.close(); acc.editIdentities() }
      }

      Note {
        color: Qt.darker(Commons.Color.popups.text, 1.6)
        font.pixelSize: Style.font.caption
        text: strings.t("popup.hint")
      }
    }
  }
}
