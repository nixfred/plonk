import QtQuick
import Quickshell.Io

Item {
  id: root

  property var manifest: null
  // Omarchy 4.0.4+ strips __sourceDir from third-party manifests, so fall
  // back to this file's own location: plonk ships next to Service.qml.
  readonly property string ownPlonkPath: {
    var url = Qt.resolvedUrl("plonk").toString()
    if (url.indexOf("file://") === 0)
      return decodeURIComponent(url.slice(7))
    if (url.charAt(0) === "/")
      return url
    console.warn("plonk: cannot resolve binary path from", url)
    return ""
  }
  readonly property string plonkPath: manifest && manifest.__sourceDir
    ? manifest.__sourceDir + "/plonk"
    : ownPlonkPath
  property int lastExitCode: -1
  property bool destroying: false
  // Mirror plonk.service StartLimitBurst=3 / StartLimitIntervalSec=120 so a
  // broken environment cannot spin forever in a 5s restart loop.
  property var restartTimestamps: []
  property bool restartHalted: false

  function startWatcher() {
    if (!root.destroying && !root.restartHalted && root.plonkPath !== "" && !watcher.running)
      watcher.running = true
  }

  onPlonkPathChanged: startWatcher()
  Component.onCompleted: startWatcher()
  Component.onDestruction: {
    root.destroying = true
    restartTimer.stop()
    watcher.running = false
    compactProcess.running = false
  }

  Process {
    id: watcher
    command: root.plonkPath === ""
      ? []
      : ["setpriv", "--pdeathsig", "TERM", root.plonkPath, "--watch"]
    stderr: SplitParser {
      onRead: function(line) {
        // Watch mode sends both progress and errors to stderr. Keep normal
        // work out of the shell's warning stream without hiding failures.
        if (line === "") return
        if (/^plonk: (plonked workspace |holding workspace |released workspace |rescued |carried title |dropped title |workspace \d+ emptied under you;|using Hyprland instance |already watching$)/.test(line))
          console.debug(line)
        else
          console.warn(line)
      }
    }
    onExited: function(exitCode) {
      root.lastExitCode = exitCode
      if (root.destroying || root.plonkPath === "") return
      // Exit 0 (e.g. another watcher already holds the lock) stops cleanly.
      if (exitCode === 0) return
      var now = Date.now()
      var recent = []
      for (let i = 0; i < root.restartTimestamps.length; i++) {
        if (now - root.restartTimestamps[i] < 120000)
          recent.push(root.restartTimestamps[i])
      }
      recent.push(now)
      root.restartTimestamps = recent
      // The initial launch counts toward the three attempts too.
      if (recent.length >= 3) {
        root.restartHalted = true
        console.error("plonk: watcher failed too many times in 120s; stopping restarts (last exit " + exitCode + ")")
        return
      }
      restartTimer.restart()
    }
  }

  Timer {
    id: restartTimer
    interval: 5000
    repeat: false
    onTriggered: root.startWatcher()
  }

  Process {
    id: compactProcess
    command: root.plonkPath === "" ? [] : [root.plonkPath]
  }

  IpcHandler {
    target: "plonk"

    function status(): string {
      return JSON.stringify({
        watching: watcher.running,
        compacting: compactProcess.running,
        lastExitCode: root.lastExitCode
      })
    }

    function compact(): string {
      if (root.plonkPath === "") return "unavailable"
      if (compactProcess.running) return "busy"
      compactProcess.running = true
      return "started"
    }
  }
}
