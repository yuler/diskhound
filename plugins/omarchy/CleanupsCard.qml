import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui
import "Helpers.js" as Helpers

// Cleanup recipes list with estimated reclaimable bytes, Run button,
// running state, and inline result feedback.
Column {
  id: root

  property var recipes: []
  property string runningRecipeId: ""
  property var feedbackMap: ({})
  property var strings: null
  property color foreground: Color.foreground
  property color accent: Color.accent
  property color urgent: Color.urgent
  property color dim: Qt.darker(foreground, 1.45)
  property string fontFamily: Style.font.family

  signal runRequested(string recipeId)

  spacing: Style.space(6)

  // `clean --json` reports estimatedBytes as null unless --estimate is passed, and
  // estimates are also null when the CLI cannot measure a recipe. Show "unknown"
  // instead of formatting null as "0 B".
  function estimateLabel(item) {
    var recipe = item && item.recipe ? item.recipe : ({})
    var targets = recipe.targetPaths
    if (!Array.isArray(targets) || targets.length === 0) return root.t("cleanups.na")
    var est = item.estimatedBytes
    if (est === null || est === undefined || !isFinite(Number(est))) return root.t("cleanups.na")
    return Helpers.formatBytes(est)
  }

  function t(key) {
    return strings ? strings.t(key) : key
  }

  Text {
    textFormat: Text.PlainText
    text: root.t("cleanups.title")
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: true
  }

  Text {
    visible: !Array.isArray(root.recipes) || root.recipes.length === 0
    width: parent.width
    textFormat: Text.PlainText
    text: root.t("cleanups.empty")
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    wrapMode: Text.WordWrap
  }

  Repeater {
    model: Array.isArray(root.recipes) ? root.recipes : []

    Column {
      required property var modelData
      width: root.width
      spacing: Style.space(2)

      readonly property var recipe: modelData.recipe || ({})
      readonly property string recipeId: String(recipe.id || "")
      readonly property bool isRunning: root.runningRecipeId === recipeId
      readonly property var feedback: root.feedbackMap ? root.feedbackMap[recipeId] : null

      RowLayout {
        width: parent.width
        spacing: Style.space(6)

        Column {
          Layout.fillWidth: true
          spacing: Style.space(1)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: String(recipe.name || recipeId)
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            elide: Text.ElideRight
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.estimateLabel(modelData) + " · " + String(recipe.risk || "safe")
            color: Helpers.riskColor(recipe.risk, root.dim, root.urgent)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        Button {
          text: isRunning ? root.t("action.running") : root.t("action.run")
          enabled: root.runningRecipeId === ""
          bordered: true
          foreground: root.foreground
          accent: root.accent
          fontFamily: root.fontFamily
          fontSize: Style.font.caption
          horizontalPadding: Style.space(8)
          verticalPadding: Style.space(3)
          onClicked: root.runRequested(recipeId)
        }
      }

      Text {
        visible: feedback !== null && feedback !== undefined
        width: parent.width
        textFormat: Text.PlainText
        text: {
          if (!feedback) return ""
          if (feedback.ok) {
            return root.t("cleanups.ok").arg(Number(feedback.duration || 0).toFixed(1))
          }
          return root.t("cleanups.failed").arg(String(feedback.exitCode))
        }
        color: feedback && feedback.ok ? root.accent : root.urgent
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }
  }
}
