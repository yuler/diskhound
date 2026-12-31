import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Helpers.js" as Helpers

// Centered floating 3-tab Dashboard window (Home / Cleanups / Settings),
// built on Omarchy Shell's OverlayWindow with live theme colors.
OverlayWindow {
  id: root

  property var bar: null
  property var client: null
  property var strings: null

  property string activeTab: "home" // "home" | "cleanups" | "settings"
  property string settingsSection: "general"

  // Modal states (cleanup confirmation & recipe editor)
  property var confirmRecipe: null
  property var editingRecipe: null
  property string confirmFocus: "run" // "cancel" | "run"

  readonly property var tabOrder: ["home", "cleanups", "settings"]

  onConfirmRecipeChanged: {
    if (confirmRecipe !== null) {
      confirmFocus = "run"
    }
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  onEditingRecipeChanged: {
    if (editingRecipe === null && root.shown) {
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    }
  }

  readonly property color surfaceBg: Commons.Color.background
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.45)
  readonly property color borderColor: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.16)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string unitMode: client ? client.unitMode : "decimal"

  readonly property var gauge: Helpers.evaluateGauge(
    client ? client.snapshot : null,
    client ? client.warningGB : 10,
    client ? client.criticalGB : 5
  )
  readonly property string levelStr: client ? String(client.level || gauge.level || "ok") : "ok"

  function t(key) {
    return strings ? strings.t(key) : key
  }

  function openTo(tab, section) {
    if (tab) root.activeTab = String(tab)
    if (section) root.settingsSection = String(section)
    root.confirmRecipe = null
    root.editingRecipe = null
    root.shown = true
    if (client && client.cliAvailable) {
      client.refreshPanel()
      if (root.activeTab === "settings" && root.settingsSection === "remote") {
        client.refreshRemote()
      }
    }
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.confirmRecipe = null
    root.editingRecipe = null
    root.shown = false
  }

  WlrLayershell.namespace: "diskhound-dashboard"

  // Darkened scrim; clicking outside the floating card closes the Dashboard
  Rectangle {
    anchors.fill: parent
    color: Qt.rgba(0, 0, 0, 0.55)

    MouseArea {
      anchors.fill: parent
      onClicked: {
        if (root.editingRecipe !== null) root.editingRecipe = null
        else if (root.confirmRecipe !== null) root.confirmRecipe = null
        else root.close()
      }
    }
  }

  function switchTab(tabId) {
    root.activeTab = String(tabId)
    if (tabId === "cleanups" && client) client.refreshCleanups()
    if (tabId === "settings" && client) {
      client.refreshConfig()
      if (root.settingsSection === "remote") client.refreshRemote()
    }
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function _isTextInputFocused() {
    var item = keyCatcher.Window ? keyCatcher.Window.activeFocusItem : null
    if (!item) return false
    return item.cursorPosition !== undefined && item.readOnly !== true
  }

  function _runConfirmed() {
    var r = root.confirmRecipe
    root.confirmRecipe = null
    if (client && r) client.runCleanup(r)
  }

  function _handleKey(event) {
    var key = event.key
    var text = String(event.text || "")
    var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
    var shift = (event.modifiers & Qt.ShiftModifier) !== 0

    // 1. Recipe editor modal
    if (root.editingRecipe !== null) {
      if (key === Qt.Key_Escape) {
        root.editingRecipe = null
        event.accepted = true
        return
      }
      if (ctrl && (key === Qt.Key_Return || key === Qt.Key_Enter)) {
        recipeEditorModal.submit()
        event.accepted = true
        return
      }
      return
    }

    // 2. Cleanup confirmation modal
    if (root.confirmRecipe !== null) {
      if (key === Qt.Key_Escape) {
        root.confirmRecipe = null
        event.accepted = true
      } else if (key === Qt.Key_Left || key === Qt.Key_Right || key === Qt.Key_Tab || key === Qt.Key_Backtab || text === "h" || text === "l") {
        root.confirmFocus = (root.confirmFocus === "run") ? "cancel" : "run"
        event.accepted = true
      } else if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) {
        if (root.confirmFocus === "run") root._runConfirmed()
        else root.confirmRecipe = null
        event.accepted = true
      }
      return
    }

    // 3. Do not intercept typing when a TextField/TextInput in Settings is focused
    if (root._isTextInputFocused()) {
      if (key === Qt.Key_Escape) {
        keyCatcher.forceActiveFocus()
        event.accepted = true
      }
      return
    }

    // 4. Global Dashboard shortcuts
    if (key === Qt.Key_Escape) {
      root.close()
      event.accepted = true
      return
    }
    if (text === "1") { root.switchTab("home"); event.accepted = true; return }
    if (text === "2") { root.switchTab("cleanups"); event.accepted = true; return }
    if (text === "3") { root.switchTab("settings"); event.accepted = true; return }
    if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
      var idx = root.tabOrder.indexOf(root.activeTab)
      if (idx < 0) idx = 0
      var step = (shift || key === Qt.Key_Backtab) ? -1 : 1
      var nextIdx = (idx + step + root.tabOrder.length) % root.tabOrder.length
      root.switchTab(root.tabOrder[nextIdx])
      event.accepted = true
      return
    }
    if (text === "r" && client && client.cliAvailable && !client.scanning) {
      client.triggerScan()
      event.accepted = true
      return
    }

    // 5. Per-tab navigation
    if (root.activeTab === "home") {
      if (key === Qt.Key_Down || text === "j") { homeView.scrollBy(48); event.accepted = true }
      else if (key === Qt.Key_Up || text === "k") { homeView.scrollBy(-48); event.accepted = true }
      else if (text === "m" || key === Qt.Key_Return || key === Qt.Key_Enter) {
        root.settingsSection = "directories"
        root.switchTab("settings")
        event.accepted = true
      }
    } else if (root.activeTab === "cleanups") {
      if (key === Qt.Key_Left || text === "h") { cleanupsView.moveSelection(-1, 0); event.accepted = true }
      else if (key === Qt.Key_Right || text === "l") { cleanupsView.moveSelection(1, 0); event.accepted = true }
      else if (key === Qt.Key_Up || text === "k") { cleanupsView.moveSelection(0, -1); event.accepted = true }
      else if (key === Qt.Key_Down || text === "j") { cleanupsView.moveSelection(0, 1); event.accepted = true }
      else if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) { cleanupsView.runSelected(); event.accepted = true }
      else if (text === "e") { cleanupsView.editSelected(); event.accepted = true }
      else if (text === "n") { cleanupsView.newRecipe(); event.accepted = true }
    } else if (root.activeTab === "settings") {
      if (key === Qt.Key_Up || text === "k") { settingsView.moveSection(-1); event.accepted = true }
      else if (key === Qt.Key_Down || text === "j") { settingsView.moveSection(1); event.accepted = true }
    }
  }

  Item {
    id: keyCatcher
    anchors.fill: parent
    focus: true
    Keys.priority: Keys.BeforeItem
    Keys.onPressed: function(event) { root._handleKey(event) }

    // Centered floating Dashboard card (~700x470, Mac layout skeleton + Omarchy theme)
    Rectangle {
      id: card
      anchors.centerIn: parent
      width: Math.min(parent.width - 48, 700)
      height: Math.min(parent.height - 48, 476)
      radius: Math.max(10, Style.cornerRadius + 4)
      color: root.surfaceBg
      border.width: 1
      border.color: root.borderColor
      clip: true

      // Prevent clicks inside card from dismissing scrim
      MouseArea { anchors.fill: parent }

      ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // --- Top Bar (Mac skeleton: Logo + centered 3-tab switcher + Scan & Close) ---
        Item {
          Layout.fillWidth: true
          Layout.preferredHeight: 50

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 14
            spacing: 8

            DiskhoundIcon {
              iconSize: 22
              appLogo: true
              progress: root.gauge.progress
              level: root.levelStr
            }

            Text {
              textFormat: Text.PlainText
              text: "Diskhound"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Item { Layout.fillWidth: true }

            Button {
              text: (client && client.scanning) ? root.t("action.scanning") : root.t("action.scanNow")
              enabled: client !== null && client.cliAvailable && !client.scanning
              bordered: true
              foreground: root.foreground
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(8)
              verticalPadding: Style.space(4)
              onClicked: if (client) client.triggerScan()
            }

            Button {
              text: "✕"
              bordered: true
              foreground: root.dim
              accent: root.accent
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(7)
              verticalPadding: Style.space(4)
              onClicked: root.close()
            }
          }

          // Centered 3-tab segmented control
          Rectangle {
            anchors.centerIn: parent
            implicitWidth: tabRow.implicitWidth + 6
            implicitHeight: 30
            radius: Math.max(6, Style.cornerRadius)
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
            border.width: 1
            border.color: root.borderColor

            Row {
              id: tabRow
              anchors.centerIn: parent
              spacing: 2

              Repeater {
                model: [
                  { id: "home", key: "tab.home" },
                  { id: "cleanups", key: "tab.cleanups" },
                  { id: "settings", key: "tab.settings" }
                ]

                Rectangle {
                  required property var modelData
                  readonly property bool active: root.activeTab === modelData.id
                  implicitWidth: tabTxt.implicitWidth + 20
                  implicitHeight: 24
                  radius: Math.max(4, Style.cornerRadius - 1)
                  color: active ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.22) : "transparent"

                  Text {
                    id: tabTxt
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: root.t(modelData.key)
                    color: active ? root.foreground : root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.weight: active ? Font.DemiBold : Font.Normal
                  }

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.switchTab(modelData.id)
                  }
                }
              }
            }
          }
        }

        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 1
          color: root.borderColor
        }

        // --- Active Tab Content ---
        Item {
          Layout.fillWidth: true
          Layout.fillHeight: true

          HomeView {
            id: homeView
            anchors.fill: parent
            anchors.margins: 16
            visible: root.activeTab === "home"
            client: root.client
            strings: root.strings
            foreground: root.foreground
            accent: root.accent
            urgent: root.urgent
            dim: root.dim
            borderColor: root.borderColor
            fontFamily: root.fontFamily
            unitMode: root.unitMode
            onOpenFoldersSettings: {
              root.settingsSection = "directories"
              root.activeTab = "settings"
            }
          }

          CleanupsView {
            id: cleanupsView
            anchors.fill: parent
            anchors.margins: 16
            visible: root.activeTab === "cleanups"
            client: root.client
            strings: root.strings
            foreground: root.foreground
            accent: root.accent
            urgent: root.urgent
            dim: root.dim
            borderColor: root.borderColor
            fontFamily: root.fontFamily
            unitMode: root.unitMode
            onRunRequested: function(recipe) { root.confirmRecipe = recipe }
            onEditRequested: function(draft) { root.editingRecipe = draft }
          }

          SettingsView {
            id: settingsView
            anchors.fill: parent
            anchors.margins: 14
            visible: root.activeTab === "settings"
            client: root.client
            strings: root.strings
            section: root.settingsSection
            foreground: root.foreground
            accent: root.accent
            urgent: root.urgent
            dim: root.dim
            borderColor: root.borderColor
            fontFamily: root.fontFamily
            onSectionSelected: function(sec) {
              root.settingsSection = sec
              if (sec === "remote" && client) client.refreshRemote()
            }
          }
        }
      }

      // --- Cleanup Confirmation Modal ---
      Rectangle {
        visible: root.confirmRecipe !== null
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.55)

        MouseArea {
          anchors.fill: parent
          onClicked: root.confirmRecipe = null
        }

        Rectangle {
          anchors.centerIn: parent
          width: Math.min(parent.width - 64, 420)
          implicitHeight: confirmCol.implicitHeight + 28
          radius: Math.max(8, Style.cornerRadius + 2)
          color: root.surfaceBg
          border.width: 1
          border.color: root.borderColor

          MouseArea { anchors.fill: parent }

          Column {
            id: confirmCol
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10

            Text {
              textFormat: Text.PlainText
              text: root.t("cleanups.confirmTitle")
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: root.confirmRecipe ? String(root.confirmRecipe.name || root.confirmRecipe.id || "") : ""
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              wrapMode: Text.WordWrap
            }

            Text {
              visible: root.confirmRecipe && String(root.confirmRecipe.description || "").length > 0
              width: parent.width
              textFormat: Text.PlainText
              text: root.confirmRecipe ? String(root.confirmRecipe.description || "") : ""
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Rectangle {
              width: parent.width
              implicitHeight: cmdPreview.implicitHeight + 12
              radius: 4
              color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
              border.width: 1
              border.color: root.borderColor

              Text {
                id: cmdPreview
                anchors.fill: parent
                anchors.margins: 6
                textFormat: Text.PlainText
                text: root.confirmRecipe ? String(root.confirmRecipe.command || "") : ""
                color: root.foreground
                font.family: "monospace"
                font.pixelSize: Style.font.caption
                wrapMode: Text.WrapAnywhere
              }
            }

            Text {
              visible: root.confirmRecipe !== null && Helpers.requiresSudo(root.confirmRecipe.command)
              width: parent.width
              textFormat: Text.PlainText
              text: root.t("cleanups.sudoNote")
              color: Helpers.ZONE_WARNING
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            RowLayout {
              width: parent.width
              spacing: 8

              Item { Layout.fillWidth: true }

              Button {
                text: root.t("action.cancel")
                bordered: true
                selected: root.confirmFocus === "cancel"
                foreground: root.foreground
                accent: root.accent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root.confirmRecipe = null
              }

              Button {
                text: root.t("action.run")
                bordered: true
                selected: root.confirmFocus === "run"
                foreground: root.foreground
                accent: root.urgent
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                onClicked: root._runConfirmed()
              }
            }
          }
        }
      }

      // --- Recipe Editor Modal ---
      RecipeEditorModal {
        id: recipeEditorModal
        visible: root.editingRecipe !== null
        anchors.fill: parent
        draft: root.editingRecipe
        strings: root.strings
        surfaceBg: root.surfaceBg
        foreground: root.foreground
        accent: root.accent
        urgent: root.urgent
        dim: root.dim
        borderColor: root.borderColor
        fontFamily: root.fontFamily
        onCancelled: root.editingRecipe = null
        onSaved: function(updatedRecipe) {
          root._saveRecipeDraft(updatedRecipe)
          root.editingRecipe = null
        }
        onDeleted: function(recipeId) {
          root._deleteRecipeById(recipeId)
          root.editingRecipe = null
        }
      }
    }
  }

  function _saveRecipeDraft(recipe) {
    if (!client) return
    var list = Array.isArray(client.cleanupRecipes) ? client.cleanupRecipes : []
    var out = []
    var replaced = false
    for (var i = 0; i < list.length; i++) {
      var item = list[i] && list[i].recipe ? list[i].recipe : null
      if (!item) continue
      if (String(item.id) === String(recipe.id)) {
        out.push(recipe)
        replaced = true
      } else {
        out.push(item)
      }
    }
    if (!replaced) {
      // A new recipe whose name slugifies to an existing id must not overwrite it.
      var base = String(recipe.id)
      var candidate = base
      var n = 2
      var taken = true
      while (taken) {
        taken = false
        for (var j = 0; j < out.length; j++) {
          if (String(out[j].id) === candidate) { taken = true; break }
        }
        if (taken) candidate = base + "-" + (n++)
      }
      if (candidate !== base) recipe = Object.assign({}, recipe, { id: candidate })
      out.push(recipe)
    }
    client.saveRecipes(out)
  }

  function _deleteRecipeById(recipeId) {
    if (!client) return
    var list = Array.isArray(client.cleanupRecipes) ? client.cleanupRecipes : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var item = list[i] && list[i].recipe ? list[i].recipe : null
      if (item && String(item.id) !== String(recipeId)) {
        out.push(item)
      }
    }
    client.saveRecipes(out)
  }
}
