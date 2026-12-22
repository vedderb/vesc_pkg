import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtCore as Core

import Vedder.vesc.commands 1.0
import Vedder.vesc.utility 1.0
import "qrc:/mobile"

Item {
    id: scope
    anchors.fill: parent

    property Commands mCommands: VescIf.commands()
    readonly property bool landscape: width > height
    readonly property var timeDivs: [0.2e-3, 0.5e-3, 1e-3, 2e-3, 5e-3, 10e-3, 20e-3, 50e-3, 100e-3, 200e-3]
    readonly property var pointCounts: [250, 500, 1000]
    // As the phases of the Sampled Data page
    readonly property var colors: ["plot_graph3", "plot_graph4", "plot_graph5"].map(c => Utility.getAppHexColor(c))
    readonly property color ink: Utility.getAppHexColor("titleText")
    readonly property color muted: Utility.getAppHexColor("mutedText")

    property bool running: false
    property bool single: false
    property int seq: 0
    property var frame: null
    property var pending: null
    property string status: qsTr("Stopped")
    property bool waiting: false
    property real fps: 0
    property real lastFrameAt: 0
    // Units per division of the currents and the voltages, which shrink only after a few smaller frames
    property var div: [1, 1]
    property var shrinks: [0, 0]

    Core.Settings {
        id: settings
        category: "pkgOscilloscope"
        property int timeDiv: 2
        property int points: 1
        property int mode: 0
        property int angle: 0
        property int pre: 50
        // Currents of phase A, B and C, then their voltages
        property int mask: 0x3F
        property bool neutral: true
        property bool raw: false
        property int linkUse: 100
    }

    Component.onDestruction: if (running) stop()

    // The request of a frame, which the lib answers with a header and the samples
    function request() {
        seq = (seq + 1) & 0xFFFF
        pending = null
        pause.stop()
        var b = new ArrayBuffer(18)
        var dv = new DataView(b)
        dv.setUint8(0, 0x4F) // O
        dv.setUint8(1, 0x52) // R
        dv.setUint16(2, seq)
        dv.setUint16(4, pointCounts[settings.points])
        dv.setFloat32(6, timeDivs[settings.timeDiv] * 10)
        dv.setUint8(10, settings.mode)
        dv.setFloat32(11, settings.angle)
        dv.setUint8(15, settings.pre)
        dv.setUint8(16, settings.mask)
        dv.setUint8(17, (settings.neutral ? 1 : 0) | (settings.raw ? 2 : 0))
        mCommands.sendCustomAppData(b)
        watchdog.restart()
    }

    function start(once) {
        if (!settings.mask) {
            status = qsTr("No channel selected")
            return
        }
        running = true
        single = once
        fps = 0
        lastFrameAt = 0
        status = qsTr("Waiting for data")
        request()
    }

    // Also frees the memory of the samples in the lib
    function stop() {
        running = false
        waiting = false
        pending = null
        pause.stop()
        watchdog.stop()
        var b = new ArrayBuffer(2)
        var dv = new DataView(b)
        dv.setUint8(0, 0x4F) // O
        dv.setUint8(1, 0x53) // S
        mCommands.sendCustomAppData(b)
        status = qsTr("Stopped")
    }

    function changed() {
        // The next frame sets the scales, as the settings can change the size of the samples
        shrinks = [5, 5]
        if (running && settings.mask) {
            request()
        } else if (running) {
            stop()
            status = qsTr("No channel selected")
        }
        plot.requestPaint()
    }

    function header(dv) {
        var p = {n: dv.getUint16(4), pre: dv.getUint16(6), mask: dv.getUint8(8),
                 triggered: (dv.getUint8(9) & 1) !== 0, raw: (dv.getUint8(9) & 2) !== 0,
                 f: dv.getFloat32(10), frac: dv.getFloat32(14), scale: [dv.getFloat32(18), dv.getFloat32(22)],
                 erpm: dv.getFloat32(26), ch: [], got: 0, t0: Date.now()}
        for (var c = 0; c < 6; c++) {
            p.ch.push(p.mask & (1 << c) ? new Float32Array(p.n) : null)
        }
        pending = p
    }

    function chunk(dv) {
        var p = pending
        // A lost packet loses the frame
        if (!p || dv.getUint16(4) !== p.got) {
            request()
            return
        }
        for (var i = 6; i < dv.byteLength && p.got < p.n; p.got++) {
            for (var c = 0; c < 6; c++) {
                if (p.ch[c]) {
                    p.ch[c][p.got] = dv.getInt16(i) * p.scale[c < 3 ? 0 : 1]
                    i += 2
                }
            }
        }
        if (p.got === p.n) {
            done(p)
        }
    }

    function done(p) {
        pending = null
        var now = Date.now()
        if (lastFrameAt > 0) {
            fps = fps > 0 ? fps * 0.8 + 200 / (now - lastFrameAt) : 1000 / (now - lastFrameAt)
        }
        lastFrameAt = now
        waiting = false
        rescale(p)
        frame = p
        status = p.triggered ? qsTr("Triggered") : settings.mode === 2 ? qsTr("Free run") : qsTr("Auto")
        plot.requestPaint()

        if (single) {
            running = false
            watchdog.stop()
            return
        }

        // The pause after the transfer leaves the rest of the link to other data
        var wait = (now - p.t0) * (100 / settings.linkUse - 1)
        if (wait < 1) {
            request()
        } else {
            pause.interval = Math.min(wait, 5000)
            pause.restart()
        }
    }

    function nice(x) {
        var p = Math.pow(10, Math.floor(Math.log10(x)))
        var m = x / p
        return (m <= 1 ? 1 : m <= 2 ? 2 : m <= 5 ? 5 : 10) * p
    }

    // Voltages from ground are positive and use all eight divisions, the rest four on each side of zero
    function fromBottom(g) {
        return g === 1 && !settings.neutral
    }

    function rescale(p) {
        var d = div.slice(), s = shrinks.slice()
        for (var g = 0; g < 2; g++) {
            var peak = 0
            for (var c = 3 * g; c < 3 * g + 3; c++) {
                var a = p.ch[c]
                for (var i = 0; a && i < a.length; i++) {
                    peak = Math.max(peak, Math.abs(a[i]))
                }
            }
            var want = nice(Math.max(peak, 0.01) / (fromBottom(g) ? 7.5 : 3.75))
            if (want >= d[g] || ++s[g] > 4) {
                d[g] = want
                s[g] = 0
            }
        }
        div = d
        shrinks = s
    }

    function number(v) {
        return String(+v.toPrecision(3))
    }

    function time(s) {
        // Rounded first, as the ticks come out as 0.999... ms
        s = +s.toPrecision(6)
        return Math.abs(s) >= 1e-3 || s === 0 ? number(s * 1e3) + " ms" : number(s * 1e6) + " µs"
    }

    Timer {
        id: pause
        onTriggered: if (scope.running) scope.request()
    }

    // Asks again when the request or the answer was lost. While the lib waits for the trigger it says so
    // every 250 ms.
    Timer {
        id: watchdog
        interval: 1500
        repeat: true
        onTriggered: if (scope.running) scope.request()
    }

    Connections {
        target: mCommands

        function onCustomAppDataReceived(data) {
            if (!scope.running || data.byteLength < 4) {
                return
            }
            var dv = new DataView(data)
            if (dv.getUint8(0) !== 0x4F || dv.getUint16(2) !== scope.seq) {
                return
            }
            watchdog.restart()
            var type = String.fromCharCode(dv.getUint8(1))
            if (type === "W") {
                scope.waiting = true
                scope.status = qsTr("Waiting for trigger")
            } else if (type === "H" && data.byteLength >= 30) {
                scope.header(dv)
            } else if (type === "D") {
                scope.chunk(dv)
            }
        }
    }

    component SliderRow: ColumnLayout {
        id: row
        property alias text: caption.text
        property string unit
        property alias from: slider.from
        property alias to: slider.to
        property alias stepSize: slider.stepSize
        property alias value: slider.value
        signal moved()

        Layout.fillWidth: true
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            Text {
                id: caption
                Layout.fillWidth: true
                elide: Text.ElideRight
                color: Utility.getAppHexColor("normalText")
                font.pointSize: 11
            }
            Text {
                text: Math.round(slider.value) + " " + row.unit
                color: scope.ink
                font.pointSize: 11
                font.weight: Font.Medium
            }
        }

        Slider {
            id: slider
            Layout.fillWidth: true
            snapMode: Slider.SnapAlways
            onMoved: row.moved()
        }
    }

    component PhaseChips: RowLayout {
        id: chips
        property string text
        property int shift

        Layout.fillWidth: true
        spacing: 6

        Text {
            Layout.preferredWidth: 64
            text: chips.text
            color: Utility.getAppHexColor("normalText")
            font.pointSize: 11
        }

        Repeater {
            model: ["A", "B", "C"]

            Chip {
                readonly property int bit: 1 << (index + chips.shift)
                text: modelData
                tint: scope.colors[index]
                tintText: scope.colors[index]
                checked: (settings.mask & bit) !== 0
                onClicked: {
                    settings.mask ^= bit
                    scope.changed()
                }
            }
        }

        Item { Layout.fillWidth: true }
    }

    GridLayout {
        anchors.fill: parent
        anchors.margins: 10
        columns: scope.landscape ? 2 : 1
        rowSpacing: 10
        columnSpacing: 14

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: scope.landscape
            Layout.preferredHeight: scope.landscape ? -1 : Math.max(260, scope.height * 0.55)
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                // As the stop of the Controls page
                Button {
                    readonly property bool stops: scope.running && !scope.single
                    text: stops ? qsTr("Stop") : qsTr("Run")
                    highlighted: !scope.running
                    Material.background: stops ? Qt.darker(Utility.getAppHexColor("danger"), 1.2) : undefined
                    Material.foreground: stops ? Utility.getAppHexColor("white") : undefined
                    onClicked: scope.running ? scope.stop() : scope.start(false)
                }

                Button {
                    text: qsTr("Single")
                    enabled: !scope.running
                    onClicked: scope.start(true)
                }

                Column {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: scope.status
                        color: scope.waiting ? Utility.getAppHexColor("warningText") : scope.ink
                        font.pixelSize: 15
                        font.weight: Font.Medium
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: scope.time(scope.timeDivs[settings.timeDiv]) + "/div" +
                              (scope.frame ? " · " + Math.round(scope.frame.erpm).toLocaleString(Qt.locale(), "f", 0) + " ERPM" : "") +
                              (scope.running && scope.fps > 0 ? " · " + scope.fps.toFixed(1) + " fps" : "")
                        color: scope.muted
                        font.pixelSize: 13
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 5
                color: Utility.getAppHexColor("wellBackground")
                border.color: Utility.getAppHexColor("line")

                Canvas {
                    id: plot
                    anchors.fill: parent
                    anchors.margins: 8
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()

                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.reset()
                        var groups = [0, 1].filter(g => settings.mask & (7 << 3 * g))
                        var axis = 18, gap = 14
                        var paneH = (height - axis - gap * (groups.length - 1)) / groups.length
                        if (!groups.length || paneH < 20 || width < 40) {
                            return
                        }
                        ctx.font = "12px sans-serif"
                        groups.forEach((g, k) => drawPane(ctx, k * (paneH + gap), paneH, g))
                        drawAxis(ctx, height - 4)
                    }

                    // Grid of ten by eight divisions with the traces of a group, and the trigger time
                    function drawPane(ctx, top, h, g) {
                        var w = width, f = scope.frame
                        var zero = top + (scope.fromBottom(g) ? h : h / 2)

                        ctx.lineWidth = 1
                        ctx.strokeStyle = Utility.getAppHexColor("line")
                        ctx.beginPath()
                        for (var i = 0; i <= 10; i++) {
                            ctx.moveTo(Math.round(w * i / 10) + 0.5, top)
                            ctx.lineTo(Math.round(w * i / 10) + 0.5, top + h)
                        }
                        for (var j = 0; j <= 8; j++) {
                            ctx.moveTo(0, Math.round(top + h * j / 8) + 0.5)
                            ctx.lineTo(w, Math.round(top + h * j / 8) + 0.5)
                        }
                        ctx.stroke()
                        ctx.strokeStyle = Utility.getAppHexColor("lineStrong")
                        ctx.beginPath()
                        ctx.moveTo(0, Math.round(zero) + 0.5)
                        ctx.lineTo(w, Math.round(zero) + 0.5)
                        ctx.stroke()

                        if (f) {
                            ctx.save()
                            ctx.beginPath()
                            ctx.rect(0, top, w, h)
                            ctx.clip()
                            ctx.lineWidth = 1.5
                            ctx.lineJoin = "round"
                            var px = h / 8 / scope.div[g]
                            for (var c = 3 * g; c < 3 * g + 3; c++) {
                                var a = f.ch[c]
                                if (!a) {
                                    continue
                                }
                                ctx.strokeStyle = scope.colors[c % 3]
                                ctx.beginPath()
                                // Shifted by the part of a sample from the crossing, so that it stays in place
                                for (var k = 0; k < a.length; k++) {
                                    var x = (k + f.frac) * w / f.n
                                    var y = zero - a[k] * px
                                    if (k === 0) {
                                        ctx.moveTo(x, y)
                                    } else {
                                        ctx.lineTo(x, y)
                                    }
                                }
                                ctx.stroke()
                            }
                            ctx.restore()
                        }

                        if (settings.mode !== 2) {
                            var xt = Math.round(w * (f ? f.pre / f.n : settings.pre / 100)) + 0.5
                            ctx.strokeStyle = Utility.getAppHexColor("accentEdge")
                            ctx.beginPath()
                            ctx.moveTo(xt, top)
                            ctx.lineTo(xt, top + h)
                            ctx.stroke()
                            ctx.fillStyle = Utility.getAppHexColor("accent")
                            ctx.beginPath()
                            ctx.moveTo(xt - 5, top)
                            ctx.lineTo(xt + 5, top)
                            ctx.lineTo(xt, top + 7)
                            ctx.closePath()
                            ctx.fill()
                        }

                        ctx.fillStyle = scope.muted
                        ctx.textAlign = "left"
                        var unit = g === 1 ? " V" : f && f.raw ? " " + qsTr("counts") : " A"
                        ctx.fillText((g === 0 ? qsTr("Current") : qsTr("Voltage")) + " · " +
                                     scope.number(scope.div[g]) + unit + "/div", 6, top + 15)
                        if (!f) {
                            ctx.textAlign = "center"
                            ctx.fillText(qsTr("Run to capture"), w / 2, top + h / 2 - 6)
                        }
                    }

                    // Time from the trigger at every other division
                    function drawAxis(ctx, y) {
                        var f = scope.frame
                        var span = f ? f.n / f.f : scope.timeDivs[settings.timeDiv] * 10
                        var pre = f ? f.pre / f.n : settings.mode === 2 ? 0 : settings.pre / 100
                        ctx.fillStyle = scope.muted
                        for (var i = 0; i <= 10; i += 2) {
                            ctx.textAlign = i === 0 ? "left" : i === 10 ? "right" : "center"
                            ctx.fillText(scope.time((i / 10 - pre) * span), width * i / 10, y)
                        }
                    }
                }
            }
        }

        ScrollView {
            id: panel
            Layout.fillWidth: !scope.landscape
            Layout.fillHeight: true
            Layout.preferredWidth: scope.landscape ? Math.min(340, scope.width * 0.38) : -1
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: panel.availableWidth
                spacing: 6

                SectionHeader { Layout.topMargin: 0; text: qsTr("Channels") }

                PhaseChips { text: qsTr("Current"); shift: 0 }
                PhaseChips { text: qsTr("Voltage"); shift: 3 }

                Switch {
                    text: qsTr("Raw currents, in ADC counts")
                    checked: settings.raw
                    onToggled: {
                        settings.raw = checked
                        scope.changed()
                    }
                }

                Switch {
                    text: qsTr("Voltages from neutral")
                    checked: settings.neutral
                    onToggled: {
                        settings.neutral = checked
                        scope.changed()
                    }
                }

                SectionHeader { text: qsTr("Time") }

                ComboBox {
                    Layout.fillWidth: true
                    model: scope.timeDivs.map(t => scope.time(t) + "/div")
                    currentIndex: settings.timeDiv
                    onActivated: function(index) {
                        settings.timeDiv = index
                        scope.changed()
                    }
                }

                SegmentedBar {
                    Layout.fillWidth: true
                    model: scope.pointCounts.map(n => qsTr("%1 pts").arg(n))
                    currentIndex: settings.points
                    onActivated: function(index) {
                        settings.points = index
                        scope.changed()
                    }
                }

                SectionHeader { text: qsTr("Trigger on position +") }

                SegmentedBar {
                    Layout.fillWidth: true
                    model: [qsTr("Auto"), qsTr("Normal"), qsTr("Free run")]
                    currentIndex: settings.mode
                    onActivated: function(index) {
                        settings.mode = index
                        scope.changed()
                    }
                }

                SliderRow {
                    text: qsTr("Electrical angle")
                    unit: "°"
                    enabled: settings.mode !== 2
                    from: 0
                    to: 355
                    stepSize: 5
                    value: settings.angle
                    onMoved: {
                        settings.angle = value
                        scope.changed()
                    }
                }

                SliderRow {
                    text: qsTr("Before trigger")
                    unit: "%"
                    enabled: settings.mode !== 2
                    from: 0
                    to: 90
                    stepSize: 5
                    value: settings.pre
                    onMoved: {
                        settings.pre = value
                        scope.changed()
                    }
                }

                SectionHeader { text: qsTr("Link") }

                SliderRow {
                    text: qsTr("Link use")
                    unit: "%"
                    from: 10
                    to: 100
                    stepSize: 10
                    value: settings.linkUse
                    onMoved: settings.linkUse = value
                }

                Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: qsTr("Below 100 % the scope pauses after each frame, so that the link has room for other data.")
                    color: scope.muted
                    font.pixelSize: 12
                }
            }
        }
    }
}
