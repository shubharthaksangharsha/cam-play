import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui

Item {
  id: root

  property var shell: null
  property var manifest: null
  property bool opened: false

  readonly property string py: Quickshell.env("HOME") + "/.config/omarchy/plugins/cam.play/cam_play.py"
  readonly property color fg: Color.menu.text
  readonly property color muted: Util.alpha(Color.menu.text, 0.62)
  readonly property color faint: Util.alpha(Color.menu.text, 0.12)
  readonly property color accent: Color.accent
  readonly property color cardBg: Color.menu.background
  readonly property color scrim: Color.menu.scrim
  readonly property int cornerRadius: Style.cornerRadius
  readonly property string fontFamily: Style.font.menuFamily

  property var devices: []
  property string selectedDevice: ""
  property var controlsList: []
  property var ctrlMap: ({})
  property int ctrlRev: 0

  property bool previewEnabled: true
  property string notice: ""
  property bool noticeError: false
  property string activeTab: "all" // all | framing | image | exposure

  // Throttled live control queue
  property var pendingCtrls: ({})
  property bool settingBusy: false

  component SliderRow: Item {
    id: srow
    property string ctrlName: ""
    property string label: ""
    property string valueText: ""
    property real from: 0
    property real to: 100
    property real step: 1
    property real value: 0
    property bool dimmed: false
    signal liveChanged(real next)

    implicitHeight: Style.space(34)
    Layout.fillWidth: true
    opacity: dimmed ? 0.45 : 1.0

    function snap(next) {
      var lo = Math.max(srow.from, Math.min(srow.to, next))
      if (srow.step <= 0) return Math.round(lo)
      var snapped = srow.from + Math.round((lo - srow.from) / srow.step) * srow.step
      snapped = Math.max(srow.from, Math.min(srow.to, snapped))
      return Math.round(snapped)
    }

    function setFromX(x) {
      var span = Math.max(1, track.width)
      var ratio = Math.max(0, Math.min(1, x / span))
      var next = snap(srow.from + ratio * (srow.to - srow.from))
      if (next !== srow.value) {
        srow.liveChanged(next)
      }
    }

    Text {
      id: lbl
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(116)
      text: srow.label
      color: root.fg
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }

    Rectangle {
      id: track
      anchors.left: lbl.right
      anchors.leftMargin: Style.space(8)
      anchors.right: valLbl.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      height: Style.space(4)
      radius: height / 2
      color: Util.alpha(root.fg, 0.16)

      Rectangle {
        width: Math.max(height, (srow.value - srow.from) / Math.max(1, srow.to - srow.from) * parent.width)
        height: parent.height
        radius: parent.radius
        color: root.accent
      }

      Rectangle {
        width: Style.space(14)
        height: Style.space(14)
        radius: width / 2
        color: root.accent
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(0, Math.min(parent.width - width, (srow.value - srow.from) / Math.max(1, srow.to - srow.from) * parent.width - width / 2))
      }

      MouseArea {
        anchors.fill: parent
        anchors.margins: -Style.space(8)
        preventStealing: true
        onPressed: function(mouse) { srow.setFromX(mouse.x) }
        onPositionChanged: function(mouse) { if (pressed) srow.setFromX(mouse.x) }
        onReleased: function(mouse) { srow.setFromX(mouse.x) }
      }
    }

    Text {
      id: valLbl
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(52)
      horizontalAlignment: Text.AlignRight
      text: srow.valueText !== "" ? srow.valueText : String(Math.round(srow.value))
      color: root.muted
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  component Chip: Rectangle {
    id: chip
    property string caption: ""
    property bool active: false
    property bool accented: false
    signal clicked()
    implicitHeight: Style.space(30)
    implicitWidth: chipText.implicitWidth + Style.space(20)
    radius: root.cornerRadius
    opacity: enabled ? 1 : 0.38
    color: {
      if (chip.accented || chip.active) return root.accent
      return chipArea.containsMouse ? Util.alpha(root.accent, 0.28) : root.faint
    }
    Text {
      id: chipText
      anchors.centerIn: parent
      text: chip.caption
      color: (chip.active || chip.accented) ? root.cardBg : root.fg
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      font.bold: chip.accented || chip.active
    }
    MouseArea {
      id: chipArea
      anchors.fill: parent
      hoverEnabled: true
      enabled: chip.enabled
      onClicked: chip.clicked()
    }
  }

  function open(payloadJson) {
    root.opened = true
    root.notice = ""
    root.noticeError = false
    root.previewEnabled = true
    loadState(root.selectedDevice)
  }

  function close() {
    root.opened = false
    camera.active = false
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "cam.play")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function loadState(device) {
    var arg = device ? JSON.stringify({ device: device }) : "{}"
    loadProc.command = ["python3", root.py, "api", "get", arg]
    loadProc.running = false
    loadProc.running = true
  }

  function applyStateData(data) {
    if (!data || !data.ok) {
      root.notice = (data && data.error) ? data.error : "Failed to read camera controls"
      root.noticeError = true
      return
    }
    root.devices = data.devices || []
    root.selectedDevice = data.selected || ""
    root.controlsList = data.controls || []
    var m = ({})
    for (var i = 0; i < root.controlsList.length; i++) {
      var c = root.controlsList[i]
      m[c.name] = c
    }
    root.ctrlMap = m
    root.ctrlRev += 1
    syncCameraDevice()
  }

  function ctrl(name) {
    var _ = root.ctrlRev
    return root.ctrlMap[name] || null
  }

  function hasCtrl(name) {
    return !!ctrl(name)
  }

  function queueCtrl(name, value) {
    var next = Object.assign({}, root.pendingCtrls)
    next[name] = Math.round(value)
    root.pendingCtrls = next

    // Optimistic local update so UI stays instant
    if (root.ctrlMap[name]) {
      var m = Object.assign({}, root.ctrlMap)
      var item = Object.assign({}, m[name])
      item.value = Math.round(value)
      if (name === "white_balance_temperature") m["white_balance_automatic"] = Object.assign({}, m["white_balance_automatic"], { value: 0 })
      if (name === "focus_absolute") m["focus_automatic_continuous"] = Object.assign({}, m["focus_automatic_continuous"], { value: 0 })
      if (name === "exposure_time_absolute" && m["auto_exposure"]) m["auto_exposure"] = Object.assign({}, m["auto_exposure"], { value: 1 })
      m[name] = item
      root.ctrlMap = m
      root.ctrlRev += 1
    }

    if (!flushTimer.running) flushTimer.start()
  }

  function flushPending() {
    if (root.settingBusy || !root.selectedDevice) return
    var keys = Object.keys(root.pendingCtrls)
    if (keys.length === 0) return
    var batch = root.pendingCtrls
    root.pendingCtrls = ({})
    root.settingBusy = true
    setProc.command = ["python3", root.py, "api", "set", JSON.stringify({ device: root.selectedDevice, controls: batch })]
    setProc.running = false
    setProc.running = true
  }

  function runAction(cmd) {
    if (!root.selectedDevice) return
    actionProc.command = ["python3", root.py, "api", cmd, JSON.stringify({ device: root.selectedDevice })]
    actionProc.running = false
    actionProc.running = true
  }

  function syncCameraDevice() {
    if (!root.opened || !root.previewEnabled || !root.selectedDevice) {
      camera.active = false
      return
    }
    var inputs = mediaDevices.videoInputs
    var matched = null
    for (var i = 0; i < inputs.length; i++) {
      var inp = inputs[i]
      var idStr = String(inp.id || "")
      if (idStr === root.selectedDevice || idStr.indexOf(root.selectedDevice) !== -1) {
        matched = inp
        break
      }
    }
    if (!matched && inputs.length > 0) {
      for (var j = 0; j < root.devices.length; j++) {
        if (root.devices[j].device === root.selectedDevice) {
          var targetName = root.devices[j].name.toLowerCase()
          for (var k = 0; k < inputs.length; k++) {
            if (inputs[k].description.toLowerCase().indexOf(targetName.slice(0, 8)) !== -1) {
              matched = inputs[k]
              break
            }
          }
        }
      }
    }
    if (matched) {
      camera.cameraDevice = matched
      camera.active = true
    } else {
      camera.active = false
    }
  }

  function prettyLabel(name) {
    var labels = {
      "zoom_absolute": "Zoom",
      "pan_absolute": "Pan",
      "tilt_absolute": "Tilt",
      "brightness": "Brightness",
      "contrast": "Contrast",
      "saturation": "Saturation",
      "sharpness": "Sharpness",
      "gain": "Gain",
      "gamma": "Gamma",
      "hue": "Hue",
      "backlight_compensation": "Backlight",
      "white_balance_temperature": "WB Temp",
      "exposure_time_absolute": "Exposure",
      "focus_absolute": "Focus"
    }
    return labels[name] || name
  }

  function formatCtrlVal(name, val) {
    if (name === "zoom_absolute") return (val / 100.0).toFixed(2) + "x"
    if (name === "pan_absolute" || name === "tilt_absolute") return Math.round(val / 3600) + "°"
    if (name === "white_balance_temperature") return val + "K"
    return String(Math.round(val))
  }

  Timer {
    id: flushTimer
    interval: 45
    repeat: false
    onTriggered: root.flushPending()
  }

  MediaDevices {
    id: mediaDevices
    onVideoInputsChanged: root.syncCameraDevice()
  }

  Camera {
    id: camera
    active: false
  }

  CaptureSession {
    id: captureSession
    camera: camera
    videoOutput: videoOutput
  }

  Process {
    id: loadProc
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      try {
        var parsed = JSON.parse(stdout.text || "{}")
        root.applyStateData(parsed)
      } catch (e) {
        root.notice = "Failed to parse camera state"
        root.noticeError = true
      }
    }
  }

  Process {
    id: setProc
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      root.settingBusy = false
      if (Object.keys(root.pendingCtrls).length > 0) {
        root.flushPending()
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      try {
        var parsed = JSON.parse(stdout.text || "{}")
        if (parsed.ok) {
          root.notice = parsed.message || "Updated camera settings"
          root.noticeError = false
          if (parsed.controls) {
            root.controlsList = parsed.controls
            var m = ({})
            for (var i = 0; i < parsed.controls.length; i++) m[parsed.controls[i].name] = parsed.controls[i]
            root.ctrlMap = m
            root.ctrlRev += 1
          } else if (parsed.profile) {
            root.notice = "Saved '" + parsed.profile + "' profile for " + root.selectedDevice
          }
        } else {
          root.notice = parsed.error || "Action failed"
          root.noticeError = true
        }
      } catch (e) {
        root.notice = "Command failed"
        root.noticeError = true
      }
    }
  }

  PanelWindow {
    id: panel
    visible: root.opened
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "cam-play"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    Rectangle { anchors.fill: parent; color: root.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    BorderSurface {
      id: card
      width: Math.min(Style.space(980), panel.width - Style.gapsOut * 2)
      height: Math.min(Style.space(660), panel.height - Style.gapsOut * 2)
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.cardBg
      borderSpec: Border.surfaceSpec("menu", "border", Color.menu.border, Math.max(1, Style.space(2)))
      padding: Style.spacing.panelPadding

      MouseArea { anchors.fill: parent }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.priority: Keys.BeforeItem
        Keys.onEscapePressed: function(event) { root.dismiss(); event.accepted = true }
      }

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.spacing.panelPadding
        spacing: Style.space(10)

        // Header
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(10)

          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(2)
            Text {
              text: "Cam Play"
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
              font.bold: true
            }
            Text {
              text: root.notice !== "" ? root.notice : "Live global V4L2 controls — zoom, pan, and tune your camera live in Google Meet & every app."
              color: root.noticeError ? Color.urgent : root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
              Layout.fillWidth: true
            }
          }

          Row {
            spacing: Style.space(6)
            Repeater {
              model: root.devices
              Chip {
                required property var modelData
                caption: modelData.name
                active: root.selectedDevice === modelData.device
                onClicked: {
                  root.selectedDevice = modelData.device
                  root.loadState(modelData.device)
                }
              }
            }
            Chip {
              caption: root.previewEnabled ? "Preview: On" : "Preview: Off"
              active: root.previewEnabled
              onClicked: {
                root.previewEnabled = !root.previewEnabled
                root.syncCameraDevice()
              }
            }
          }
        }

        // Main 2-column content
        RowLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: Style.space(14)

          // Left: Live Preview
          Rectangle {
            Layout.preferredWidth: Math.round(parent.width * 0.48)
            Layout.fillHeight: true
            radius: root.cornerRadius
            color: "#111114"
            clip: true
            border.width: 1
            border.color: Util.alpha(root.fg, 0.12)

            VideoOutput {
              id: videoOutput
              anchors.fill: parent
              fillMode: VideoOutput.PreserveAspectCrop
              visible: root.previewEnabled && camera.active && camera.error === Camera.NoError
            }

            // Wheel to zoom + Drag to pan/tilt on preview
            MouseArea {
              anchors.fill: parent
              property real dragStartX: 0
              property real dragStartY: 0
              property int startPan: 0
              property int startTilt: 0

              onWheel: function(wheel) {
                var z = root.ctrl("zoom_absolute")
                if (!z) return
                var delta = wheel.angleDelta.y > 0 ? 15 : -15
                var next = Math.max(z.min, Math.min(z.max, z.value + delta))
                root.queueCtrl("zoom_absolute", next)
              }

              onPressed: function(mouse) {
                dragStartX = mouse.x
                dragStartY = mouse.y
                var p = root.ctrl("pan_absolute")
                var t = root.ctrl("tilt_absolute")
                startPan = p ? p.value : 0
                startTilt = t ? t.value : 0
              }

              onPositionChanged: function(mouse) {
                if (!pressed) return
                var p = root.ctrl("pan_absolute")
                var t = root.ctrl("tilt_absolute")
                if (p) {
                  var dx = (mouse.x - dragStartX) / Math.max(1, width)
                  var panStep = p.step || 3600
                  var nextPan = Math.round((startPan - dx * 36000) / panStep) * panStep
                  nextPan = Math.max(p.min, Math.min(p.max, nextPan))
                  if (nextPan !== p.value) root.queueCtrl("pan_absolute", nextPan)
                }
                if (t) {
                  var dy = (mouse.y - dragStartY) / Math.max(1, height)
                  var tiltStep = t.step || 3600
                  var nextTilt = Math.round((startTilt + dy * 36000) / tiltStep) * tiltStep
                  nextTilt = Math.max(t.min, Math.min(t.max, nextTilt))
                  if (nextTilt !== t.value) root.queueCtrl("tilt_absolute", nextTilt)
                }
              }
            }

            // Fallback overlay when preview is off or camera busy in Meet
            ColumnLayout {
              anchors.centerIn: parent
              width: parent.width - Style.space(40)
              spacing: Style.space(10)
              visible: !videoOutput.visible

              Text {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: {
                  if (!root.previewEnabled) return "Preview paused.\nCamera stream is free for Google Meet & other apps."
                  if (camera.error !== Camera.NoError) return "Camera is currently in use by another app (e.g. Google Meet).\n\nAll sliders on the right still update your live feed globally!"
                  return "Starting camera preview…"
                }
                color: root.muted
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Chip {
                Layout.alignment: Qt.AlignHCenter
                caption: "Retry Preview"
                visible: root.previewEnabled && camera.error !== Camera.NoError
                onClicked: {
                  camera.active = false
                  root.syncCameraDevice()
                }
              }
            }

            // Live Zoom/Pan HUD badge
            Rectangle {
              anchors.left: parent.left
              anchors.bottom: parent.bottom
              anchors.margins: Style.space(10)
              radius: Style.space(6)
              color: Util.alpha("#000000", 0.68)
              visible: root.hasCtrl("zoom_absolute")
              implicitWidth: hudText.implicitWidth + Style.space(14)
              implicitHeight: hudText.implicitHeight + Style.space(8)

              Text {
                id: hudText
                anchors.centerIn: parent
                color: "#ffffff"
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                text: {
                  var z = root.ctrl("zoom_absolute")
                  var p = root.ctrl("pan_absolute")
                  var t = root.ctrl("tilt_absolute")
                  var parts = []
                  if (z) parts.push("Zoom " + (z.value / 100.0).toFixed(2) + "x")
                  if (p && p.value !== 0) parts.push("Pan " + Math.round(p.value / 3600) + "°")
                  if (t && t.value !== 0) parts.push("Tilt " + Math.round(t.value / 3600) + "°")
                  return parts.join("  •  ")
                }
              }
            }
          }

          // Right: Controls
          ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Style.space(8)

            // Quick Zoom Bar (when zoom_absolute exists)
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(6)
              visible: root.hasCtrl("zoom_absolute")

              Chip {
                caption: "1x"
                active: { var z = root.ctrl("zoom_absolute"); return !!(z && z.value === 100) }
                onClicked: root.queueCtrl("zoom_absolute", 100)
              }
              Chip {
                caption: "1.5x"
                active: { var z = root.ctrl("zoom_absolute"); return !!(z && z.value === 150) }
                onClicked: root.queueCtrl("zoom_absolute", 150)
              }
              Chip {
                caption: "2x"
                active: { var z = root.ctrl("zoom_absolute"); return !!(z && z.value === 200) }
                onClicked: root.queueCtrl("zoom_absolute", 200)
              }
              Chip {
                caption: "3x"
                active: { var z = root.ctrl("zoom_absolute"); return !!(z && z.value === 300) }
                onClicked: root.queueCtrl("zoom_absolute", 300)
              }
              Chip {
                caption: "4x"
                active: { var z = root.ctrl("zoom_absolute"); return !!(z && z.value === 400) }
                onClicked: root.queueCtrl("zoom_absolute", 400)
              }
              Chip {
                caption: "Center"
                visible: root.hasCtrl("pan_absolute") || root.hasCtrl("tilt_absolute")
                onClicked: {
                  if (root.hasCtrl("pan_absolute")) root.queueCtrl("pan_absolute", 0)
                  if (root.hasCtrl("tilt_absolute")) root.queueCtrl("tilt_absolute", 0)
                }
              }
            }

            Flickable {
              Layout.fillWidth: true
              Layout.fillHeight: true
              contentHeight: ctrlCol.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds

              ColumnLayout {
                id: ctrlCol
                width: parent.width - Style.space(4)
                spacing: Style.space(4)

                // Framing Sliders
                Repeater {
                  model: ["zoom_absolute", "pan_absolute", "tilt_absolute"]
                  SliderRow {
                    required property string modelData
                    property var c: root.ctrl(modelData)
                    visible: !!c
                    ctrlName: modelData
                    label: root.prettyLabel(modelData)
                    from: c ? c.min : 0
                    to: c ? c.max : 100
                    step: c ? c.step : 1
                    value: c ? c.value : 0
                    valueText: c ? root.formatCtrlVal(modelData, value) : ""
                    onLiveChanged: function(next) { root.queueCtrl(modelData, next) }
                  }
                }

                Rectangle {
                  Layout.fillWidth: true
                  height: 1
                  color: Util.alpha(root.fg, 0.1)
                  visible: root.hasCtrl("zoom_absolute")
                }

                // Image Sliders
                Repeater {
                  model: ["brightness", "contrast", "saturation", "sharpness", "gain", "gamma", "hue", "backlight_compensation"]
                  SliderRow {
                    required property string modelData
                    property var c: root.ctrl(modelData)
                    visible: !!c
                    ctrlName: modelData
                    label: root.prettyLabel(modelData)
                    from: c ? c.min : 0
                    to: c ? c.max : 100
                    step: c ? c.step : 1
                    value: c ? c.value : 0
                    valueText: c ? root.formatCtrlVal(modelData, value) : ""
                    onLiveChanged: function(next) { root.queueCtrl(modelData, next) }
                  }
                }

                Rectangle {
                  Layout.fillWidth: true
                  height: 1
                  color: Util.alpha(root.fg, 0.1)
                }

                // Auto toggles row
                Flow {
                  Layout.fillWidth: true
                  spacing: Style.space(6)

                  Chip {
                    property var c: root.ctrl("focus_automatic_continuous")
                    visible: !!c
                    caption: "Auto Focus"
                    active: !!(c && c.value === 1)
                    onClicked: root.queueCtrl("focus_automatic_continuous", (c && c.value === 1) ? 0 : 1)
                  }
                  Chip {
                    property var c: root.ctrl("auto_exposure")
                    visible: !!c
                    caption: "Auto Exposure"
                    active: !!(c && c.value === 3)
                    onClicked: root.queueCtrl("auto_exposure", (c && c.value === 3) ? 1 : 3)
                  }
                  Chip {
                    property var c: root.ctrl("white_balance_automatic")
                    visible: !!c
                    caption: "Auto WB"
                    active: !!(c && c.value === 1)
                    onClicked: root.queueCtrl("white_balance_automatic", (c && c.value === 1) ? 0 : 1)
                  }
                  Chip {
                    property var c: root.ctrl("power_line_frequency")
                    visible: !!c
                    caption: {
                      if (!c) return "50/60Hz"
                      if (c.value === 1) return "50 Hz"
                      if (c.value === 2) return "60 Hz"
                      return "Flicker Off"
                    }
                    onClicked: {
                      var next = ((c ? c.value : 0) + 1) % 3
                      root.queueCtrl("power_line_frequency", next)
                    }
                  }
                }

                // Manual Focus / Exposure / WB sliders
                SliderRow {
                  property var c: root.ctrl("focus_absolute")
                  property var autoC: root.ctrl("focus_automatic_continuous")
                  visible: !!c
                  dimmed: !!(autoC && autoC.value === 1)
                  ctrlName: "focus_absolute"
                  label: "Focus"
                  from: c ? c.min : 0
                  to: c ? c.max : 250
                  step: c ? c.step : 5
                  value: c ? c.value : 0
                  onLiveChanged: function(next) { root.queueCtrl("focus_absolute", next) }
                }

                SliderRow {
                  property var c: root.ctrl("exposure_time_absolute")
                  property var autoC: root.ctrl("auto_exposure")
                  visible: !!c
                  dimmed: !!(autoC && autoC.value === 3)
                  ctrlName: "exposure_time_absolute"
                  label: "Exposure"
                  from: c ? c.min : 3
                  to: c ? c.max : 2047
                  step: c ? c.step : 1
                  value: c ? c.value : 250
                  onLiveChanged: function(next) { root.queueCtrl("exposure_time_absolute", next) }
                }

                SliderRow {
                  property var c: root.ctrl("white_balance_temperature")
                  property var autoC: root.ctrl("white_balance_automatic")
                  visible: !!c
                  dimmed: !!(autoC && autoC.value === 1)
                  ctrlName: "white_balance_temperature"
                  label: "WB Temp"
                  from: c ? c.min : 2000
                  to: c ? c.max : 6500
                  step: c ? c.step : 10
                  value: c ? c.value : 4000
                  valueText: root.formatCtrlVal("white_balance_temperature", value)
                  onLiveChanged: function(next) { root.queueCtrl("white_balance_temperature", next) }
                }
              }
            }
          }
        }

        // Footer actions
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Text {
            Layout.fillWidth: true
            text: "Wheel on preview to zoom • Drag preview to pan/tilt • Esc to close & free camera"
            color: root.muted
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            elide: Text.ElideRight
          }

          Chip { caption: "Reset Hardware"; onClicked: root.runAction("reset") }
          Chip { caption: "Load Default"; onClicked: root.runAction("load") }
          Chip { caption: "Save Default"; onClicked: root.runAction("save") }
          Chip { caption: "Done"; accented: true; onClicked: root.dismiss() }
        }
      }
    }
  }
}
