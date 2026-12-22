import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts
import QtCore as Core

import Vedder.vesc.commands 1.0
import Vedder.vesc.configparams 1.0
import Vedder.vesc.utility 1.0
import "qrc:/mobile"

Item {
    id: scope
    anchors.fill: parent

    property Commands mCommands: VescIf.commands()
    property ConfigParams mMcConf: VescIf.mcConfig()
    readonly property bool landscape: width > height
    readonly property var timeDivs: [0.2e-3, 0.5e-3, 1e-3, 2e-3, 5e-3, 10e-3, 20e-3, 50e-3, 100e-3, 200e-3]
    // The fixed scales of the ADC after auto, as the auto scale magnifies the noise of an input at rest
    readonly property var adcDivs: [0.1, 0.2, 0.5, 1]
    readonly property var pointCounts: [250, 500, 1000]
    // The channels in groups, each group in a pane of its own
    readonly property var groupNames: [qsTr("Current"), qsTr("Voltage"), qsTr("ADC")]
    readonly property var groupChannels: [[0, 1, 2], [3, 4, 5, 6], [7, 8, 9, 10, 11]]
    readonly property var groupMasks: [0x7, 0x78, 0xF80]
    readonly property var channelNames: ["A", "B", "C", "A", "B", "C", qsTr("In"), "1", "2", "3", qsTr("Sin"), qsTr("Cos")]
    // As the phases of the Sampled Data page, then for the input voltage, sin and cos
    readonly property var colors: ["plot_graph3", "plot_graph4", "plot_graph5", "plot_graph6", "plot_graph7"]
        .map(c => Utility.getAppHexColor(c))
    // The trigger sources as the lib numbers them: the position, a fault and the channels
    readonly property int srcPos: 255
    readonly property int srcFault: 13
    readonly property var trigSources: [srcPos, srcFault, 0, 1, 2, 6, 7, 8, 9, 10, 11]
    readonly property color ink: Utility.getAppHexColor("titleText")
    readonly property color muted: Utility.getAppHexColor("mutedText")
    readonly property color normal: Utility.getAppHexColor("normalText")
    readonly property color card: Utility.getAppHexColor("cardBackground")
    readonly property color cardEdge: Utility.getAppHexColor("lineStrong")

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
    property var div: [1, 1, 1]
    property var shrinks: [0, 0, 0]
    // The sample that the pointer is at, with the position of the pointer
    property var hit: null

    // A pair of time cursors as fractions of the width, and a pair of value cursors as fractions of the
    // height of the pane of their group, when they are added
    property var tCur: []
    property var vCur: null

    // Not saved, so that the scope opens on the position, as on a level that the signal does not reach a
    // Normal trigger shows nothing
    property int trigSrc: srcPos
    property bool falling: false
    readonly property bool levelTrig: trigSrc < channelNames.length
    // The level of a trigger on a channel is in the unit of its plot and saved for each plot
    readonly property string levelKey: ["levelCur", "levelVin", "level"][groupOf(trigSrc)]
    readonly property var levelRange: {
        var i = settings.raw ? 2048 : mMcConf.getParamDouble("l_abs_current_max")
        return [[-i, i], [0, mMcConf.getParamDouble("l_max_vin")], [0, 3.3]][groupOf(trigSrc)]
    }
    readonly property real levelStep: nice((levelRange[1] - levelRange[0]) / 1000)
    readonly property real trigLevel: levelTrig ? settings[levelKey] : 0

    // The line of the trigger level, shown while the level changes and faded out after
    property real levelLine: 0

    onHitChanged: plot.requestPaint()
    onLevelLineChanged: plot.requestPaint()
    onTrigSrcChanged: showLevel()
    onTrigLevelChanged: showLevel()
    onTCurChanged: plot.requestPaint()
    onVCurChanged: plot.requestPaint()

    // The settings at first and after a reset
    readonly property var defaults: ({
        timeDiv: 2, points: 1, mode: 0, angle: 0, pre: 50,
        // Currents of phase A, B and C, then their voltages
        mask: 0x3F,
        neutral: true, raw: false, linkUse: 80, dots: false, level: 1.65, levelCur: 0, levelVin: 0,
        // 0.5 V/div, which shows the range of the ADC
        adcScale: 3
    })

    Core.Settings {
        id: settings
        category: "pkgOscilloscope"
        property int timeDiv: scope.defaults.timeDiv
        property int points: scope.defaults.points
        property int mode: scope.defaults.mode
        property int angle: scope.defaults.angle
        property int pre: scope.defaults.pre
        property int mask: scope.defaults.mask
        property bool neutral: scope.defaults.neutral
        property bool raw: scope.defaults.raw
        property int linkUse: scope.defaults.linkUse
        property bool dots: scope.defaults.dots
        property real level: scope.defaults.level
        property real levelCur: scope.defaults.levelCur
        property real levelVin: scope.defaults.levelVin
        property int adcScale: scope.defaults.adcScale
    }

    Component.onDestruction: if (running) stop()

    // The request of a frame, which the lib answers with a header and the samples
    function request() {
        seq = (seq + 1) & 0xFFFF
        pending = null
        pause.stop()
        var b = new ArrayBuffer(24)
        var dv = new DataView(b)
        dv.setUint8(0, 0x4F) // O
        dv.setUint8(1, 0x52) // R
        dv.setUint16(2, seq)
        dv.setUint16(4, pointCounts[settings.points])
        dv.setFloat32(6, timeDivs[settings.timeDiv] * 10)
        dv.setUint8(10, settings.mode)
        dv.setFloat32(11, levelTrig ? trigLevel : settings.angle)
        dv.setUint8(15, settings.pre)
        dv.setUint16(16, settings.mask)
        dv.setUint8(18, (settings.neutral ? 1 : 0) | (settings.raw ? 2 : 0) | (falling && trigSrc !== srcFault ? 4 : 0))
        dv.setUint8(19, trigSrc)
        // The hysteresis that keeps the noise around the level from triggering
        dv.setFloat32(20, levelTrig ? nice((levelRange[1] - levelRange[0]) / 200) : 0)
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
        shrinks = [5, 5, 5]
        if (running && settings.mask) {
            request()
        } else if (running) {
            stop()
            status = qsTr("No channel selected")
        }
        plot.requestPaint()
    }

    function header(dv) {
        var p = {n: dv.getUint16(4), pre: dv.getUint16(6), mask: dv.getUint16(8),
                 triggered: (dv.getUint8(10) & 1) !== 0, raw: (dv.getUint8(10) & 2) !== 0,
                 f: dv.getFloat32(11), frac: dv.getFloat32(15),
                 scale: [dv.getFloat32(19), dv.getFloat32(23), dv.getFloat32(27)],
                 erpm: dv.getFloat32(31), ch: [], got: 0, t0: Date.now()}
        for (var c = 0; c < channelNames.length; c++) {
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
            for (var c = 0; c < channelNames.length; c++) {
                if (p.ch[c]) {
                    p.ch[c][p.got] = dv.getInt16(i) * p.scale[groupOf(c)]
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

    // Voltages from ground and the ADC are positive and use all eight divisions, the rest four on each side
    // of zero
    function fromBottom(g) {
        return g === 2 || (g === 1 && !settings.neutral)
    }

    function groupOf(c) {
        return c < 3 ? 0 : c < 7 ? 1 : 2
    }

    // As the chips of the group
    function colorOf(c) {
        return colors[groupChannels[groupOf(c)].indexOf(c)]
    }

    function nameOf(c) {
        return c < 7 ? groupNames[groupOf(c)] + " " + channelNames[c] : c < 10 ? "ADC " + channelNames[c] : channelNames[c]
    }

    // The settings, and the trigger, cursors and picked sample that are not saved
    function reset() {
        for (const k in defaults) {
            settings[k] = defaults[k]
        }
        trigSrc = srcPos
        falling = false
        tCur = []
        vCur = null
        hit = null
        changed()
    }

    // Also between the frames, such as while the scope waits for a level that the signal does not reach, with the
    // level in view of the last frame
    function showLevel() {
        if (frame) {
            rescale(frame)
        }
        plot.requestPaint()
    }

    // A trigger setting goes with the next request, and at once while the lib waits for the trigger, which can be
    // for a level that the signal never reaches
    function retrigger() {
        if (running && waiting) {
            request()
        }
    }

    function unit(g, f) {
        return g > 0 ? " V" : f && f.raw ? " " + qsTr("counts") : " A"
    }

    function rescale(p) {
        var d = div.slice(), s = shrinks.slice()
        for (var g = 0; g < 3; g++) {
            if (g === 2 && settings.adcScale > 0) {
                d[g] = adcDivs[settings.adcScale - 1]
                continue
            }
            var peak = 0
            for (var c of groupChannels[g]) {
                var a = p.ch[c]
                for (var i = 0; a && i < a.length; i++) {
                    peak = Math.max(peak, Math.abs(a[i]))
                }
            }
            // Keeps the trigger level in view
            if (levelTrig && g === groupOf(trigSrc)) {
                peak = Math.max(peak, Math.abs(trigLevel))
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

    // The time from the trigger at a fraction of the width
    function timeAt(x) {
        var f = frame
        return f ? (x * f.n - f.pre) / f.f :
                   (x - (settings.mode === 2 ? 0 : settings.pre / 100)) * timeDivs[settings.timeDiv] * 10
    }

    // The value at a fraction of the height of the pane of group g
    function valueAt(g, y) {
        return ((fromBottom(g) ? 1 : 0.5) - y) * 8 * div[g]
    }

    function cursorText() {
        var t = []
        if (tCur.length) {
            var dt = Math.abs(timeAt(tCur[1]) - timeAt(tCur[0]))
            var hz = dt > 0 ? 1 / dt : 0
            t.push("Δt " + time(dt) + (hz >= 1000 ? " · " + number(hz / 1000) + " kHz" : hz > 0 ? " · " + number(hz) + " Hz" : ""))
        }
        if (vCur && settings.mask & groupMasks[vCur.g]) {
            t.push("Δ " + number(Math.abs(valueAt(vCur.g, vCur.y[1]) - valueAt(vCur.g, vCur.y[0]))) + unit(vCur.g, frame))
        }
        return t.join("\n")
    }

    // The time of a sample and the values of all its channels, with the one at the pointer in bold
    function sampleText(f, hit) {
        var t = "<font color=\"" + muted + "\">" + time((hit.k + f.frac - f.pre) / f.f) + " · " +
                qsTr("sample %1").arg(hit.k) + "</font>"
        for (var c = 0; c < channelNames.length; c++) {
            if (f.ch[c]) {
                var v = nameOf(c) + ": " + String(+f.ch[c][hit.k].toPrecision(4)) + unit(groupOf(c), f)
                t += "<br><font color=\"" + colorOf(c) + "\">" + (c === hit.c ? "<b>" + v + "</b>" : v) + "</font>"
            }
        }
        return t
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

    SequentialAnimation {
        id: levelFade
        PropertyAction { target: scope; property: "levelLine"; value: 1 }
        PauseAnimation { duration: 1000 }
        NumberAnimation { target: scope; property: "levelLine"; to: 0; duration: 400 }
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
            } else if (type === "H" && data.byteLength >= 35) {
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
        property int decimals: 0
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
                text: slider.value.toFixed(row.decimals) + " " + row.unit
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
        property int count: 3

        Layout.fillWidth: true
        spacing: 6

        Text {
            Layout.preferredWidth: 64
            text: chips.text
            color: Utility.getAppHexColor("normalText")
            font.pointSize: 11
        }

        Repeater {
            model: scope.channelNames.slice(chips.shift, chips.shift + chips.count)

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
                        var ps = panes()
                        if (!ps.length || ps[0].h < 20 || width < 40) {
                            return
                        }
                        ctx.font = "12px sans-serif"
                        ps.forEach(p => drawPane(ctx, p))
                        drawAxis(ctx, height - 4)
                    }

                    // A pane for each group that is shown, above the time axis
                    function panes() {
                        var groups = [0, 1, 2].filter(g => settings.mask & scope.groupMasks[g])
                        var axis = 18, gap = 14
                        var h = (height - axis - gap * (groups.length - 1)) / groups.length
                        return groups.map((g, k) => {
                            var top = k * (h + gap)
                            return {g: g, top: top, h: h, zero: top + (scope.fromBottom(g) ? h : h / 2),
                                    px: h / 8 / scope.div[g]}
                        })
                    }

                    // Shifted by the part of a sample from the crossing, so that the traces stay in place
                    function xAt(f, k) {
                        return (k + f.frac) * width / f.n
                    }

                    // The nearest sample within 12 px, of the pane under the pointer
                    function sampleAt(mx, my) {
                        var f = scope.frame, best = null, dist = 12
                        var p = panes().find(p => my >= p.top && my <= p.top + p.h)
                        if (!f || !p) {
                            return null
                        }
                        var k0 = Math.round(mx * f.n / width - f.frac), r = Math.ceil(dist * f.n / width) + 1
                        for (var c of scope.groupChannels[p.g]) {
                            for (var k = Math.max(0, k0 - r); f.ch[c] && k <= Math.min(f.n - 1, k0 + r); k++) {
                                var d = Math.hypot(xAt(f, k) - mx, p.zero - f.ch[c][k] * p.px - my)
                                if (d < dist) {
                                    dist = d
                                    best = {k: k, c: c, x: mx, y: my}
                                }
                            }
                        }
                        return best
                    }

                    HoverHandler {
                        enabled: settings.dots
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                        onPointChanged: if (hovered) scope.hit = plot.sampleAt(point.position.x, point.position.y)
                        onHoveredChanged: if (!hovered) scope.hit = null
                    }

                    // Phones have no hover, so a tap shows the sample until the next tap
                    TapHandler {
                        enabled: settings.dots
                        onTapped: function(eventPoint) {
                            scope.hit = plot.sampleAt(eventPoint.position.x, eventPoint.position.y)
                        }
                    }

                    // The values of the sample at the pointer, beside it
                    Rectangle {
                        readonly property var f: scope.frame
                        readonly property var hit: scope.hit
                        visible: settings.dots && hit !== null && f !== null && hit.k < f.n && f.ch[hit.c] !== null
                        x: !hit ? 0 : hit.x + 14 + width < plot.width ? hit.x + 14 : Math.max(0, hit.x - 14 - width)
                        y: !hit ? 0 : hit.y + 14 + height < plot.height ? hit.y + 14 : Math.max(0, hit.y - 14 - height)
                        width: values.implicitWidth + 16
                        height: values.implicitHeight + 12
                        radius: 5
                        color: scope.card
                        border.color: scope.cardEdge

                        Text {
                            id: values
                            x: 8
                            y: 6
                            textFormat: Text.StyledText
                            text: parent.visible ? scope.sampleText(parent.f, parent.hit) : ""
                            color: scope.ink
                            font.pixelSize: 13
                        }
                    }

                    // The differences between the cursors
                    Rectangle {
                        visible: deltas.text !== ""
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 4
                        width: deltas.implicitWidth + 16
                        height: deltas.implicitHeight + 12
                        radius: 5
                        color: scope.card
                        border.color: scope.cardEdge

                        Text {
                            id: deltas
                            x: 8
                            y: 6
                            text: scope.cursorText()
                            color: scope.ink
                            font.pixelSize: 13
                        }
                    }

                    // The cursor within 10 px of a press, which the drag then moves
                    function cursorAt(pos) {
                        var t = scope.tCur.findIndex(x => Math.abs(x * width - pos.x) < 10)
                        if (t >= 0) {
                            return {t: t}
                        }
                        var p = scope.vCur ? panes().find(p => p.g === scope.vCur.g) : null
                        var v = p ? scope.vCur.y.findIndex(y => Math.abs(p.top + y * p.h - pos.y) < 10) : -1
                        return v >= 0 ? {v: v} : null
                    }

                    function moveCursor(c, pos) {
                        var clamp = x => Math.max(0, Math.min(1, x))
                        if (c.t !== undefined) {
                            var t = scope.tCur.slice()
                            t[c.t] = clamp(pos.x / width)
                            scope.tCur = t
                            return
                        }
                        // The pair goes to the pane under the pointer, as the cursors of a pair share the unit
                        var p = panes().find(p => pos.y >= p.top && pos.y <= p.top + p.h)
                        if (p) {
                            var v = {g: p.g, y: scope.vCur.y.slice()}
                            v.y[c.v] = clamp((pos.y - p.top) / p.h)
                            scope.vCur = v
                        }
                    }

                    DragHandler {
                        property var cursor: null
                        target: null
                        onActiveChanged: cursor = active ? plot.cursorAt(centroid.pressPosition) : null
                        onCentroidChanged: if (cursor) plot.moveCursor(cursor, centroid.position)
                    }

                    // Grid of ten by eight divisions with the traces of a group, and the trigger time
                    function drawPane(ctx, p) {
                        var w = width, f = scope.frame
                        var top = p.top, h = p.h, g = p.g, zero = p.zero

                        // One device pixel, as QPainter strokes wider lines through a rasterizer that takes many
                        // times the CPU on long traces
                        ctx.lineWidth = 1 / Screen.devicePixelRatio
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
                            for (var c of scope.groupChannels[g]) {
                                var a = f.ch[c]
                                if (!a) {
                                    continue
                                }
                                ctx.strokeStyle = scope.colorOf(c)
                                ctx.fillStyle = scope.colorOf(c)
                                ctx.beginPath()
                                for (var k = 0; k < a.length; k++) {
                                    var x = xAt(f, k)
                                    var y = zero - a[k] * p.px
                                    if (k === 0) {
                                        ctx.moveTo(x, y)
                                    } else {
                                        ctx.lineTo(x, y)
                                    }
                                }
                                ctx.stroke()
                                if (settings.dots) {
                                    // Smaller when the samples are close, so that they stay apart. Squares, as filling
                                    // circles takes the slow rasterizer too.
                                    var r = Math.max(1, Math.min(2, 0.35 * w / f.n))
                                    for (k = 0; k < a.length; k++) {
                                        ctx.fillRect(xAt(f, k) - r, zero - a[k] * p.px - r, 2 * r, 2 * r)
                                    }
                                }
                            }
                            var hit = scope.hit
                            if (settings.dots && hit && f.ch[hit.c] && hit.k < f.n && scope.groupOf(hit.c) === g) {
                                ctx.strokeStyle = scope.ink
                                ctx.beginPath()
                                ctx.arc(xAt(f, hit.k), zero - f.ch[hit.c][hit.k] * p.px, 5.5, 0, 2 * Math.PI)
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

                            // The level of a trigger on a channel, at the right edge
                            var yl = zero - scope.trigLevel * p.px
                            if (scope.levelTrig && g === scope.groupOf(scope.trigSrc) && yl >= top && yl <= top + h) {
                                ctx.beginPath()
                                ctx.moveTo(w, yl - 5)
                                ctx.lineTo(w, yl + 5)
                                ctx.lineTo(w - 7, yl)
                                ctx.closePath()
                                ctx.fill()
                                if (scope.levelLine > 0) {
                                    ctx.globalAlpha = scope.levelLine
                                    ctx.beginPath()
                                    ctx.moveTo(0, Math.round(yl) + 0.5)
                                    ctx.lineTo(w, Math.round(yl) + 0.5)
                                    ctx.stroke()
                                    ctx.globalAlpha = 1
                                }
                            }
                        }

                        // The time cursors cross all panes and have their times in the first
                        var vc = scope.vCur && scope.vCur.g === g ? scope.vCur.y : []
                        ctx.strokeStyle = scope.ink
                        ctx.fillStyle = scope.ink
                        ctx.beginPath()
                        scope.tCur.forEach(x => {
                            ctx.moveTo(Math.round(x * w) + 0.5, top)
                            ctx.lineTo(Math.round(x * w) + 0.5, top + h)
                        })
                        vc.forEach(y => {
                            ctx.moveTo(0, Math.round(top + y * h) + 0.5)
                            ctx.lineTo(w, Math.round(top + y * h) + 0.5)
                        })
                        ctx.stroke()
                        ctx.textAlign = "right"
                        vc.forEach(y => ctx.fillText(scope.number(scope.valueAt(g, y)) + scope.unit(g, f), w - 4, top + y * h - 4))
                        scope.tCur.forEach(x => {
                            if (top === 0) {
                                ctx.textAlign = x > 0.8 ? "right" : "left"
                                ctx.fillText(scope.time(scope.timeAt(x)), x * w + (x > 0.8 ? -4 : 4), top + h - 6)
                            }
                        })

                        ctx.fillStyle = scope.muted
                        ctx.textAlign = "left"
                        ctx.fillText(scope.groupNames[g] + " · " + scope.number(scope.div[g]) + scope.unit(g, f) + "/div",
                                     6, top + 15)
                        if (!f) {
                            ctx.textAlign = "center"
                            ctx.fillText(qsTr("Run to capture"), w / 2, top + h / 2 - 6)
                        }
                    }

                    // Time from the trigger at every other division
                    function drawAxis(ctx, y) {
                        ctx.fillStyle = scope.muted
                        for (var i = 0; i <= 10; i += 2) {
                            ctx.textAlign = i === 0 ? "left" : i === 10 ? "right" : "center"
                            ctx.fillText(scope.time(scope.timeAt(i / 10)), width * i / 10, y)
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
                PhaseChips { text: qsTr("Voltage"); shift: 3; count: 4 }
                PhaseChips { text: qsTr("ADC"); shift: 7; count: 5 }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Text {
                        text: qsTr("ADC scale")
                        color: scope.normal
                        font.pointSize: 11
                    }

                    ComboBox {
                        Layout.fillWidth: true
                        model: [qsTr("Auto")].concat(scope.adcDivs.map(v => v + " V/div"))
                        currentIndex: settings.adcScale
                        onActivated: function(index) {
                            settings.adcScale = index
                            if (scope.frame) {
                                scope.rescale(scope.frame)
                                plot.requestPaint()
                            }
                        }
                    }
                }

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

                CheckBox {
                    text: qsTr("Show samples as points")
                    checked: settings.dots
                    onToggled: {
                        settings.dots = checked
                        scope.hit = null
                        plot.requestPaint()
                    }
                }

                SectionHeader { text: qsTr("Cursors") }

                RowLayout {
                    spacing: 6

                    Chip {
                        text: qsTr("Time")
                        checked: scope.tCur.length > 0
                        onClicked: scope.tCur = scope.tCur.length ? [] : [0.3, 0.7]
                    }

                    Chip {
                        text: qsTr("Value")
                        checked: scope.vCur !== null
                        onClicked: scope.vCur = scope.vCur ? null :
                                   {g: Math.max(0, [0, 1, 2].findIndex(g => settings.mask & scope.groupMasks[g])), y: [0.3, 0.7]}
                    }
                }

                SectionHeader { text: qsTr("Trigger") }

                SegmentedBar {
                    Layout.fillWidth: true
                    model: [qsTr("Auto"), qsTr("Normal"), qsTr("Free run")]
                    currentIndex: settings.mode
                    onActivated: function(index) {
                        settings.mode = index
                        scope.changed()
                    }
                }

                ComboBox {
                    Layout.fillWidth: true
                    enabled: settings.mode !== 2
                    model: scope.trigSources.map(s => s === scope.srcPos ? qsTr("Position") :
                                                      s === scope.srcFault ? qsTr("Fault") : scope.nameOf(s))
                    currentIndex: scope.trigSources.indexOf(scope.trigSrc)
                    onActivated: function(index) {
                        scope.trigSrc = scope.trigSources[index]
                        // The level shows on the plot of the channel
                        if (scope.levelTrig && !(settings.mask & 1 << scope.trigSrc)) {
                            settings.mask |= 1 << scope.trigSrc
                            scope.changed()
                        } else {
                            scope.retrigger()
                        }
                    }
                }

                SegmentedBar {
                    Layout.fillWidth: true
                    visible: scope.trigSrc !== scope.srcFault
                    enabled: settings.mode !== 2
                    model: scope.levelTrig ? [qsTr("Rising"), qsTr("Falling")] : [qsTr("Forward"), qsTr("Backward")]
                    currentIndex: scope.falling ? 1 : 0
                    onActivated: function(index) {
                        scope.falling = index === 1
                        scope.retrigger()
                    }
                }

                // Restarting the frame at each step of these would hold the plot while the slider moves
                SliderRow {
                    visible: scope.trigSrc === scope.srcPos
                    text: qsTr("Electrical angle")
                    unit: "°"
                    enabled: settings.mode !== 2
                    from: 0
                    to: 355
                    stepSize: 5
                    value: settings.angle
                    onMoved: {
                        settings.angle = value
                        scope.retrigger()
                    }
                }

                SliderRow {
                    visible: scope.levelTrig
                    text: qsTr("Level")
                    unit: scope.groupOf(scope.trigSrc) > 0 ? "V" : settings.raw ? qsTr("counts") : "A"
                    decimals: Math.max(0, -Math.floor(Math.log10(scope.levelStep)))
                    enabled: settings.mode !== 2
                    from: scope.levelRange[0]
                    to: scope.levelRange[1]
                    stepSize: scope.levelStep
                    // Depends on the range, so that it is set again after the range that the slider clamps it to
                    value: Math.min(Math.max(scope.trigLevel, from), to)
                    onMoved: {
                        settings[scope.levelKey] = value
                        scope.retrigger()
                        levelFade.restart()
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
                        scope.retrigger()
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

                Button {
                    Layout.fillWidth: true
                    Layout.topMargin: 10
                    text: qsTr("Reset to defaults")
                    onClicked: scope.reset()
                }
            }
        }
    }
}
