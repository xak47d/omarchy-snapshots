import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "Model.js" as Model

// Bar button plus popup for snapper snapshots. The panel answers one question
// first — can this machine actually be rolled back right now — and only then
// lists what is on disk.
Panel {
  id: root
  moduleName: "xak47d.snapshots"
  ipcTarget: "xak47d.snapshots"
  manageIpc: false

  property int selectedIndex: 0
  property bool cursorActive: false
  // "" when no dialog is up, otherwise the action awaiting confirmation.
  property string confirmKind: ""
  property string confirmConfig: ""
  property int confirmNumber: 0
  // The create form, and the console that shows what a privileged action
  // printed. Both are modal over the panel for the same reason the confirm
  // dialog is: while one is up it owns the keyboard.
  property bool createOpen: false
  property string createDescription: ""
  property string createConfig: ""
  property bool outputOpen: false

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property var items: snapshots.navItems
  readonly property bool confirming: confirmKind !== ""
  readonly property bool modalOpen: confirming || createOpen || outputOpen
  readonly property var fixItems: (items || []).filter(function(i) { return i.kind === "fix" })
  readonly property bool countVisible: snapshots.showCount && snapshots.barCountText !== ""

  readonly property string confirmMessage: {
    if (confirmKind === "restore")
      return "Open the restore tool? It picks a snapshot to boot into, so it runs in a terminal — it is interactive and ends by offering to reboot."
    if (confirmKind === "delete")
      return "Delete snapshot #" + confirmNumber + " from '" + confirmConfig + "'? This cannot be undone."
        + (snapshots.canModify(confirmConfig) ? "" : "\n\nThis config is not yours to change, so it will ask for authorisation.")
    if (confirmKind === "grant")
      return "Grant " + snapshots.currentUser + " read access to the '" + confirmConfig + "' config?\n\n"
        + "This adds your user to that config's ALLOW_USERS and turns on SYNC_ACL, leaving any other user already listed in place."
    if (confirmKind === "kernels")
      return "Restore the kernel and initramfs from snapshot #" + confirmNumber + "?\n\n"
        + "This copies those files back into /boot and changes nothing else. It is not a rollback, and it reboots nothing."
    return ""
  }

  readonly property string confirmAction: {
    if (confirmKind === "restore") return "Open a terminal"
    if (confirmKind === "delete") return "Delete"
    if (confirmKind === "kernels") return "Restore kernels"
    return "Grant"
  }

  // Only a real failure recolours the bar. An ungranted config is the stock
  // state on a fresh install, so it must not paint the icon urgent.
  readonly property color barIconColor: snapshots.level === "critical" ? bar.urgent : barForeground
  readonly property color heroColor: snapshots.level === "critical" ? urgent : foreground

  function levelColor(level) {
    if (level === "critical") return urgent
    if (level === "warn") return Qt.lighter(urgent, 1.25)
    return dim
  }

  function selectedItem() {
    if (items.length === 0) return null
    var i = Math.max(0, Math.min(selectedIndex, items.length - 1))
    return items[i]
  }

  function ensureCursor() {
    if (items.length === 0) { selectedIndex = 0; return }
    if (selectedIndex >= items.length) selectedIndex = items.length - 1
    if (selectedIndex < 0) selectedIndex = 0
  }

  function moveCursor(dx, dy) {
    cursorActive = true
    ensureCursor()
    if (dy === 0) return
    selectedIndex = Math.max(0, Math.min(items.length - 1, selectedIndex + dy))
    scrollCursorIntoView()
  }

  function activateCursor() {
    ensureCursor()
    var item = selectedItem()
    if (!item) return
    if (item.kind === "snapshot") snapshots.browse(item)
    else if (item.kind === "grant") askGrant(item.config)
    else if (item.kind === "fix") snapshots.fixIssue(item)
    else if (item.kind === "create") openCreate()
    else if (item.kind === "restore") askRestore()
  }

  function askRestore() {
    confirmConfig = ""
    confirmKind = "restore"
    // Default to Cancel: this dialog's other button reboots into a different
    // root filesystem, and Enter must never be the fast path to that.
    confirmDialog.selectedIndex = 0
  }

  function askGrant(configName) {
    confirmConfig = configName
    confirmKind = "grant"
    confirmDialog.selectedIndex = 0
  }

  function askKernels(item) {
    if (!item || item.kind !== "snapshot") return
    if (!snapshots.canRestoreKernels) {
      snapshots.actionStatus = snapshots.kernelsUnavailable
      return
    }
    confirmConfig = item.config
    confirmNumber = item.number
    confirmKind = "kernels"
    confirmDialog.selectedIndex = 0
  }

  // Creating asks for a description first rather than firing immediately: the
  // label is the only thing that tells a snapshot taken now apart from the
  // dozen the timeline took, and typing one is cheaper than reading dates.
  function openCreate() {
    createDescription = ""
    createConfig = ""
    createOpen = true
    outputOpen = false
  }

  function submitCreate() {
    var description = createField.text
    var configName = createConfig
    createOpen = false
    snapshots.createSnapshot(description, configName)
  }

  function askDelete(item) {
    if (!item || item.kind !== "snapshot") return
    confirmConfig = item.config
    confirmNumber = item.number
    confirmKind = "delete"
    confirmDialog.selectedIndex = 0
  }

  function cancelConfirm() {
    confirmKind = ""
    confirmConfig = ""
    confirmNumber = 0
  }

  function acceptConfirm() {
    var kind = confirmKind
    var configName = confirmConfig
    var number = confirmNumber
    cancelConfirm()
    if (kind === "restore") snapshots.restore()
    else if (kind === "grant") snapshots.grantReadAccess(configName)
    else if (kind === "delete") snapshots.deleteSnapshot(configName, number)
    else if (kind === "kernels") snapshots.restoreKernels(number)
  }

  function scrollItemIntoView(item) {
    if (!panelFlick || !item) return
    Qt.callLater(function() {
      if (!item) return
      var margin = Style.space(6)
      var point = item.mapToItem(panelFlick.contentItem, 0, 0)
      var top = point.y
      var bottom = top + item.height
      var viewTop = panelFlick.contentY
      var viewBottom = viewTop + panelFlick.height
      var maxY = Math.max(0, panelFlick.contentHeight - panelFlick.height)
      if (top < viewTop + margin) panelFlick.contentY = Math.max(0, top - margin)
      else if (bottom > viewBottom - margin) panelFlick.contentY = Math.min(maxY, bottom + margin - panelFlick.height)
    })
  }

  function scrollCursorIntoView() {
    var target = rowRegistry[selectedIndex]
    if (target) scrollItemIntoView(target)
  }

  // navIndex -> rendered row, so the cursor can be scrolled into view without
  // the sections having to agree on a shared layout.
  property var rowRegistry: ({})
  function registerRow(index, item) {
    rowRegistry[index] = item
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onModalOpenChanged: if (!modalOpen && opened) Qt.callLater(function() { keyCatcher.forceActiveFocus() })

  onOpenedChanged: if (opened) {
    cursorActive = false
    cancelConfirm()
    createOpen = false
    outputOpen = false
    if (panelFlick) panelFlick.contentY = 0
    snapshots.refresh()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  // A privileged action opens the console as it starts, so the output arrives
  // in front of the person who asked for it rather than behind a keystroke
  // they would have to know about.
  Connections {
    target: snapshots
    function onActionStarted(label) {
      root.createOpen = false
      root.cancelConfirm()
      root.outputOpen = true
    }
  }

  Service {
    id: snapshots
    settings: root.settings
  }

  // Answers once however many monitors have a bar.
  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { snapshots.refresh(); return "ok" }
    function status(): string { return snapshots.headline }
    function level(): string { return snapshots.level }
  }

  // Measures the count so the bar slot widens by exactly the text it will draw,
  // rather than by a guessed constant that breaks at three digits.
  TextMetrics {
    id: countMetrics
    font.family: root.fontFamily
    font.pixelSize: Style.bar.iconFont
    text: snapshots.barCountText
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.iconSlot + (root.countVisible ? countMetrics.width + Style.space(3) : 0)
    iconComponent: Component {
      // The row is centred on the icon canvas and allowed to overflow it, which
      // keeps icon and count centred as one group in the widened slot.
      Item {
        Row {
          anchors.centerIn: parent
          spacing: Style.space(3)

          SnapshotIcon {
            anchors.verticalCenter: parent.verticalCenter
            iconSize: Style.space(12)
            color: root.barIconColor
          }

          Text {
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            visible: root.countVisible
            text: snapshots.barCountText
            color: root.barIconColor
            font.family: root.fontFamily
            font.pixelSize: Style.bar.iconFont
            renderType: Text.NativeRendering
          }
        }
      }
    }
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) snapshots.refresh()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(
      headerColumn.implicitHeight + column.implicitHeight + footerColumn.implicitHeight + Style.space(34),
      Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      // While a dialog is up it owns the keyboard: blocked stops this handler
      // from accepting events so they reach the focused dialog instead. Without
      // it the dialog is visible but deaf, and Enter escapes to the surface
      // underneath.
      blocked: root.modalOpen
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        root.moveCursor(dx, dy)
      }
      onActivateRequested: {
        if (root.cursorActive) root.activateCursor()
        else root.cursorActive = true
      }
      onCloseRequested: root.close()
      onDeleteRequested: root.askDelete(root.selectedItem())
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r") snapshots.refresh()
        else if (t === "y") { var s = root.selectedItem(); if (s && s.kind === "snapshot") snapshots.copyPath(s) }
        else if (t === "c") root.openCreate()
        else if (t === "K") root.askKernels(root.selectedItem())
        else if (t === "o") root.outputOpen = snapshots.actionLabel !== ""
        else if (t === "R") root.askRestore()
      }

      // Hero and actions are pinned; only the snapshot list scrolls. Otherwise a
      // machine with several configs pushes "create" and "restore" off the
      // bottom of the popup, where nobody finds them.
      Column {
        id: headerColumn
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Style.space(10)

        PanelHero {
          id: hero
          width: parent.width
          title: "Snapshots"
          meta: snapshots.headline
          foreground: root.heroColor
          fontFamily: root.fontFamily
          iconComponent: Component {
            SnapshotIcon {
              iconSize: Style.font.display
              color: root.heroColor
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: snapshots.actionStatus !== ""
          width: parent.width
          text: snapshots.actionStatus
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }

        // Failures only. Ungranted configs are reported on their own row
        // further down, where the fix sits next to the explanation.
        Column {
          id: faultColumn
          width: parent.width
          spacing: Style.space(6)
          visible: faults.length > 0

          // Only the ones with nothing to press. A stopped timer is drawn as
          // a row in the list below, where it can be acted on, and printing it
          // here as well would say the same thing twice.
          readonly property var faults: Model.plainIssues(snapshots.issues)

          Repeater {
            model: faultColumn.faults
            Row {
              required property var modelData
              width: faultColumn.width
              spacing: Style.space(8)

              Rectangle {
                width: Style.space(4)
                height: Style.space(4)
                radius: width / 2
                color: root.levelColor(modelData.level)
                y: Style.space(5)
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width - Style.space(12)
                text: modelData.text
                color: root.levelColor(modelData.level)
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
              }
            }
          }
        }
      }

      Flickable {
        id: panelFlick
        anchors.top: headerColumn.bottom
        anchors.topMargin: Style.space(12)
        anchors.bottom: footerColumn.top
        anchors.bottomMargin: Style.space(10)
        anchors.left: parent.left
        anchors.right: parent.right
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          // Faults first, and only the ones a single command repairs. These
          // are the rows that answer the question the widget exists to ask, so
          // they sit above the snapshot list rather than under it.
          Column {
            width: column.width
            spacing: Style.space(4)
            visible: root.fixItems.length > 0

            PanelSectionHeader {
              text: "NEEDS FIXING"
              foreground: root.urgent
              fontFamily: root.fontFamily
            }

            Repeater {
              model: root.fixItems
              Loader {
                required property var modelData
                width: column.width
                sourceComponent: fixComponent
                onLoaded: {
                  item.entry = modelData
                  item.width = column.width
                }
              }
            }
          }

          Repeater {
            model: snapshots.configs
            ConfigSection {
              required property var modelData
              width: column.width
              config: modelData
            }
          }
        }
      }

      Column {
        id: footerColumn
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Style.space(6)

        PanelSeparator { foreground: root.foreground }

        ActionRow {
          width: parent.width
          kind: "create"
          label: "Create a snapshot now"
          hint: snapshots.canElevate
            ? "names it, snapshots every config, and reports back here"
            : "opens a terminal — " + snapshots.elevateBlockedReason
        }

        ActionRow {
          width: parent.width
          kind: "restore"
          label: "Restore from a snapshot…"
          // The one thing that still leaves the panel, and the row says so
          // rather than letting the terminal be a surprise.
          hint: "opens the restore tool in a terminal"
          destructive: true
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: "enter browse · y copy · x delete · c create · " + (snapshots.canRestoreKernels ? "shift+K kernels · " : "") + "shift+R restore"
          color: Qt.darker(root.dim, 1.15)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      ConfirmDialog {
        id: confirmDialog
        anchors.fill: parent
        z: 10
        opened: root.confirming
        focus: root.confirming
        Keys.onPressed: function(event) {
          if (confirmDialog.handleKey(event)) event.accepted = true
        }
        message: root.confirmMessage
        confirmText: root.confirmAction
        foreground: root.foreground
        fontFamily: root.fontFamily
        onCanceled: root.cancelConfirm()
        onConfirmed: root.acceptConfirm()
      }

      // The create form. A snapshot with no label is a row that says only when
      // it happened, so the description is asked for here rather than being
      // fixed at the Omarchy version the way `omarchy-snapshot create` fixes it.
      Item {
        id: createDialog
        anchors.fill: parent
        z: 11
        visible: root.createOpen
        focus: root.createOpen

        // PanelKeyCatcher does not accept the key that reaches onTextKey, so
        // the `c` that opens this form is still travelling when the form
        // appears and lands in the field as its first character. Take focus
        // and clear on a one-shot timer instead: it runs after that event is
        // done being delivered, which the callLater it replaces did not.
        onVisibleChanged: if (visible) focusTimer.restart()

        Timer {
          id: focusTimer
          interval: 20
          repeat: false
          onTriggered: {
            createField.text = ""
            root.createDescription = ""
            createField.forceActiveFocus()
          }
        }

        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) { root.createOpen = false; event.accepted = true }
        }

        Rectangle {
          anchors.fill: parent
          color: Util.alpha(Color.background, 0.7)
          MouseArea { anchors.fill: parent; onClicked: root.createOpen = false }

          BorderSurface {
            id: createCard
            width: Math.min(parent.width - Style.space(32), Style.space(370))
            height: createCard.contentTopInset + createCard.contentBottomInset + createColumn.implicitHeight
            anchors.centerIn: parent
            color: Color.background
            borderSpec: Border.flat(Color.accent, Style.normalBorderWidth)
            padding: Style.space(18)
            radius: Style.cornerRadius

            MouseArea { anchors.fill: parent; onClicked: {} }

            Column {
              id: createColumn
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.topMargin: createCard.contentTopInset
              anchors.leftMargin: createCard.contentLeftInset
              anchors.rightMargin: createCard.contentRightInset
              spacing: Style.space(12)

              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: "Create a snapshot"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
              }

              TextField {
                id: createField
                width: parent.width
                foreground: root.foreground
                placeholderText: "Description — blank uses the Omarchy version"
                // Deliberately unbound: a TextField the user types into drops
                // a binding on `text`, so the field owns its own contents and
                // the panel reads them back on submit.
                onTextChanged: root.createDescription = text
                onAccepted: root.submitCreate()
                Keys.onEscapePressed: function(event) { root.createOpen = false; event.accepted = true }
              }

              Dropdown {
                width: parent.width
                label: "Config"
                fontFamily: root.fontFamily
                value: root.createConfig
                options: {
                  var opts = [{ value: "", label: "All configs" }]
                  ;(snapshots.configs || []).forEach(function(c) {
                    opts.push({ value: c.name, label: c.name + "  " + c.subvolume })
                  })
                  return opts
                }
                onChanged: function(v) { root.createConfig = v }
              }

              Row {
                anchors.right: parent.right
                spacing: Style.space(10)

                DialogButton {
                  text: "Cancel"
                  onActivated: root.createOpen = false
                }

                DialogButton {
                  text: "Create"
                  emphasised: true
                  onActivated: root.submitCreate()
                }
              }
            }
          }
        }
      }

      // What the action printed. This is the terminal window the widget used
      // to open, minus the window: same output, same exit status, in the panel
      // that asked for it — and it stays put after the command exits so a
      // refusal can actually be read.
      Item {
        id: outputConsole
        anchors.fill: parent
        z: 12
        visible: root.outputOpen
        focus: root.outputOpen

        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.outputOpen = false
            event.accepted = true
          }
        }

        Rectangle {
          anchors.fill: parent
          color: Util.alpha(Color.background, 0.85)
          MouseArea { anchors.fill: parent; onClicked: root.outputOpen = false }

          BorderSurface {
            id: outputCard
            width: parent.width - Style.space(20)
            height: parent.height - Style.space(20)
            anchors.centerIn: parent
            color: Color.background
            borderSpec: Border.flat(snapshots.actionFailed ? root.urgent : Color.accent, Style.normalBorderWidth)
            padding: Style.space(14)
            radius: Style.cornerRadius

            MouseArea { anchors.fill: parent; onClicked: {} }

            Text {
              id: outputTitle
              textFormat: Text.PlainText
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.topMargin: outputCard.contentTopInset
              anchors.leftMargin: outputCard.contentLeftInset
              anchors.rightMargin: outputCard.contentRightInset
              text: snapshots.actionLabel
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              elide: Text.ElideRight
            }

            Text {
              id: outputState
              textFormat: Text.PlainText
              anchors.top: outputTitle.bottom
              anchors.topMargin: Style.space(2)
              anchors.left: outputTitle.left
              anchors.right: outputTitle.right
              text: {
                if (snapshots.actionRunning) return "running…"
                if (!snapshots.actionComplete) return ""
                if (snapshots.actionExit === 0) return "finished"
                if (snapshots.actionExit === 126) return "authorisation declined"
                if (snapshots.actionExit === 127) return "pkexec could not authorise this — is a polkit agent running?"
                return "failed — exit " + snapshots.actionExit
              }
              color: snapshots.actionFailed ? root.urgent : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Flickable {
              id: outputFlick
              anchors.top: outputState.bottom
              anchors.topMargin: Style.space(10)
              anchors.bottom: outputButtons.top
              anchors.bottomMargin: Style.space(10)
              anchors.left: outputTitle.left
              anchors.right: outputTitle.right
              contentWidth: width
              contentHeight: outputText.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

              // Follow the tail while it runs, the way watching a terminal did.
              onContentHeightChanged: if (snapshots.actionRunning)
                contentY = Math.max(0, contentHeight - height)

              Text {
                id: outputText
                textFormat: Text.PlainText
                width: outputFlick.width
                text: snapshots.actionOutput === "" ? "(no output yet)" : snapshots.actionOutput
                color: snapshots.actionOutput === "" ? root.dim : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
              }
            }

            Row {
              id: outputButtons
              anchors.right: outputTitle.right
              anchors.bottom: parent.bottom
              anchors.bottomMargin: outputCard.contentBottomInset
              spacing: Style.space(10)

              // pkexec had nothing to authenticate with, or was told no. The
              // command is still the command, so offer the way that has always
              // worked rather than leaving a dead end.
              DialogButton {
                visible: snapshots.actionNeedsTerminal
                text: "Run in a terminal"
                onActivated: {
                  snapshots.runFallbackInTerminal()
                  root.outputOpen = false
                }
              }

              DialogButton {
                text: snapshots.actionRunning ? "Hide" : "Close"
                emphasised: true
                onActivated: root.outputOpen = false
              }
            }
          }
        }
      }
    }
  }

  // ------------------------------------------------------------ components

  component ConfigSection: Column {
    id: section
    property var config: null

    readonly property var rows: Model.itemsForConfig(root.items, config ? config.name : "")
    readonly property int hidden: Model.hiddenCount(config, snapshots.snapshotsPerConfig)

    spacing: Style.space(8)

    PanelSectionHeader {
      text: (section.config ? section.config.name.toUpperCase() : "") +
            (section.config ? "  " + section.config.subvolume : "")
      foreground: root.foreground
      fontFamily: root.fontFamily
    }

    // Two lines rather than one long row: at panel width a single line elides
    // away exactly the retention numbers it exists to show.
    Column {
      width: parent.width
      spacing: Style.space(2)

      Text {
        textFormat: Text.PlainText
        width: parent.width
        visible: text !== ""
        text: section.config ? Model.configMeta(section.config, snapshots.status.now) : ""
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        visible: text !== ""
        text: {
          if (!section.config) return ""
          var bits = []
          var policy = Model.configPolicy(section.config)
          if (policy) bits.push(policy)
          var usage = Model.usageText(section.config)
          if (usage) bits.push(usage)
          return bits.join(" · ")
        }
        color: Qt.darker(root.dim, 1.15)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }

    Column {
      width: parent.width
      spacing: Style.space(4)

      Repeater {
        model: section.rows
        Loader {
          required property var modelData
          width: section.width
          sourceComponent: modelData.kind === "grant" ? grantComponent : snapshotComponent
          onLoaded: {
            item.entry = modelData
            item.width = section.width
          }
        }
      }
    }

    Text {
      textFormat: Text.PlainText
      visible: section.hidden > 0
      text: "+ " + section.hidden + " older"
      color: Qt.darker(root.dim, 1.15)
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  Component {
    id: snapshotComponent

    CursorSurface {
      id: snapRow
      property var entry: null

      hasCursor: root.cursorActive && entry && root.selectedIndex === entry.navIndex
      foreground: root.foreground
      implicitHeight: snapContent.implicitHeight + Style.space(8)

      onEntryChanged: if (entry) root.registerRow(entry.navIndex, snapRow)

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onEntered: {
          root.cursorActive = true
          if (snapRow.entry) root.selectedIndex = snapRow.entry.navIndex
        }
        onClicked: function(mouse) {
          if (mouse.button === Qt.RightButton) snapshots.copyPath(snapRow.entry)
          else snapshots.browse(snapRow.entry)
        }
      }

      Row {
        id: snapContent
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Style.space(8)
        anchors.rightMargin: Style.space(8)
        spacing: Style.space(10)

        Text {
          textFormat: Text.PlainText
          text: snapRow.entry ? "#" + snapRow.entry.number : ""
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          width: Style.space(38)
        }

        Column {
          width: parent.width - Style.space(38) - Style.space(70) - Style.space(20)
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            width: parent.width
            text: snapRow.entry ? Model.clockText(snapRow.entry.epoch) : ""
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            width: parent.width
            text: snapRow.entry ? Model.snapshotDetail(snapRow.entry) : ""
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }
        }

        Text {
          textFormat: Text.PlainText
          width: Style.space(70)
          horizontalAlignment: Text.AlignRight
          text: snapRow.entry ? Model.relativeAge(snapshots.status.now - snapRow.entry.epoch) : ""
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }

  Component {
    id: grantComponent

    CursorSurface {
      id: grantRow
      property var entry: null

      hasCursor: root.cursorActive && entry && root.selectedIndex === entry.navIndex
      foreground: root.foreground
      implicitHeight: grantContent.implicitHeight + Style.space(10)

      onEntryChanged: if (entry) root.registerRow(entry.navIndex, grantRow)

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: {
          root.cursorActive = true
          if (grantRow.entry) root.selectedIndex = grantRow.entry.navIndex
        }
        onClicked: if (grantRow.entry) root.askGrant(grantRow.entry.config)
      }

      Column {
        id: grantContent
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Style.space(8)
        anchors.rightMargin: Style.space(8)
        spacing: Style.space(2)

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: "Needs read access"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          // Say why rather than just that it failed: snapper is doing exactly
          // what it was configured to do, and the fix is one config setting.
          text: "snapper only shows this config to users in its ALLOW_USERS. Enter to grant read access."
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }
    }
  }

  Component {
    id: fixComponent

    CursorSurface {
      id: fixRow
      property var entry: null

      hasCursor: root.cursorActive && entry && root.selectedIndex === entry.navIndex
      foreground: root.urgent
      implicitHeight: fixContent.implicitHeight + Style.space(10)

      onEntryChanged: if (entry) root.registerRow(entry.navIndex, fixRow)

      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: {
          root.cursorActive = true
          if (fixRow.entry) root.selectedIndex = fixRow.entry.navIndex
        }
        onClicked: snapshots.fixIssue(fixRow.entry)
      }

      Column {
        id: fixContent
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Style.space(8)
        anchors.rightMargin: Style.space(8)
        spacing: Style.space(2)

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: fixRow.entry ? fixRow.entry.text : ""
          color: root.levelColor(fixRow.entry ? fixRow.entry.level : "warn")
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          // Name the command rather than the outcome: this row runs something
          // as root, and what it runs should not be a surprise.
          text: {
            if (!fixRow.entry) return ""
            if (fixRow.entry.unit) return "Enter to run: systemctl enable --now " + fixRow.entry.unit
            if (fixRow.entry.cleanupConfig) return "Enter to run: snapper -c " + fixRow.entry.cleanupConfig + " cleanup number"
            return ""
          }
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          // Wrapped, not elided: this is the command about to run as root, and
          // a unit name cut off mid-word is the half that matters.
          wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }
      }
    }
  }

  // The confirm dialog's button, reused so the create form and the console do
  // not each invent their own.
  component DialogButton: BorderSurface {
    id: dialogButton
    property string text: ""
    property bool emphasised: false
    signal activated()

    width: Style.space(112)
    height: Style.space(34)
    color: dialogButtonArea.containsMouse ? Util.alpha(root.foreground, 0.08) : "transparent"
    borderSpec: Border.flat(dialogButton.emphasised ? Color.accent : Util.alpha(root.foreground, 0.38),
                            Style.normalBorderWidth)
    radius: 0

    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      text: dialogButton.text
      color: dialogButton.emphasised ? Color.accent : root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }

    MouseArea {
      id: dialogButtonArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: dialogButton.activated()
    }
  }

  component ActionRow: CursorSurface {
    id: actionRow
    property string kind: ""
    property string label: ""
    property string hint: ""
    property bool destructive: false

    readonly property var entry: Model.itemOfKind(root.items, kind)

    hasCursor: root.cursorActive && entry && root.selectedIndex === entry.navIndex
    foreground: destructive ? root.urgent : root.foreground
    implicitHeight: actionContent.implicitHeight + Style.space(10)

    onEntryChanged: if (entry) root.registerRow(entry.navIndex, actionRow)

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: {
        root.cursorActive = true
        if (actionRow.entry) root.selectedIndex = actionRow.entry.navIndex
      }
      onClicked: {
        if (actionRow.kind === "create") root.openCreate()
        else if (actionRow.kind === "restore") root.askRestore()
      }
    }

    Column {
      id: actionContent
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(8)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(2)

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: actionRow.label
        color: actionRow.destructive ? root.urgent : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        text: actionRow.hint
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }
  }
}
