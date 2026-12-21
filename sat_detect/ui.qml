import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15

import Vedder.vesc.commands 1.0
import Vedder.vesc.configparams 1.0
import Vedder.vesc.utility 1.0

Item {
    id: container
    anchors.fill: parent
    anchors.margins: 10

    property Commands mCommands: VescIf.commands()
    property ConfigParams mMcConf: VescIf.mcConfig()
    property string textColor: Utility.getAppHexColor("lightText")
    property var plotColors: ["#4fc3f7", "#81c784", "#ffb74d", "#e57373", "#ba68c8", "#fff176"]

    // 1 LC-HFI, 2 flux observer, 0 nothing yet
    property int op: 0
    property bool running: false
    property bool stopping: false
    property int lastSeq: 0
    // The results of the last calibration, see send-item in the script
    property var res: null
    property var pts: []
    property var configChanges: []

    readonly property int opLcHfi: 1
    readonly property int opFlux: 2
    readonly property int sensorModeLcHfi: 10
    readonly property int observerFlux: 4
    readonly property int ccDecouplingCrossBemf: 3

    property var codes: [
        "Done",
        "Stopped",
        "The response was too weak to measure",
        "The rotor did not stay where the current pulled it. Free the shaft, or it is held by friction or a load",
        "The magnet pole could not be told from the other end of the rotor",
        "The responses under load did not fit the profile",
        "LC-HFI cannot use the result",
        "The motor configuration does not allow it. It needs FOC with V0 sampling at 20 to 40 kHz, a detected motor and current controller gains",
        "The motor must be off and at rest, and the other motor of a dual controller off as well",
        "An interrupt of the motor came late",
        "A current or the input voltage went out of its limits, or the current limits are too low",
        "A fault code, the kill switch or the app timeout stopped it",
        "It took longer than it may",
        "The firmware has no raw drive of the bridge for packages",
        "The connection to VESC Tool was lost"
    ]
    property var fluxStages: ["Aligning the rotor", "Lower current", "Checking the slope", "Releasing", "Settling",
        "Finding the axes", "Ramping the q current", "Damping"]

    ScrollView {
        id: scroll
        anchors.fill: parent
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

        ColumnLayout {
            width: scroll.availableWidth

            Text {
                Layout.fillWidth: true
                color: textColor
                wrapMode: Text.WordWrap
                text: "Measures what LC-HFI and the saturated flux observer need, with the motor turning freely and nothing on the shaft. " +
                      "The rotor turns back and forth a little. Detect the motor first: the calibrations start from its resistance, " +
                      "inductance and flux linkage, and use up to the motor current limit."
            }

            RowLayout {
                Layout.fillWidth: true

                Button {
                    Layout.fillWidth: true
                    text: "Flux Observer"
                    enabled: !running
                    onClicked: start(opFlux)
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: "Measures the resistance, the voltage lost in the dead time and how Lq saturates, for the saturated flux observer. About 2 seconds."
                    ToolTip.delay: 300
                }

                Button {
                    Layout.fillWidth: true
                    text: "LC-HFI"
                    enabled: !running
                    onClicked: start(opLcHfi)
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: "Finds the magnet pole, pulls the rotor to known angles and measures how load turns the saliency, for LC-HFI. About 15 seconds, longer on a motor with little saliency."
                    ToolTip.delay: 300
                }

                Button {
                    Layout.fillWidth: true
                    text: "Stop"
                    onClicked: {
                        if (fetchItem >= 0) {
                            status.text = "Stopped fetching the results"
                            finish()
                        } else {
                            stopping = true
                            sendCode("(stop)")
                            stopRetry.tries = 0
                            stopRetry.start()
                        }
                    }
                }

                Button {
                    Layout.fillWidth: true
                    text: "Apply"
                    enabled: !running && configChanges.length > 0
                    onClicked: applyDialog.open()
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: "Writes the result to the motor configuration"
                    ToolTip.delay: 300
                }

                Button {
                    Layout.fillWidth: true
                    text: "Reload"
                    enabled: !running
                    onClicked: mCommands.getMcconf()
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: "Reads the motor configuration from the controller again"
                    ToolTip.delay: 300
                }
            }

            Text {
                id: status
                Layout.fillWidth: true
                color: textColor
                wrapMode: Text.WordWrap
                text: "Ready"
            }

            Text {
                id: table
                Layout.fillWidth: true
                visible: text !== ""
                color: textColor
                wrapMode: Text.WordWrap
                textFormat: Text.RichText
            }

            TabBar {
                id: tabs
                Layout.fillWidth: true
                visible: contentWidth <= scroll.availableWidth
                property var names: ["Flux Q", "Lq", "Cross Response", "Saliency"]
                Repeater {
                    model: tabs.names
                    TabButton { text: modelData }
                }
                onCurrentIndexChanged: plot.requestPaint()
            }

            ComboBox {
                Layout.fillWidth: true
                visible: !tabs.visible
                model: tabs.names
                currentIndex: tabs.currentIndex
                onActivated: function(index) { tabs.currentIndex = index }
            }

            Canvas {
                id: plot
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(300, 0.8 * scroll.availableHeight, scroll.availableHeight - y)
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.reset()
                    var p = plotData(tabs.currentIndex)
                    drawPlot(ctx, width, height, p.series, p.xLabel, p.yLabel, p.note, p.fromZero)
                }
            }
        }
    }

    Dialog {
        id: applyDialog
        title: "Write to the Motor Configuration"
        modal: true
        focus: true
        width: Math.min(container.width - 20, 520)
        x: (container.width - width) / 2
        y: Math.max(0, (container.height - height) / 2)
        standardButtons: Dialog.Ok | Dialog.Cancel

        Text {
            width: parent.width
            color: textColor
            wrapMode: Text.WordWrap
            textFormat: Text.RichText
            text: changesText(configChanges)
        }

        onAccepted: applyConfig(configChanges)
    }

    // The calibration stops when the UI goes quiet for a second
    Timer {
        id: heartbeat
        interval: 250
        repeat: true
        running: container.running
        onTriggered: sendCode("(alive)")
    }

    // Stop is sent again until the calibration reports that it ended, as a short link dropout can lose it.
    // After 2 s without an answer the UI stops waiting, as after a longer dropout or a restart of the
    // script the end never comes, and the calibration stops by itself once the heartbeat ends.
    Timer {
        id: stopRetry
        interval: 200
        repeat: true
        property int tries: 0
        onTriggered: {
            if (!container.running || fetchItem >= 0) {
                stop()
            } else if (++tries > 10) {
                status.text = "No answer from the calibration"
                container.stop()
            } else {
                sendCode("(stop)")
            }
        }
    }

    function sendCode(str) {
        mCommands.sendCustomAppData(str + "\0")
    }

    function start(which) {
        stopRetry.stop()
        stopping = false
        lastSeq = 0
        op = which
        res = null
        pts = []
        configChanges = []
        table.text = ""
        running = true
        status.text = "Starting"
        plot.requestPaint()
        tabs.currentIndex = which === opFlux ? 0 : 2
        sendCode("(start " + which + " " + mMcConf.getParamDouble("foc_dt_us").toFixed(3) + ")")
    }

    function clip(x, lo, hi) {
        return Math.max(lo, Math.min(hi, x))
    }

    // The inductances of the firmware
    function pulseL() {
        var l = mMcConf.getParamDouble("foc_motor_l")
        var dl = mMcConf.getParamDouble("foc_motor_ld_lq_diff")
        return {ld: l - 0.5 * dl, lq: l + 0.5 * dl}
    }

    // The q axis model of the saturated flux observer, as foc_flux.c makes it from foc_flux_lq and
    // foc_flux_drop: the secant inductance is leak + (lq - leak) / sqrt(1 + knee iq^2).
    function fluxModel(pld, plq, pm, percent, drop) {
        var correction = percent > 0 ? 0.01 * percent : 1 / 0.9
        var lq = plq * correction
        if (!(drop > 0) || !(pm > 0)) {
            return {lq: lq, leak: lq, knee: 0}
        }
        drop = Math.min(drop, 0.95)
        var omd = 1 - drop
        var g = Math.min(1.1, pld / lq)
        var salient = clip((0.48 - g) * 5, 0, 1)
        var deep = salient * clip((drop - 0.08) * 12, 0, 1)
        var floor = (0.5 - 0.22 * deep) * pld
        var leak = Math.min(floor, lq * Math.min(0.5, 0.875 * omd))
        var part = leak / lq
        var ratio = (1 - part) / (1 - part - drop)
        return {lq: lq, leak: leak, knee: (ratio * ratio - 1) * Math.pow(lq / pm, 2)}
    }

    function secantAt(m, i) {
        return m.leak + (m.lq - m.leak) / Math.sqrt(1 + m.knee * i * i)
    }

    function configFlux() {
        var l = pulseL()
        return fluxModel(l.ld, l.lq, mMcConf.getParamDouble("foc_motor_flux_linkage"),
                         mMcConf.getParamDouble("foc_flux_lq"), mMcConf.getParamDouble("foc_flux_drop"))
    }

    // The largest q current of an LC-HFI profile over its load current
    function span(bias, floor) {
        return Math.min(1 / Math.sqrt(1 + bias * bias), Math.sqrt(Math.max(0, 1 - floor * floor)))
    }

    function configLcHfi() {
        var c = {
            invert: mMcConf.getParamBool("foc_lc_hfi_invert"),
            bias: mMcConf.getParamDouble("foc_lc_hfi_bias"),
            floor: mMcConf.getParamDouble("foc_lc_hfi_floor"),
            load: mMcConf.getParamDouble("foc_lc_hfi_load"),
            current: mMcConf.getParamDouble("foc_lc_hfi_current"),
            cross0: mMcConf.getParamDouble("foc_lc_hfi_cross__0"),
            cross1: mMcConf.getParamDouble("foc_lc_hfi_cross__1"),
            slot: mMcConf.getParamDouble("foc_lc_hfi_slot")
        }
        c.top = c.load * span(c.bias / 100, c.floor / 100)
        return c
    }

    // The controller keeps a hundredth as a float and cuts off what is below a hundredth when it sends the
    // value back. Some hundredths come back one lower. The nearest hundredth at or below the value in size
    // that comes back as it was sent.
    function returnedHundredth(value) {
        var n = Math.round(value * 100)
        for (var k = 0; k < 4; k++) {
            var kept = Math.fround(n / 100)
            var sent = Math.trunc(Math.fround(kept * 100))
            if (sent === n) {
                break
            }
            n = sent
        }
        return n / 100
    }

    // [name, value, unit, digits, int, configured]
    function changesFrom() {
        if (!res || res.code !== 0) {
            return []
        }
        if (op === opFlux) {
            var r = mMcConf.getParamDouble("foc_motor_r")
            if (!(res.percent >= 35 && res.percent <= 255 && res.drop >= 0 && res.drop <= 0.95 && res.deadUs > 0 &&
                  res.deadUs < 2 && res.r > 0 && res.r <= 1000 && res.r > 0.125 * r && res.r < 1.25 * r)) {
                return []
            }
            // Keep the current loop bandwidth Ki / R
            var ki = mMcConf.getParamDouble("foc_current_ki") * res.r / r
            return [
                ["foc_motor_r", res.r, "mΩ", 2, false, r],
                ["foc_current_ki", ki, "", 1, false, mMcConf.getParamDouble("foc_current_ki")],
                ["foc_dt_us", res.deadUs, "µs", 3, false, mMcConf.getParamDouble("foc_dt_us")],
                ["foc_flux_lq", res.percent, "%", 0, false, mMcConf.getParamDouble("foc_flux_lq")],
                ["foc_flux_drop", Math.round(res.drop * 1000) / 1000, "", 3, false, mMcConf.getParamDouble("foc_flux_drop")],
                ["foc_cc_decoupling", ccDecouplingCrossBemf, "", 0, true, mMcConf.getParamEnum("foc_cc_decoupling")],
                ["foc_observer_type", observerFlux, "", 0, true, mMcConf.getParamEnum("foc_observer_type")]
            ]
        }
        var c = configLcHfi()
        return [
            ["foc_lc_hfi_invert", res.invert ? 1 : 0, "", 0, true, c.invert ? 1 : 0],
            ["foc_lc_hfi_bias", Math.round(res.bias), "%", 0, false, c.bias],
            ["foc_lc_hfi_floor", Math.round(res.floor), "%", 0, false, c.floor],
            ["foc_lc_hfi_current", Math.round(res.current * 10) / 10, "A", 1, false, c.current],
            ["foc_lc_hfi_load", Math.round(res.load * 10) / 10, "A", 1, false, c.load],
            ["foc_lc_hfi_cross__0", returnedHundredth(res.cross0), "%", 2, false, c.cross0],
            ["foc_lc_hfi_cross__1", returnedHundredth(res.cross1), "%", 2, false, c.cross1],
            ["foc_lc_hfi_slot", returnedHundredth(res.slot), "%", 2, false, c.slot],
            ["foc_sensor_mode", sensorModeLcHfi, "", 0, true, mMcConf.getParamEnum("foc_sensor_mode")]
        ]
    }

    function shown(p, v) {
        return p[0] === "foc_motor_r" ? (v * 1e3).toFixed(2) : Number(v).toFixed(p[3])
    }

    function changesText(changes) {
        var s = "<table cellpadding='3'><tr><th align='left'>Parameter</th><th>Now</th><th>New</th></tr>"
        changes.forEach(function(p) {
            s += "<tr><td>" + p[0] + "</td><td align='right'>" + shown(p, p[5]) + "</td><td align='right'>" +
                    shown(p, p[1]) + " " + p[2] + "</td></tr>"
        })
        return s + "</table><p>The configuration is written to the controller.</p>"
    }

    function applyConfig(changes) {
        changes.forEach(function(p) {
            if (p[0] === "foc_lc_hfi_invert") {
                mMcConf.updateParamBool(p[0], p[1] !== 0, null)
            } else if (p[4]) {
                mMcConf.updateParamEnum(p[0], p[1], null)
            } else {
                mMcConf.updateParamDouble(p[0], p[1], null)
            }
        })
        mCommands.setMcconf(true)
        status.text = "Wrote " + changes.length + " parameters to the motor configuration"
        updateTable()
    }

    function row(name, measured, configured) {
        return "<tr><td>" + name + "</td><td align='right'>" + measured + "</td><td align='right'>" + configured + "</td></tr>"
    }

    // Which limit or idle check ended the calibration, see WHY_ in code.c
    function limitText(r) {
        if ((r.code !== 8 && r.code !== 10) || r.why === undefined) {
            return ""
        }
        var a = r.whyA.toFixed(1), b = r.whyB.toFixed(1)
        return [
            "",
            " The firmware stopped the drive at " + a + " V. The sum of the phase currents before reached " + b +
                " A, with an RMS of " + r.whyC.toFixed(1) + " A. It stops at its input voltage limits, when the motor current limits" +
                " went below the calibration current, or when the phase currents did not add up to zero.",
            " The input voltage went to " + a + " V from " + b + " V at the start, beyond the −11 % to +7 % that the calibration allows.",
            " The current reached " + a + " A, where this step allows " + b + " A.",
            " The drive asked for " + a + " A with an estimated current of " + b + " A, beyond what this step allows.",
            " The probe pulses did not fit in the " + a + " V that the drive left.",
            " The firmware refused a voltage of " + a + " V, where it takes up to " + b + " V.",
            " The calibration current of " + a + " A is below the " + b + " A that the current sensors resolve.",
            " The firmware did not start the drive, at " + a + " ERPM. It starts below 10 ERPM, with the motor off, no input holding it and its previous drive released.",
            " The firmware did not switch on the bridge, at " + a + " ERPM, as the phase currents read above its idle limit" +
                " in three samples in a row with the bridge off.",
            " The rotor did not come to rest within 0.75 s after a sequence: " + a + " ERPM at the end, up to " + b + " ERPM."
        ][r.why] || ""
    }

    function updateTable() {
        configChanges = changesFrom()
        plot.requestPaint()
        if (!res) {
            table.text = ""
            return
        }
        var s = "<table cellpadding='3'><tr><th align='left'></th><th>Measured</th><th>Configured</th></tr>"
        if (op === opFlux) {
            var cf = configFlux()
            var ok = res.code === 0
            s += row("Resistance (mΩ)", ok ? (res.r * 1e3).toFixed(2) : "", (mMcConf.getParamDouble("foc_motor_r") * 1e3).toFixed(2))
            s += row("Dead time (µs)", ok ? res.deadUs.toFixed(3) : "", mMcConf.getParamDouble("foc_dt_us").toFixed(3))
            s += row("Lq at low current (%)", ok ? res.percent.toFixed(0) : "", mMcConf.getParamDouble("foc_flux_lq").toFixed(0))
            s += row("Lq drop", ok ? res.drop.toFixed(3) : "", mMcConf.getParamDouble("foc_flux_drop").toFixed(3))
            s += row("Observer", ok ? "Saturated flux" : "", mMcConf.getParamEnum("foc_observer_type") === observerFlux ? "Saturated flux" : "Other")
            s += "</table><p>Swing current " + res.current.toFixed(1) + " A, peak " + res.peak.toFixed(1) + " A" +
                    (res.measured ? "" : ", without the q axis ramps: the response was small, so the values are estimates") +
                    ". Lq secant " + (res.secLow * 1e6).toFixed(1) + " µH at 30 % and " + (res.secHigh * 1e6).toFixed(1) +
                    " µH at 70 % of the current, pulse Lq " + (res.lq * 1e6).toFixed(1) + " µH." + limitText(res) + "</p>"
        } else {
            var c = configLcHfi()
            var good = res.code === 0
            var f = function(v, d) { return good ? Number(v).toFixed(d) : "" }
            s += row("Pole inverted", good ? (res.invert ? "Yes" : "No") : "", c.invert ? "Yes" : "No")
            s += row("d current bias (%)", f(res.bias, 0), c.bias.toFixed(0))
            s += row("Least d current (%)", f(res.floor, 0), c.floor.toFixed(0))
            s += row("Scan current (A)", f(res.current, 1), c.current.toFixed(1))
            s += row("Load current (A)", f(res.load, 1), c.load.toFixed(1))
            s += row("Cross response, linear (%)", f(res.cross0, 2), c.cross0.toFixed(2))
            s += row("Cross response, square (%)", f(res.cross1, 2), c.cross1.toFixed(2))
            s += row("Slots (%)", f(res.slot, 2), c.slot.toFixed(2))
            s += row("Sensor mode", good ? "LC-HFI" : "", mMcConf.getParamEnum("foc_sensor_mode") === sensorModeLcHfi ? "LC-HFI" : "Other")
            s += "</table><p>Saliency " + (res.saliency * 100).toFixed(1) + " %, SNR " + res.snr.toFixed(1) +
                    ", pole at " + res.angle.toFixed(0) + "°, peak current " + res.peak.toFixed(1) + " A" +
                    (good ? ", measured at " + res.places + " rotor angles" : "") + "." + limitText(res) + "</p>"
        }
        table.text = s
    }

    // Plot data of a tab: Flux Q, Lq, Cross Response, Saliency
    function plotData(tab) {
        var series = []
        var note = ""
        if (tab < 2) {
            var l = pulseL()
            var pm = mMcConf.getParamDouble("foc_motor_flux_linkage")
            var cf = configFlux()
            var top = res && op === opFlux ? res.current : mMcConf.getParamDouble("l_current_max")
            var mf = res && op === opFlux && res.code === 0 ? fluxModel(res.ld, res.lq, res.pm, res.percent, res.drop) : null
            var curve = function(m) {
                var out = []
                for (var k = -40; k <= 40; k++) {
                    var i = top * k / 40
                    var sec = secantAt(m, i)
                    out.push(tab === 0 ? [i, sec * i * 1e3] : [i, sec * 1e6])
                }
                return out
            }
            if (op === opFlux) {
                var meas = tab === 0 ? pts.map(function(p) { return [p[0], p[1] * 1e3] }) :
                        pts.filter(function(p) { return Math.abs(p[0]) > 0.1 * top }).map(function(p) { return [p[0], p[1] / p[0] * 1e6] })
                series.push({name: "Measured", pts: meas, color: plotColors[0], dots: true})
                if (res && res.secLow > 0) {
                    var sp = []
                    var secants = [[0.3, res.secLow], [0.7, res.secHigh]]
                    secants.forEach(function(s) {
                        var i = s[0] * res.current
                        sp.push(tab === 0 ? [i, s[1] * i * 1e3] : [i, s[1] * 1e6])
                        sp.push(tab === 0 ? [-i, -s[1] * i * 1e3] : [-i, s[1] * 1e6])
                    })
                    series.push({name: "Secants of the fit", pts: sp, color: plotColors[3], dots: true})
                }
            }
            if (mf) {
                series.push({name: "Model, measured", pts: curve(mf), color: plotColors[1], line: true})
            }
            series.push({name: "Model, configured", pts: curve(cf), color: plotColors[2], line: true})
            series.push({name: "Pulse Lq", pts: curve({lq: l.lq, leak: l.lq, knee: 0}), color: plotColors[4], line: true, dash: true})
            note = "Magnet flux " + (pm * 1e3).toFixed(2) + " mWb"
            return {series: series, xLabel: "Iq (A)", yLabel: tab === 0 ? "ψq (mWb)" : "Lq secant (µH)", note: note, fromZero: tab === 0}
        }
        var c = configLcHfi()
        var mine = res && op === opLcHfi && res.code === 0
        var topNow = mine ? res.load * res.span : c.top
        var fitCurve = function(c0, c1, top) {
            var out = []
            for (var k = -40; k <= 40; k++) {
                var x = k / 40
                out.push(tab === 2 ? [x * top, x * (c0 + c1 * Math.abs(x))] : [x * top, NaN])
            }
            return out
        }
        if (op === opLcHfi && pts.length > 0 && res) {
            var p2 = []
            pts.forEach(function(p) {
                var i = p[0] * res.load * res.span
                if (tab === 2) {
                    p2.push([i, p[1] * 100], [-i, -p[1] * 100])
                } else {
                    p2.push([i, p[2] * 100], [-i, p[2] * 100])
                }
            })
            series.push({name: "Measured", pts: p2, color: plotColors[0], dots: true})
            if (tab === 3) {
                series.push({name: "At rest", pts: [[0, res.saliency * 100]], color: plotColors[3], dots: true})
            }
        }
        if (tab === 2) {
            if (mine) {
                series.push({name: "Fit, measured", pts: fitCurve(res.cross0, res.cross1, topNow), color: plotColors[1], line: true})
            }
            if (c.current > 0) {
                series.push({name: "Fit, configured", pts: fitCurve(c.cross0, c.cross1, c.top), color: plotColors[2], line: true})
            }
            note = "The response across the pole of a carrier on it, of that along it. LC-HFI takes it out of the angle."
        } else {
            note = "What is left of the saliency for an estimate on the pole"
        }
        return {series: series, xLabel: "Iq (A)", yLabel: tab === 2 ? "Cross response (%)" : "Saliency (%)", note: note, fromZero: true}
    }

    function niceStep(range) {
        var s = Math.pow(10, Math.floor(Math.log(range / 5) / Math.LN10))
        var r = range / 5 / s
        return s * (r < 1.5 ? 1 : r < 3.5 ? 2 : 5)
    }

    function drawPlot(ctx, w, h, series, xLabel, yLabel, note, fromZero) {
        var x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity
        series.forEach(function(s) {
            (s.pts || []).forEach(function(p) {
                if (isFinite(p[0]) && isFinite(p[1])) {
                    x0 = Math.min(x0, p[0]); x1 = Math.max(x1, p[0])
                    y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1])
                }
            })
        })

        ctx.fillStyle = textColor
        ctx.strokeStyle = textColor
        ctx.font = "12px sans-serif"

        if (!isFinite(x0)) {
            ctx.fillText(running ? "Waiting for data..." : "No data", w / 2 - 40, h / 2)
            return
        }

        if (fromZero) {
            y0 = Math.min(y0, 0)
            y1 = Math.max(y1, 0)
        }
        if (x1 - x0 < 1e-9) { x0 -= 1; x1 += 1 }
        if (y1 - y0 < 1e-9) { y1 += 1 }
        var xs = niceStep(x1 - x0), ys = niceStep(y1 - y0)
        x0 = Math.floor(x0 / xs) * xs; x1 = Math.ceil(x1 / xs) * xs
        y0 = Math.floor(y0 / ys) * ys; y1 = Math.ceil(y1 / ys) * ys

        var l = 75, r = 10, t = 10, b = 50
        var px = function(x) { return l + (x - x0) / (x1 - x0) * (w - l - r) }
        var py = function(y) { return h - b - (y - y0) / (y1 - y0) * (h - t - b) }

        ctx.globalAlpha = 0.2
        ctx.beginPath()
        for (var x = x0; x <= x1 + xs / 2; x += xs) { ctx.moveTo(px(x), t); ctx.lineTo(px(x), h - b) }
        for (var y = y0; y <= y1 + ys / 2; y += ys) { ctx.moveTo(l, py(y)); ctx.lineTo(w - r, py(y)) }
        ctx.stroke()
        ctx.globalAlpha = 1
        var dec = function(s) { return Math.max(0, -Math.floor(Math.log(s) / Math.LN10)) }
        ctx.textAlign = "center"
        for (x = x0; x <= x1 + xs / 2; x += xs) { ctx.fillText(x.toFixed(dec(xs)), px(x), h - b + 15) }
        ctx.fillText(xLabel, l + (w - l - r) / 2, h - b + 32)
        ctx.textAlign = "right"
        for (y = y0; y <= y1 + ys / 2; y += ys) { ctx.fillText(y.toFixed(dec(ys)), l - 5, py(y) + 4) }
        ctx.textAlign = "left"
        ctx.fillText(note, l, h - 4)
        ctx.save()
        ctx.textAlign = "center"
        ctx.translate(14, t + (h - t - b) / 2)
        ctx.rotate(-Math.PI / 2)
        ctx.fillText(yLabel, 0, 0)
        ctx.restore()

        ctx.lineWidth = 2
        series.forEach(function(s) {
            ctx.strokeStyle = s.color
            ctx.fillStyle = s.color
            ctx.setLineDash(s.dash ? [6, 4] : [])
            var pts = s.pts.filter(function(p) { return isFinite(p[0]) && isFinite(p[1]) })
            if (s.line && pts.length > 1) {
                ctx.beginPath()
                ctx.moveTo(px(pts[0][0]), py(pts[0][1]))
                for (var i = 1; i < pts.length; i++) {
                    ctx.lineTo(px(pts[i][0]), py(pts[i][1]))
                }
                ctx.stroke()
            }
            if (s.dots) {
                pts.forEach(function(p) {
                    ctx.beginPath()
                    ctx.arc(px(p[0]), py(p[1]), 3, 0, 2 * Math.PI)
                    ctx.fill()
                })
            }
        })
        ctx.setLineDash([])

        var named = series.filter(function(s) { return s.name })
        ctx.globalAlpha = 0.7
        ctx.fillStyle = "#202020"
        ctx.fillRect(w - r - 198, t + 2, 196, named.length * 16 + 6)
        ctx.globalAlpha = 1
        var ly = t + 14
        named.forEach(function(s) {
            ctx.strokeStyle = s.color
            ctx.fillStyle = s.color
            ctx.beginPath()
            if (s.line) {
                ctx.setLineDash(s.dash ? [6, 4] : [])
                ctx.moveTo(w - r - 190, ly - 4)
                ctx.lineTo(w - r - 158, ly - 4)
                ctx.stroke()
            } else {
                ctx.arc(w - r - 174, ly - 4, 3, 0, 2 * Math.PI)
                ctx.fill()
            }
            ctx.fillStyle = textColor
            ctx.fillText(s.name, w - r - 152, ly)
            ly += 16
        })
        ctx.setLineDash([])
    }

    // The result item being fetched, see send-item in the script
    property int fetchItem: -1

    Timer {
        id: fetchTimer
        interval: 500
        repeat: true
        onTriggered: sendCode("(send-item " + fetchItem + ")")
    }

    function fetch(k) {
        fetchItem = k
        sendCode("(send-item " + k + ")")
        fetchTimer.restart()
    }

    function finish() {
        fetchTimer.stop()
        stopRetry.stop()
        fetchItem = -1
        running = false
        updateTable()
    }

    function stop() {
        stopRetry.stop()
        if (fetchItem < 0) {
            running = false
        }
    }

    Connections {
        target: mMcConf

        function onUpdated() {
            if (!running) {
                updateTable()
            }
        }
    }

    Connections {
        target: mCommands

        function onCustomAppDataReceived(data) {
            // Strings from LispBM end with a null
            var str = data.toString().replace(/\0/g, "")
            // Messages of the run start with a sequence number, which is acknowledged also when it repeats
            // because the acknowledge was lost, but handled only once
            var seq = parseInt(str)
            if (!isNaN(seq)) {
                sendCode("(ack " + seq + ")")
                if (!(seq > lastSeq)) {
                    return
                }
                lastSeq = seq
                str = str.substring(str.indexOf(" ") + 1)
            }
            var v = str.split(" ").slice(1).map(parseFloat)

            var item = ["res ", "pt ", "fin "].some(function(t) { return str.startsWith(t) })
            if (item) {
                if (v[0] !== fetchItem) {
                    return
                }
                v = v.slice(1)
            }

            if (str.startsWith("run ")) {
                status.text = op === opFlux ? (fluxStages[v[0]] || "Measuring") : "LC-HFI sequence " + (v[0] + 1)
            } else if (str === "busy") {
                status.text = "A calibration is already running"
                running = false
            } else if (str.startsWith("end ")) {
                var code = v[1]
                status.text = codes[code] || ("Failed with code " + code)
                if (stopRetry.running || code === 13) {
                    finish()
                } else {
                    fetch(0)
                }
            } else if (str.startsWith("res ")) {
                if (v.length >= 16 && v[0] === opFlux) {
                    res = {code: v[1], percent: v[2], drop: v[3], deadUs: v[4], r: v[5], measured: v[6] !== 0, current: v[7],
                        peak: v[8], pm: v[9], secLow: v[10], secHigh: v[11], motion: v[12], ld: v[13], lq: v[14], bus: v[15],
                        why: v[16], whyA: v[17], whyB: v[18], whyC: v[19]}
                } else if (v.length >= 19 && v[0] === opLcHfi) {
                    res = {code: v[1], invert: v[2] !== 0, bias: v[3], floor: v[4], load: v[5], current: v[6], cross0: v[7],
                        cross1: v[8], slot: v[9], angle: v[10], peak: v[11], snr: v[12], saliency: v[13], span: v[14],
                        places: v[15], ld: v[16], lq: v[17], bus: v[18], why: v[19], whyA: v[20], whyB: v[21],
                        whyC: v[22]}
                }
                pts = []
                fetch(1)
            } else if (str.startsWith("pt ")) {
                pts = pts.concat([v])
                fetch(fetchItem + 1)
            } else if (str.startsWith("fin ")) {
                finish()
            }
        }
    }
}
