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
    property var points: []
    property real lambdaMeas: -1
    property bool running: false
    property bool failed: false
    property var plotColors: ["#4fc3f7", "#81c784", "#ffb74d", "#e57373", "#ba68c8", "#fff176", "#4db6ac", "#f06292"]
    property string textColor: Utility.getAppHexColor("lightText")

    // Shows its tip on hover and on press, as there is no hover on touch screens
    component Label: Text {
        property string tip
        color: textColor
        MouseArea { id: tipArea; anchors.fill: parent; hoverEnabled: true }
        ToolTip.visible: tipArea.containsMouse || tipArea.pressed
        ToolTip.text: tip
        ToolTip.delay: 300
    }

    // Shows the tip of its label on hover as well
    component Param: SpinBox {
        property Label label
        Layout.fillWidth: true
        editable: true
        // Off by default on some platforms
        hoverEnabled: true
        ToolTip.visible: hovered
        ToolTip.text: label.tip
        ToolTip.delay: 300
    }

    Component.onCompleted: {
        current.value = Math.round(mMcConf.getParamDouble("l_current_max") * 0.8)
    }

    // Scrolls when there is no room for the plot, such as in portrait on a phone
    ScrollView {
        id: scroll
        anchors.fill: parent
        contentWidth: availableWidth

        ColumnLayout {
            width: scroll.availableWidth

            GridLayout {
                Layout.fillWidth: true
                columns: container.width > 700 ? 4 : 2

                Label { id: lbl1; text: "Max Current (A)"; tip: "Current amplitude of the MTPA sweep and the highest current of the saturation map. The controller, the motor and the supply must deliver it in pulses." }
                Param { label: lbl1; id: current; from: 1; to: 1000; value: 50 }
                Label { id: lbl2; text: "Speed (ERPM)"; tip: "Speed during the measurement, negative for the other direction. High enough for the back-EMF to be well above the resistive voltage drop, low enough to stay below the voltage limit at the test current. Points at the voltage limit are left out." }
                Param { label: lbl2; id: erpm; from: -200000; to: 200000; stepSize: 500; value: 5000 }
                Label { id: lbl3; text: "Angle Start (°)"; tip: "First current angle, from the q axis towards negative id. Not used with MTPA only, which starts at the firmware MTPA angle." }
                Param { label: lbl3; id: angleStart; enabled: !search.checked; from: 0; to: 85; value: 0 }
                Label { id: lbl4; text: "Angle End (°)"; tip: "Last current angle. Keep it somewhat below 90°, as the pulse directions are told apart by the sign of the measured iq." }
                Param { label: lbl4; id: angleEnd; from: 0; to: 85; value: 60 }
                Label { id: lbl5; text: "Angle Step (°)"; tip: "Angle between the points. Smaller steps locate the maximum better through the least-squares fit, as long as there are enough pulse pairs for the noise." }
                Param { label: lbl5; id: angleStep; from: 1; to: 30; value: 5 }
                Label { id: lbl6; text: "Map Currents"; tip: "Number of currents of the saturation map, evenly spaced up to the max current." }
                Param { label: lbl6; id: mapCurrents; from: 2; to: 12; value: 6 }
                Label { id: lbl7; text: "Pulse Pairs"; tip: "Positive and negative torque pulses averaged per point. The noise falls with the square root of the count." }
                Param { label: lbl7; id: pairs; from: 2; to: 50; value: 10 }
                Label { id: lbl8; text: "Pulse (ms)"; tip: "Length of each pulse, of which the first quarter is not measured while the currents settle. Shorter pulses change the speed less at high current. With a load motor, pulses of around 200 ms average more." }
                Param { label: lbl8; id: pulseMs; from: 5; to: 2000; value: 20 }
                Label {
                    id: lbl10
                    text: "Speed Held By"
                    tip: "Motor: the motor spins up by itself and must be free to spin. Load VESC: a VESC on the CAN bus drives a coupled motor in speed control. " +
                         "External Dyno: a dyno holds the speed, set it to the speed above before starting. With the speed held, every pulse reverses the torque " +
                         "and the pulses can be longer."
                }
                ComboBox {
                    id: speedMode
                    Layout.fillWidth: true
                    model: ["Motor", "Load VESC", "External Dyno"]
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: lbl10.tip
                    ToolTip.delay: 300
                }
                Label { id: lbl9; text: "Load CAN ID"; tip: "CAN ID of the VESC driving the coupled load motor." }
                Param { label: lbl9; id: loadId; enabled: speedMode.currentIndex === 1; from: 0; to: 254; value: 0 }
            }

            CheckBox {
                id: search
                Layout.fillWidth: true
                text: "MTPA only"
                hoverEnabled: true
                ToolTip.visible: hovered
                ToolTip.delay: 300
                ToolTip.text: "Only measures the angles needed for the maximum torque, faster than all angles. Starts at the firmware MTPA angle " +
                              "for the first current and at the previous maximum for the next ones, and steps towards higher torque until it drops."
            }

            RowLayout {
                Layout.fillWidth: true

                Button {
                    Layout.fillWidth: true
                    text: "MTPA Sweep"
                    enabled: !running
                    onClicked: start([current.value])
                }

                Button {
                    Layout.fillWidth: true
                    text: "Saturation Map"
                    enabled: !running
                    onClicked: {
                        var c = []
                        for (var i = 1; i <= mapCurrents.value; i++) {
                            c.push(current.value * i / mapCurrents.value)
                        }
                        start(c)
                    }
                }

                Button {
                    Layout.fillWidth: true
                    text: "Stop"
                    onClicked: sendCode("(stop)")
                }

                Button {
                    Layout.fillWidth: true
                    text: "Copy CSV"
                    enabled: points.length > 0
                    onClicked: {
                        clip.text = csv()
                        clip.selectAll()
                        clip.copy()
                    }
                }
            }

            // From the realtime data that VESC Tool polls, such as with RT streaming on. Reached is the same
            // condition as the library uses before it measures.
            Text {
                id: rpmText
                property real rpm: NaN
                property bool reached: Math.abs(rpm - erpm.value) < 0.03 * Math.abs(erpm.value)
                Layout.fillWidth: true
                color: reached ? plotColors[1] : textColor
                text: isNaN(rpm) ? "Speed: no realtime data, enable polling to see it" :
                                   "Speed: " + rpm.toFixed(0) + " ERPM" + (reached ? ", reached" : ", target " + erpm.value)
            }

            Text {
                id: status
                Layout.fillWidth: true
                color: textColor
                wrapMode: Text.WordWrap
                text: "The motor is pulsed with the current at each angle at the speed. Without a load VESC or dyno holding the speed it spins up " +
                      "by itself and must be free to spin."
            }

            TabBar {
                id: tabs
                Layout.fillWidth: true
                TabButton { text: "Torque" }
                TabButton { text: "MTPA Angle" }
                TabButton { text: "Flux D" }
                TabButton { text: "Flux Q" }
                onCurrentIndexChanged: plot.requestPaint()
            }

            Canvas {
                id: plot
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(300, scroll.availableHeight - y)
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    var ctx = getContext("2d")
                    ctx.reset()
                    var p = plotData(tabs.currentIndex)
                    drawPlot(ctx, width, height, p.series, p.xLabel, p.yLabel, p.note, tabs.currentIndex < 2)
                }
            }
        }
    }

    TextEdit { id: clip; visible: false }

    function sendCode(str) {
        mCommands.sendCustomAppData(str + "\0")
    }

    function start(currents) {
        points = []
        lambdaMeas = -1
        running = true
        failed = false
        plot.requestPaint()
        var cur = currents.map(function(c) { return c.toFixed(2) }).join(" ")
        // The search starts on the grid of the angle step, at the firmware angle for the first current
        var a = search.checked ? Math.round(formulaAngle(currents[0]) / angleStep.value) * angleStep.value : angleStart.value
        sendCode("(start '(" + cur + ") " + a + " " + erpm.value + " " + angleEnd.value + " " + angleStep.value +
                 " " + pairs.value + " " + pulseMs.value + " " + (search.checked ? "t" : "nil") + " " + [-1, loadId.value, -2][speedMode.currentIndex] + ")")
    }

    // The machine parameters in the configuration, for the model lines
    function motor() {
        var l = mMcConf.getParamDouble("foc_motor_l")
        var dl = mMcConf.getParamDouble("foc_motor_ld_lq_diff")
        return {
            lambda: mMcConf.getParamDouble("foc_motor_flux_linkage"),
            ld: l - 0.5 * dl,
            lq: l + 0.5 * dl,
            dl: dl
        }
    }

    // The angle in degrees that the firmware MTPA uses at current i, from the q axis
    function formulaAngle(i) {
        var m = motor()
        if (m.dl === 0 || i <= 0) {
            return 0
        }
        var s = (Math.sqrt(m.lambda * m.lambda + 8 * m.dl * m.dl * i * i) - m.lambda) / (4 * m.dl * i)
        return Math.asin(Math.min(s, 1)) * 180 / Math.PI
    }

    function currentList() {
        var c = []
        for (var i = 0; i < points.length; i++) {
            if (c.indexOf(points[i].cur) < 0) {
                c.push(points[i].cur)
            }
        }
        return c
    }

    // At the voltage limit the currents and voltages do not follow the commands
    function atLimit(p) {
        return p.duty > 0.98 * mMcConf.getParamDouble("l_max_duty")
    }

    // The plots use the measured current angle and amplitude, as the currents do not follow the
    // commands exactly, e.g. without back-EMF decoupling in the current controller while the speed changes
    function meanAmp(pts) {
        return pts.reduce(function(s, p) { return s + p.mi }, 0) / pts.length
    }

    function pointsAt(cur) {
        return points.filter(function(p) { return p.cur === cur && !atLimit(p) }).sort(function(a, b) { return a.ma - b.ma })
    }

    function setStatus(str) {
        var n = points.filter(atLimit).length
        var rej = points.reduce(function(s, p) { return s + p.rej }, 0)
        var vMin = Math.min.apply(null, points.map(function(p) { return p.vMin }))
        var vMax = Math.max.apply(null, points.map(function(p) { return p.vMax }))
        status.text = str +
                (points.length > 0 ? ". Input " + vMin.toFixed(1) + " - " + vMax.toFixed(1) + " V" : "") +
                (rej > 0 ? ". " + rej + " pulses with a bad speed estimate left out" : "") +
                (n > 0 ? ". " + n + " points at the voltage limit left out, lower the speed to measure them" : "")
    }

    // Angle of the highest value of key, from a least-squares parabola through the points within 10 degrees
    // of the highest one. The curve is flat at the top, and the noise moved a parabola through only the
    // neighbors by several degrees.
    function peakAngle(pts, key) {
        if (pts.length === 0) {
            return NaN
        }
        var k = 0
        for (var i = 1; i < pts.length; i++) {
            if (pts[i][key] > pts[k][key]) {
                k = i
            }
        }
        var a0 = pts[k].ma
        var sel = pts.filter(function(p) { return Math.abs(p.ma - a0) <= 10.01 })
        if (sel.length < 3) {
            return a0
        }

        // Normal equations of y = c0 + c1 * x + c2 * x^2, with x from a0, solved with Cramer's rule
        var s = [0, 0, 0, 0, 0], t = [0, 0, 0]
        sel.forEach(function(p) {
            var x = p.ma - a0
            for (var n = 0; n < 5; n++) {
                s[n] += Math.pow(x, n)
            }
            for (n = 0; n < 3; n++) {
                t[n] += Math.pow(x, n) * p[key]
            }
        })
        var m = [[s[0], s[1], s[2]], [s[1], s[2], s[3]], [s[2], s[3], s[4]]]
        var det = function(a) {
            return a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) -
                    a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) +
                    a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
        }
        var withT = function(j) { return m.map(function(r, n) { var c = r.slice(); c[j] = t[n]; return c }) }
        var d = det(m)
        var c1 = det(withT(1)) / d
        var c2 = det(withT(2)) / d

        // Only a maximum within the fitted points, otherwise the highest point
        var xs = sel.map(function(p) { return p.ma - a0 })
        var x = -c1 / (2 * c2)
        return c2 < 0 && x >= Math.min.apply(null, xs) && x <= Math.max.apply(null, xs) ? a0 + x : a0
    }

    function plotData(tab) {
        var cl = currentList()
        var series = []
        var m = motor()

        if (tab === 0) {
            for (var i = 0; i < cl.length; i++) {
                var pts = pointsAt(cl[i])
                if (pts.length === 0) {
                    continue
                }
                var col = plotColors[i % plotColors.length]
                var tMax = Math.max.apply(null, pts.map(function(p) { return p.t }))
                var aMax = Math.max.apply(null, pts.map(function(p) { return p.acc }))
                series.push({name: meanAmp(pts).toFixed(1) + " A", color: col, line: true, dots: true,
                                pts: pts.map(function(p) { return [p.ma, p.t] })})
                if (aMax > 0) {
                    series.push({color: col, line: true, dash: true,
                                    pts: pts.map(function(p) { return [p.ma, p.acc * tMax / aMax] })})
                }
                series.push({color: col, vline: formulaAngle(meanAmp(pts))})
            }
            return {series: series, xLabel: "Measured current angle from q axis (°)", yLabel: "Torque (Nm)",
                note: "Solid: from the voltages. Dashed: from the acceleration, scaled. Vertical: firmware MTPA"}
        }

        if (tab === 1) {
            var meas = [], measAcc = [], form = []
            for (i = 0; i < cl.length; i++) {
                pts = pointsAt(cl[i])
                if (pts.length === 0) {
                    continue
                }
                meas.push([meanAmp(pts), peakAngle(pts, "t")])
                // There is no acceleration with a load motor holding the speed
                if (pts.some(function(p) { return p.acc > 0 })) {
                    measAcc.push([meanAmp(pts), peakAngle(pts, "acc")])
                }
            }
            var iMax = meas.length > 0 ? Math.max.apply(null, meas.map(function(m) { return m[0] })) : current.value
            for (i = 1; i <= 50; i++) {
                form.push([iMax * i / 50, formulaAngle(iMax * i / 50)])
            }
            series.push({name: "Measured (voltages)", color: plotColors[0], line: true, dots: true, pts: meas})
            series.push({name: "Measured (acceleration)", color: plotColors[1], dots: true, pts: measAcc})
            series.push({name: "Firmware MTPA", color: plotColors[2], line: true, dash: true, pts: form})
            return {series: series, xLabel: "Measured current (A)", yLabel: "MTPA angle (°)", note: ""}
        }

        var isD = tab === 2
        var xMin = 0, xMax = 0
        for (i = 0; i < cl.length; i++) {
            pts = pointsAt(cl[i])
            if (pts.length === 0) {
                continue
            }
            series.push({name: meanAmp(pts).toFixed(1) + " A", color: plotColors[i % plotColors.length], line: true, dots: true,
                            pts: pts.map(function(p) { return isD ? [p.id, p.pd] : [p.iq, p.pq] })})
            pts.forEach(function(p) {
                var x = isD ? p.id : p.iq
                xMin = Math.min(xMin, x)
                xMax = Math.max(xMax, x)
            })
        }
        if (isD) {
            series.push({name: "λ + Ld·id (config)", color: textColor, line: true, dash: true,
                            pts: [[xMin, m.lambda + m.ld * xMin], [0, m.lambda]]})
            if (lambdaMeas > 0) {
                series.push({name: "λ measured", color: textColor, dots: true, pts: [[0, lambdaMeas]]})
            }
            return {series: series, xLabel: "id (A)", yLabel: "ψd (Wb)", note: "Saturation shows as the distance from the dashed line"}
        }
        series.push({name: "Lq·iq (config)", color: textColor, line: true, dash: true,
                        pts: [[0, 0], [xMax, m.lq * xMax]]})
        return {series: series, xLabel: "iq (A)", yLabel: "ψq (Wb)", note: "Saturation shows as the distance from the dashed line"}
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
        }
        if (x1 - x0 < 1e-9) { x0 -= 1; x1 += 1 }
        if (y1 - y0 < 1e-9) { y1 += 1 }
        var xs = niceStep(x1 - x0), ys = niceStep(y1 - y0)
        x0 = Math.floor(x0 / xs) * xs; x1 = Math.ceil(x1 / xs) * xs
        y0 = Math.floor(y0 / ys) * ys; y1 = Math.ceil(y1 / ys) * ys

        var l = 75, r = 10, t = 10, b = 50
        var px = function(x) { return l + (x - x0) / (x1 - x0) * (w - l - r) }
        var py = function(y) { return h - b - (y - y0) / (y1 - y0) * (h - t - b) }

        // Grid and tick labels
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

        // Series
        ctx.lineWidth = 2
        series.forEach(function(s) {
            ctx.strokeStyle = s.color
            ctx.fillStyle = s.color
            ctx.setLineDash(s.dash || s.vline !== undefined ? [6, 4] : [])
            if (s.vline !== undefined) {
                ctx.beginPath()
                ctx.moveTo(px(s.vline), t)
                ctx.lineTo(px(s.vline), h - b)
                ctx.stroke()
                return
            }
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

        // Legend
        var named = series.filter(function(s) { return s.name })
        ctx.globalAlpha = 0.7
        ctx.fillStyle = "#202020"
        ctx.fillRect(w - r - 178, t + 2, 176, named.length * 16 + 6)
        ctx.globalAlpha = 1
        var ly = t + 14
        series.forEach(function(s) {
            if (s.name) {
                ctx.fillStyle = s.color
                ctx.fillRect(w - r - 170, ly - 8, 12, 8)
                ctx.fillStyle = textColor
                ctx.fillText(s.name, w - r - 152, ly)
                ly += 16
            }
        })
    }

    function csv() {
        var res = "current,angle,id,iq,psi_d,psi_q,torque,acc,duty_max,rejected,v_in_min,v_in_max\n"
        points.forEach(function(p) {
            res += [p.cur, p.angle, p.id, p.iq, p.pd, p.pq, p.t, p.acc, p.duty, p.rej, p.vMin, p.vMax].join(",") + "\n"
        })
        if (lambdaMeas > 0) {
            res += "lambda," + lambdaMeas + "\n"
        }
        return res
    }

    property var errors: ({"-1": "Stopped", "-2": "Stopped by a fault", "-3": "Speed not reached or not held",
                           "-4": "The firmware is too old"})

    Connections {
        target: mCommands

        function onValuesReceived(values, mask) {
            rpmText.rpm = values.rpm
        }

        function onCustomAppDataReceived(data) {
            // Strings from LispBM end with a null
            var str = data.toString().replace(/\0/g, "")
            var v = str.split(" ").slice(1).map(parseFloat)

            if (str.startsWith("pt ")) {
                // Points are sent again after each current, so a repeat replaces the earlier copy
                points = points.filter(function(p) { return p.cur !== v[0] || p.angle !== v[1] }).concat([{cur: v[0], angle: v[1], id: v[2], iq: v[3], pd: v[4], pq: v[5], t: v[6], acc: v[7], duty: v[8],
                                            rej: v[9], vMin: v[10], vMax: v[11],
                                            ma: Math.atan2(-v[2], v[3]) * 180 / Math.PI, mi: Math.hypot(v[2], v[3])}])
                setStatus("Measuring at " + v[0].toFixed(1) + " A")
                plot.requestPaint()
            } else if (str.startsWith("cur ")) {
                setStatus("Measuring at " + v[1].toFixed(1) + " A")
            } else if (str.startsWith("lambda ")) {
                lambdaMeas = v[0]
            } else if (str.startsWith("err ")) {
                setStatus(errors[v[0].toString()] || ("Error " + v[0]))
                failed = true
            } else if (str === "done") {
                running = false
                if (!failed) {
                    setStatus("Done, " + points.length + " points")
                }
                plot.requestPaint()
            }
        }
    }
}
