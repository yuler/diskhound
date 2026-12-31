import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "Helpers.js" as Helpers

// Dashboard Cleanups tab (Mac-parity):
// 2-column grid of available cleanup recipes with reclaimable byte estimates,
// total reclaimable summary, edit/new recipe support, sudo terminal indicator,
// and cleanup.toml shortcut footer.
ColumnLayout {
  id: root

  property var client: null
  property var strings: null
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property color borderColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  property string fontFamily: Style.font.family
  property string unitMode: "decimal"

  signal runRequested(var recipe)
  signal editRequested(var draft)

  property int selectedIndex: 0

  spacing: 10

  function t(key) {
    return strings ? strings.t(key) : key
  }

  // Hide built-in recipes whose tool is not installed on this host (`available === false`).
  readonly property var visibleRecipes: {
    var list = (client && Array.isArray(client.cleanupRecipes)) ? client.cleanupRecipes : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var item = list[i]
      if (!item || !item.recipe) continue
      if (item.available === false) continue
      out.push(item)
    }
    return out
  }

  readonly property string totalSummary: {
    if (client && client.loadingCleanups && visibleRecipes.length === 0) {
      return root.t("cleanups.calculating")
    }
    var sum = 0
    var measured = 0
    for (var i = 0; i < visibleRecipes.length; i++) {
      var est = visibleRecipes[i].estimatedBytes
      if (est !== null && est !== undefined && isFinite(Number(est))) {
        sum += Number(est)
        measured++
      }
    }
    if (measured === 0) return "—"
    return root.t("cleanups.reclaimable").arg(Helpers.formatBytes(sum, root.unitMode))
  }

  onVisibleRecipesChanged: {
    if (visibleRecipes.length === 0) selectedIndex = 0
    else if (selectedIndex >= visibleRecipes.length) selectedIndex = visibleRecipes.length - 1
    else if (selectedIndex < 0) selectedIndex = 0
  }

  function moveSelection(dx, dy) {
    var n = visibleRecipes.length
    if (n <= 0) return
    var next = selectedIndex + dx + dy * 2
    if (next < 0) next = 0
    if (next >= n) next = n - 1
    selectedIndex = next
    _ensureSelectedVisible()
  }

  function _ensureSelectedVisible() {
    var row = Math.floor(selectedIndex / 2)
    var cardItem = cardRepeater.itemAt(selectedIndex)
    if (!cardItem) return
    var topY = cardItem.y
    var botY = cardItem.y + cardItem.height
    if (topY < cleanupsFlick.contentY) {
      cleanupsFlick.contentY = Math.max(0, topY)
    } else if (botY > cleanupsFlick.contentY + cleanupsFlick.height) {
      var maxY = Math.max(0, cleanupsFlick.contentHeight - cleanupsFlick.height)
      cleanupsFlick.contentY = Math.min(maxY, botY - cleanupsFlick.height + 8)
    }
  }

  function runSelected() {
    if (!client || client.runningRecipeId !== "") return
    if (selectedIndex < 0 || selectedIndex >= visibleRecipes.length) return
    var item = visibleRecipes[selectedIndex]
    if (item && item.recipe) root.runRequested(item.recipe)
  }

  function editSelected() {
    if (!client || client.runningRecipeId !== "") return
    if (selectedIndex < 0 || selectedIndex >= visibleRecipes.length) return
    var item = visibleRecipes[selectedIndex]
    if (item && item.recipe) root.editRequested(Object.assign({ isNew: false }, item.recipe))
  }

  function newRecipe() {
    if (!client || client.runningRecipeId !== "") return
    root.editRequested({
      isNew: true,
      id: "",
      name: "",
      description: "",
      command: "",
      targetPaths: [],
      risk: "safe",
      pinnedQuickAction: false
    })
  }

  function estimateLabel(item) {
    if (!item) return "—"
    var est = item.estimatedBytes
    if (est === null || est === undefined || !isFinite(Number(est))) {
      return "—"
    }
    return "≈ " + Helpers.formatBytes(est, root.unitMode)
  }

  // Header
  RowLayout {
    Layout.fillWidth: true
    spacing: 8

    Text {
      textFormat: Text.PlainText
      text: root.t("cleanups.heading")
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.bold: true
    }

    Text {
      textFormat: Text.PlainText
      text: root.totalSummary
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    Item { Layout.fillWidth: true }

    Button {
      text: "+ " + root.t("cleanups.new")
      enabled: client !== null && client.runningRecipeId === ""
      bordered: true
      foreground: root.foreground
      accent: root.accent
      fontFamily: root.fontFamily
      fontSize: Style.font.caption
      horizontalPadding: Style.space(8)
      verticalPadding: Style.space(4)
      onClicked: root.editRequested({
        isNew: true,
        id: "",
        name: "",
        description: "",
        command: "",
        targetPaths: [],
        risk: "safe",
        pinnedQuickAction: false
      })
    }
  }

  // Empty state
  Rectangle {
    visible: root.visibleRecipes.length === 0
    Layout.fillWidth: true
    Layout.fillHeight: true
    radius: Math.max(6, Style.cornerRadius)
    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
    border.width: 1
    border.color: root.borderColor

    Column {
      anchors.centerIn: parent
      spacing: 6

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: root.t("cleanups.empty")
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: true
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: root.t("cleanups.emptyHint")
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }
    }
  }

  // 2-column grid of cleanup cards
  Flickable {
    id: cleanupsFlick
    visible: root.visibleRecipes.length > 0
    Layout.fillWidth: true
    Layout.fillHeight: true
    contentWidth: width
    contentHeight: grid.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

    Grid {
      id: grid
      width: parent.width
      columns: 2
      columnSpacing: 8
      rowSpacing: 8

      readonly property real cardWidth: Math.floor((width - columnSpacing) / 2)

      Repeater {
        id: cardRepeater
        model: root.visibleRecipes

        Rectangle {
          required property var modelData
          required property int index
          readonly property var recipe: modelData.recipe || ({})
          readonly property string recipeId: String(recipe.id || "")
          readonly property bool isRunning: client !== null && client.runningRecipeId === recipeId
          readonly property bool isSelected: root.selectedIndex === index
          readonly property var feedback: (client && client.recipeFeedback) ? client.recipeFeedback[recipeId] : null
          readonly property bool isSudo: Helpers.requiresSudo(recipe.command)

          width: grid.cardWidth
          implicitHeight: cardCol.implicitHeight + 20
          radius: Math.max(6, Style.cornerRadius)
          color: isSelected
            ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.08)
            : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.04)
          border.width: isSelected ? 1.5 : 1
          border.color: isSelected ? root.accent : root.borderColor

          MouseArea {
            anchors.fill: parent
            z: -1
            onClicked: root.selectedIndex = index
          }

          Column {
            id: cardCol
            anchors.fill: parent
            anchors.margins: 10
            spacing: 6

            RowLayout {
              width: parent.width
              spacing: 6

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: String(recipe.name || recipeId)
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                visible: String(recipe.risk || "safe") !== "safe"
                textFormat: Text.PlainText
                text: String(recipe.risk || "")
                color: Helpers.riskColor(recipe.risk, root.dim, root.urgent)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Text {
                visible: isSudo
                textFormat: Text.PlainText
                text: "sudo"
                color: Helpers.ZONE_WARNING
                font.family: "monospace"
                font.pixelSize: Style.font.caption
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: String(recipe.command || "")
              color: root.dim
              font.family: "monospace"
              font.pixelSize: Style.font.caption
              elide: Text.ElideMiddle
            }

            RowLayout {
              width: parent.width
              spacing: 6

              Text {
                Layout.fillWidth: true
                textFormat: Text.PlainText
                text: root.estimateLabel(modelData)
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Button {
                text: root.t("action.edit")
                enabled: client !== null && client.runningRecipeId === ""
                bordered: true
                foreground: root.dim
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                horizontalPadding: Style.space(6)
                verticalPadding: Style.space(2)
                onClicked: {
                  var copy = Object.assign({ isNew: false }, recipe)
                  root.editRequested(copy)
                }
              }

              Button {
                text: isRunning ? root.t("action.running") : root.t("action.run")
                enabled: client !== null && client.runningRecipeId === ""
                bordered: true
                selected: isRunning
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(2)
                onClicked: root.runRequested(recipe)
              }
            }

            Text {
              visible: feedback !== null && feedback !== undefined
              width: parent.width
              textFormat: Text.PlainText
              text: {
                if (!feedback) return ""
                if (feedback.terminal) return feedback.ok ? root.t("cleanups.openedTerminal") : root.t("cleanups.failed").arg(String(feedback.exitCode))
                if (feedback.ok) return root.t("cleanups.ok").arg(Number(feedback.duration || 0).toFixed(1))
                return root.t("cleanups.failed").arg(String(feedback.exitCode))
              }
              color: feedback && feedback.ok ? Helpers.ZONE_OK : root.urgent
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }
          }
        }
      }
    }
  }

  // Footer with cleanup.toml shortcut
  RowLayout {
    Layout.fillWidth: true
    spacing: 8

    Text {
      textFormat: Text.PlainText
      text: root.t("cleanups.savedIn") + " ~/.config/diskhound/cleanup.toml"
      color: root.dim
      font.family: "monospace"
      font.pixelSize: Style.font.caption
      Layout.fillWidth: true
      elide: Text.ElideMiddle
    }

    Text {
      textFormat: Text.PlainText
      text: root.t("action.openConfig")
      color: root.accent
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          var p = (client && client.configPaths && client.configPaths.cleanupFile)
            ? client.configPaths.cleanupFile
            : ""
          if (client && p) client.openPath(p)
        }
      }
    }
  }
}
