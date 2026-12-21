import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// Reads snapshot state on a timer and exposes it as properties, and runs the
// actions the panel offers.
//
// Privileged work goes through pkexec and one helper script rather than a
// terminal: the authentication is the desktop's own, the command runs where
// the panel can read its output, and the result — including snapper's refusals,
// which are the interesting part — lands back in the panel that asked for it.
// A terminal is still the fallback when pkexec is unavailable, and still the
// only way to run the limine restore tool, which is interactive.
Item {
  id: root

  property var settings: ({})

  property var status: Model.emptyStatus()
  property var healthInfo: ({ level: "ok", headline: "Reading snapshots…", issues: [] })
  property bool refreshing: false
  property bool everLoaded: false
  property string lastError: ""
  property string actionStatus: ""

  readonly property string level: healthInfo.level
  readonly property string headline: healthInfo.headline
  readonly property var issues: healthInfo.issues
  readonly property var configs: status.configs
  readonly property int totalSnapshots: Model.totalSnapshots(status)
  readonly property bool snapperMissing: everLoaded && !status.ok
  readonly property bool busy: statusProcess.running

  readonly property int refreshIntervalSec: intSetting("refreshIntervalSec", 120, 30, 3600)
  readonly property int snapshotsPerConfig: intSetting("snapshotsPerConfig", 5, 1, 50)
  readonly property bool showCount: setting("showCount", true) === true
  readonly property var navItems: Model.navItems(status, snapshotsPerConfig, issues)

  readonly property string currentUser: status.user || Quickshell.env("USER")
  // Blank until the first read lands, so the bar does not flash a zero.
  readonly property string barCountText: everLoaded && status.ok ? String(totalSnapshots) : ""

  // A plugin cannot lean on OMARCHY_PATH the way a bundled one does, so resolve
  // the helpers next to this QML file instead.
  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property string helperPath: pluginDir + "/bin/omarchy-snapshots-status"
  readonly property string adminPath: pluginDir + "/bin/omarchy-snapshots-admin"

  property string _statusOutput: ""

  signal actionLaunched(string label)
  signal actionStarted(string label)
  signal actionFinished(int exitCode)

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  function refresh() {
    if (statusProcess.running) return
    _statusOutput = ""
    refreshing = true
    statusProcess.command = ["bash", helperPath]
    statusProcess.running = true
  }

  function applyStatus(raw) {
    var parsed = Model.parseStatus(raw)
    status = parsed
    healthInfo = Model.health(parsed)
    everLoaded = true
    lastError = parsed.ok ? "" : (parsed.error || "")
  }

  function configByName(name) {
    for (var i = 0; i < configs.length; i++) {
      if (configs[i].name === name) return configs[i]
    }
    return null
  }

  function unreadableConfigs() {
    return configs.filter(function(c) { return !c.readable })
  }

  // ------------------------------------------------------------- elevation

  readonly property var tools: status.tools || Model.emptyTools()

  // Three things have to hold before a button may run something as root:
  // pkexec exists to ask the desktop for authorisation, the helper is present,
  // and nobody but this user can rewrite the file pkexec is about to run as
  // root. The last one is why the status helper reports the mode: pkexec runs
  // a program from the user's home, and a group-writable copy of it would be a
  // root shell for whoever could write it.
  readonly property bool canElevate: tools.pkexec === true
    && tools.adminPresent === true
    && tools.adminSafe === true
    && tools.adminPath === adminPath

  readonly property string elevateBlockedReason: {
    if (canElevate) return ""
    if (tools.adminPresent !== true) return "the helper script is missing"
    if (tools.adminSafe !== true) return "the helper script is writable by other users"
    if (tools.adminPath !== adminPath) return "the helper script is not where the panel expects it"
    if (tools.pkexec !== true) return "pkexec is not installed"
    return "privileged actions are unavailable"
  }

  readonly property string kernelsUnavailable: status.boot.backend === "systemd-boot"
    ? "Not needed on systemd-boot — each snapshot's boot entry has its own kernel"
    : "limine-snapper-restore is not installed"
  readonly property bool canRestoreKernels: tools.limineRestore === true

  // The action currently running, and what it has printed so far. The panel
  // shows this in place of the terminal window it replaces.
  property string actionLabel: ""
  property string actionOutput: ""
  property int actionExit: 0
  property bool actionComplete: false
  // The same action written as a shell command, kept so a declined or
  // impossible authentication can still be handed to a terminal rather than
  // leaving the panel as the only way to do something it just failed to do.
  property string fallbackCommand: ""

  readonly property bool actionRunning: adminProcess.running
  readonly property bool actionFailed: actionComplete && actionExit !== 0
  // pkexec's own codes, not the helper's: 126 is a refused or dismissed
  // authorisation, 127 is pkexec failing to authenticate at all — most often a
  // session with no polkit agent running to ask.
  readonly property bool actionNeedsTerminal: actionComplete && (actionExit === 126 || actionExit === 127)

  readonly property int _maxOutputLines: 200

  function appendOutput(line) {
    var text = Model.sanitize(line)
    if (text === "") return
    var lines = actionOutput === "" ? [] : actionOutput.split("\n")
    lines.push(text)
    if (lines.length > _maxOutputLines) lines = lines.slice(lines.length - _maxOutputLines)
    actionOutput = lines.join("\n")
  }

  function runAdmin(argv, label) {
    if (adminProcess.running) {
      actionStatus = "Another action is still running"
      actionStatusTimer.restart()
      return
    }

    var asCommand = "sudo " + Model.shellJoin([adminPath].concat(argv))
    if (!canElevate) {
      // No usable pkexec path, so do what the widget did before rather than
      // refusing: hand the identical command to a terminal.
      runInTerminal(asCommand, label + " (in a terminal — " + elevateBlockedReason + ")")
      return
    }

    fallbackCommand = asCommand
    actionLabel = label
    actionOutput = ""
    actionExit = 0
    actionComplete = false
    actionStatus = label + "…"
    actionStatusTimer.stop()
    adminProcess.command = ["pkexec", adminPath].concat(argv)
    adminProcess.running = true
    actionStarted(label)
  }

  // Offered after pkexec could not authenticate: the same command, in the
  // terminal that has always been able to run it.
  function runFallbackInTerminal() {
    if (fallbackCommand === "") return
    runInTerminal(fallbackCommand, actionLabel + " in a terminal…")
    actionComplete = false
    actionOutput = ""
  }

  function clearAction() {
    actionLabel = ""
    actionOutput = ""
    actionExit = 0
    actionComplete = false
    fallbackCommand = ""
  }

  // The one command that cannot come inside: limine's restore tool is an
  // interactive picker that ends by offering to reboot, so it gets a real
  // terminal. Also the fallback for everything else when pkexec is missing.
  function runInTerminal(command, label) {
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", command])
    actionStatus = label
    actionStatusTimer.restart()
    actionLaunched(label)
    settleTimer.restart()
  }

  // ------------------------------------------------------------- actions

  // Mirrors `omarchy-snapshot create`: every config, cleanup afterwards, and
  // the Omarchy version as the description unless one was typed.
  function createSnapshot(description, configName) {
    var argv = ["create", String(description === undefined || description === null ? "" : description)]
    if (configName) argv.push(configName)
    runAdmin(argv, configName ? "Creating a snapshot of " + configName : "Creating a snapshot")
  }

  function restore() {
    runInTerminal("omarchy-snapshot restore", "Opened the restore tool…")
  }

  // Copies one snapshot's kernel and initramfs back into /boot. Unlike a
  // restore it changes no subvolume and reboots nothing, which is what makes
  // it the part of the restore tool that can live in the panel.
  function restoreKernels(number) {
    if (!(number > 0)) return
    if (!canRestoreKernels) {
      actionStatus = kernelsUnavailable
      actionStatusTimer.restart()
      return
    }
    runAdmin(["restore-kernels", String(number)], "Restoring kernels from snapshot " + number)
  }

  // snapper's own mechanism for letting a user read a config: add them to
  // ALLOW_USERS and let SYNC_ACL put an ACL on the .snapshots directory. Once
  // it is set, this widget needs no privilege at all to read that config.
  function grantReadAccess(configName) {
    if (!configName) return
    runAdmin(["grant", configName, currentUser], "Granting read access to " + configName)
  }

  // Deleting needs no privilege for a config this user is allowed to work with,
  // so the common case runs in place and reports failures in the panel.
  function canModify(configName) {
    return Model.allowsUser(configByName(configName), currentUser)
  }

  function deleteSnapshot(configName, number) {
    if (!configName || !(number > 0) || deleteProcess.running) return
    if (!canModify(configName)) {
      runAdmin(["delete", configName, String(number)], "Deleting snapshot " + number)
      return
    }
    actionStatus = "Deleting snapshot " + number + "…"
    deleteProcess.command = ["snapper", "-c", configName, "delete", "--", String(number)]
    deleteProcess.running = true
  }

  // enable --now rather than start: a timer that comes back only until the next
  // reboot has not been repaired, and the panel would go green on a machine
  // still one reboot away from taking no snapshots.
  function enableUnit(unitName) {
    if (!unitName) return
    if (unitName === "omarchy-boot-sync.service") {
      runAdmin(["unit", unitName], "Publishing boot entries")
      return
    }
    runAdmin(["unit", unitName], "Enabling " + unitName)
  }

  function runCleanup(configName) {
    if (!configName) return
    runAdmin(["cleanup", configName, "number"], "Running cleanup on " + configName)
  }

  // The repair a "fix" row offers, chosen by which fault produced the row.
  function fixIssue(item) {
    if (!item) return
    if (item.unit) enableUnit(item.unit)
    else if (item.cleanupConfig) runCleanup(item.cleanupConfig)
  }

  function browse(row) {
    if (!row || !row.path) return
    Quickshell.execDetached(["uwsm-app", "--", "xdg-open", row.path])
    actionStatus = "Opened snapshot " + row.number
    actionStatusTimer.restart()
  }

  function copyPath(row) {
    if (!row || !row.path) return
    Quickshell.execDetached(["wl-copy", "--", row.path])
    actionStatus = "Copied " + row.path
    actionStatusTimer.restart()
  }

  Timer {
    id: refreshTimer
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  // Work handed to a terminal lands seconds after the command is handed over,
  // so re-read a few times rather than waiting out the whole refresh interval.
  // Actions run through pkexec refresh on exit instead and never need this.
  Timer {
    id: settleTimer
    property int ticks: 0
    interval: 4000
    repeat: true
    running: false
    onRunningChanged: if (running) ticks = 0
    onTriggered: {
      ticks += 1
      root.refresh()
      if (ticks >= 5) running = false
    }
  }

  Timer {
    id: actionStatusTimer
    interval: 3000
    repeat: false
    onTriggered: root.actionStatus = ""
  }

  // Everything privileged, running where its output can be read. Both streams
  // are parsed by line so the panel fills in as the command works rather than
  // sitting blank until it exits — snapper's per-config progress during a
  // create is the whole reason the old terminal was worth watching.
  Process {
    id: adminProcess
    running: false
    command: []
    stdout: SplitParser { onRead: function(line) { root.appendOutput(line) } }
    stderr: SplitParser { onRead: function(line) { root.appendOutput(line) } }
    onExited: function(exitCode) {
      root.actionExit = exitCode
      root.actionComplete = true
      if (exitCode === 0) {
        root.actionStatus = root.actionLabel + " — done"
        actionStatusTimer.restart()
      } else if (exitCode === 126) {
        root.actionStatus = "Authorisation was declined"
      } else if (exitCode === 127) {
        root.actionStatus = "pkexec could not authorise this — is a polkit agent running?"
      } else {
        root.actionStatus = root.actionLabel + " failed"
      }
      root.refresh()
      root.actionFinished(exitCode)
    }
  }

  Process {
    id: deleteProcess
    running: false
    command: []
    stdout: StdioCollector { id: deleteStdout; waitForEnd: true }
    stderr: StdioCollector { id: deleteStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.actionStatus = "Snapshot deleted"
      } else {
        // snapper refuses to delete the active or default snapshot, and says so
        // clearly enough to show verbatim.
        var why = Model.sanitize(deleteStderr.text || deleteStdout.text)
        root.actionStatus = why || "Could not delete that snapshot"
      }
      actionStatusTimer.restart()
      root.refresh()
    }
  }

  Process {
    id: statusProcess
    running: false
    command: []
    stdout: StdioCollector { id: statusStdout; waitForEnd: true; onStreamFinished: root._statusOutput = text }
    stderr: StdioCollector { id: statusStderr; waitForEnd: true }
    onExited: function(exitCode) {
      root.refreshing = false
      var out = String(statusStdout.text || root._statusOutput || "")
      if (out.trim() !== "") {
        root.applyStatus(out)
        return
      }
      // The helper reports its own failures as JSON, so an empty stdout means it
      // could not run at all.
      root.everLoaded = true
      root.lastError = Model.sanitize(statusStderr.text) || ("Could not run " + root.helperPath)
      root.healthInfo = { level: "critical", headline: root.lastError, issues: [{ level: "critical", text: root.lastError }] }
    }
  }
}
