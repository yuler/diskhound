import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Ui

// Modal dialog for creating, editing, or deleting a CleanupRecipe.
Rectangle {
  id: root

  property var draft: null
  property var strings: null
  property color surfaceBg: Color.background
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property color borderColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  property string fontFamily: Style.font.family

  signal cancelled()
  signal saved(var recipe)
  signal deleted(string recipeId)

  color: Qt.rgba(0, 0, 0, 0.55)

  property string riskValue: "safe"
  property string errorMsg: ""

  function t(key) {
    return strings ? strings.t(key) : key
  }

  onVisibleChanged: {
    if (visible) {
      Qt.callLater(function() { nameField.forceActiveFocus() })
    }
  }

  onDraftChanged: {
    errorMsg = ""
    if (!draft) return
    nameField.text = String(draft.name || "")
    descField.text = String(draft.description || "")
    cmdField.text = String(draft.command || "")
    var tp = Array.isArray(draft.targetPaths) ? draft.targetPaths : []
    pathsField.text = tp.join(", ")
    riskValue = String(draft.risk || "safe")
  }

  function slugify(text) {
    var s = String(text || "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "")
    return s.length > 0 ? s : ("custom-" + Date.now())
  }

  function submit() {
    var name = nameField.text.trim()
    var cmd = cmdField.text.trim()
    if (!name || !cmd) {
      errorMsg = root.t("editor.required")
      return
    }
    var rawPaths = pathsField.text.split(",")
    var paths = []
    for (var i = 0; i < rawPaths.length; i++) {
      var p = rawPaths[i].trim()
      if (p.length > 0) paths.push(p)
    }
    var isNew = draft && draft.isNew === true
    var id = (!isNew && draft && draft.id) ? String(draft.id) : slugify(name)
    var recipe = {
      id: id,
      name: name,
      description: descField.text.trim(),
      command: cmd,
      targetPaths: paths,
      risk: root.riskValue,
      pinnedQuickAction: Boolean(draft && draft.pinnedQuickAction)
    }
    // Keep the per-recipe remote-control permission, which this form does not edit.
    if (!isNew && draft && draft.allowRemote !== undefined && draft.allowRemote !== null) {
      recipe.allowRemote = Boolean(draft.allowRemote)
    }
    root.saved(recipe)
  }

  MouseArea {
    anchors.fill: parent
    onClicked: root.cancelled()
  }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(parent.width - 48, 440)
    implicitHeight: formCol.implicitHeight + 28
    radius: Math.max(8, Style.cornerRadius + 2)
    color: root.surfaceBg
    border.width: 1
    border.color: root.borderColor

    MouseArea { anchors.fill: parent }

    Column {
      id: formCol
      anchors.fill: parent
      anchors.margins: 14
      spacing: 8

      Text {
        textFormat: Text.PlainText
        text: (draft && draft.isNew) ? root.t("editor.newTitle") : root.t("editor.editTitle")
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.bold: true
      }

      Text { text: root.t("editor.name"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
      TextField {
        id: nameField
        width: parent.width
        KeyNavigation.tab: cmdField
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        background: Rectangle {
          radius: 4
          color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
          border.width: 1
          border.color: root.borderColor
        }
      }

      Text { text: root.t("editor.command"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
      TextField {
        id: cmdField
        width: parent.width
        KeyNavigation.tab: descField
        KeyNavigation.backtab: nameField
        color: root.foreground
        font.family: "monospace"
        font.pixelSize: Style.font.caption
        background: Rectangle {
          radius: 4
          color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
          border.width: 1
          border.color: root.borderColor
        }
      }

      Text { text: root.t("editor.description"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
      TextField {
        id: descField
        width: parent.width
        KeyNavigation.tab: pathsField
        KeyNavigation.backtab: cmdField
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        background: Rectangle {
          radius: 4
          color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
          border.width: 1
          border.color: root.borderColor
        }
      }

      Text { text: root.t("editor.targetPaths"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
      TextField {
        id: pathsField
        width: parent.width
        KeyNavigation.tab: nameField
        KeyNavigation.backtab: descField
        placeholderText: "~/.cache/example"
        color: root.foreground
        font.family: "monospace"
        font.pixelSize: Style.font.caption
        background: Rectangle {
          radius: 4
          color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
          border.width: 1
          border.color: root.borderColor
        }
      }

      RowLayout {
        width: parent.width
        spacing: 6
        Text { text: root.t("editor.risk"); color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Item { Layout.fillWidth: true }
        Repeater {
          model: ["safe", "moderate", "caution"]
          Button {
            required property string modelData
            text: modelData
            bordered: true
            selected: root.riskValue === modelData
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            fontSize: Style.font.caption
            horizontalPadding: 8
            verticalPadding: 3
            onClicked: root.riskValue = modelData
          }
        }
      }

      Text {
        visible: root.errorMsg.length > 0
        text: root.errorMsg
        color: root.urgent
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      RowLayout {
        width: parent.width
        spacing: 8

        Button {
          visible: draft !== null && draft.isNew !== true
          text: root.t("action.delete")
          bordered: true
          foreground: root.urgent
          accent: root.urgent
          fontFamily: root.fontFamily
          fontSize: Style.font.caption
          onClicked: if (draft && draft.id) root.deleted(String(draft.id))
        }

        Item { Layout.fillWidth: true }

        Button {
          text: root.t("action.cancel")
          bordered: true
          foreground: root.foreground
          accent: root.accent
          fontFamily: root.fontFamily
          fontSize: Style.font.caption
          onClicked: root.cancelled()
        }

        Button {
          text: root.t("action.save")
          bordered: true
          selected: true
          foreground: root.foreground
          accent: root.accent
          fontFamily: root.fontFamily
          fontSize: Style.font.caption
          onClicked: root.submit()
        }
      }
    }
  }
}
