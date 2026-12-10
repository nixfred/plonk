import QtQuick
import Quickshell.Io

Item {
  id: root

  property var manifest: null
  // Omarchy 4.0.4+ strips __sourceDir from third-party manifests, so fall
  // back to this file's own location: plonk ships next to Service.qml.
  readonly property string ownPlonkPath: {
    var url = Qt.resolvedUrl("plonk").toString()
    return url.indexOf("file://") === 0 ? decodeURIComponent(url.slice(7)) : ""
  }
  readonly property string plonkPath: manifest && manifest.__sourceDir
    ? manifest.__sourceDir + "/plonk"
    : ownPlonkPath
  property int lastExitCode: -1
  property bool destroying: false

  function startWatcher() {
    if (!root.destroying && root.plonkPath !== "" && !watcher.running)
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
        if (line !== "")
          console.warn(line)
      }
    }
    onExited: function(exitCode) {
      root.lastExitCode = exitCode
      if (!root.destroying && root.plonkPath !== "")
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
