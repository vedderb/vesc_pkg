import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15

import Vedder.vesc.commands 1.0
import Vedder.vesc.configparams 1.0
import Vedder.vesc.utility 1.0

// Not up to date: this package lags behind the other packages and the firmware, and still reads and writes the
// saturation model of foc_sat_iq, foc_sat_ik and foc_sat_id, which firmware 8.00 replaced with the parameters of
// the model that Standstill Saturation and Saturation Detection fit. Bring it up to date before it is used again.
Item {
    id: container
    anchors.fill: parent
    anchors.margins: 10

    property Commands mCommands: VescIf.commands()
    property ConfigParams mMcConf: VescIf.mcConfig()
    property var points: []
    property real lambdaMeas: -1
    property int lastSeq: 0
    property var fit: null
    // The parameters that apply writes, from the last measurement
    property var configChanges: []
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

    // The d axis current levels of the plots, as fractions of the largest that was measured
    property var levels: [0, 0.25, 0.5, 0.75]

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
                    onClicked: {
                        sendCode("(stop)")
                        stopRetry.start()
                    }
                }

                Button {
                    Layout.fillWidth: true
                    text: "Apply"
                    enabled: !running && configChanges.length > 0
                    onClicked: applyDialog.open()
                    hoverEnabled: true
                    ToolTip.visible: hovered
                    ToolTip.text: "Writes the fitted inductances, current controller Kp and saturation model to the motor configuration"
                    ToolTip.delay: 300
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

            Text {
                id: fitInfo
                Layout.fillWidth: true
                visible: text !== ""
                color: textColor
                wrapMode: Text.WordWrap
            }

            Text {
                id: configInfo
                Layout.fillWidth: true
                visible: text !== ""
                color: textColor
                wrapMode: Text.WordWrap
                textFormat: Text.RichText
            }

            TabBar {
                id: tabs
                Layout.fillWidth: true
                // The ComboBox below takes its place where the tabs do not fit, such as in portrait on a phone,
                // where the bar would scroll with half of the tabs out of sight
                visible: contentWidth <= scroll.availableWidth
                property var names: ["Torque", "Flux Q", "Flux D", "Inductance", "MTPA Angle", "Observer", "Model", "Incremental"]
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
                Layout.preferredHeight: Math.max(300, scroll.availableHeight - y)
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

    TextEdit { id: clip; visible: false }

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

    // Stop is sent again until the run reports that it is done, as a short link dropout can lose it
    Timer {
        id: stopRetry
        interval: 200
        repeat: true
        onTriggered: {
            if (container.running) {
                sendCode("(stop)")
            } else {
                stop()
            }
        }
    }

    function sendCode(str) {
        mCommands.sendCustomAppData(str + "\0")
    }

    function start(currents) {
        // Otherwise a Stop still being sent could stop the new run
        stopRetry.stop()
        lastSeq = 0
        points = []
        lambdaMeas = -1
        fit = null
        configChanges = []
        fitInfo.text = ""
        configInfo.text = ""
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
        var lambda = mMcConf.getParamDouble("foc_motor_flux_linkage")
        return {
            lambda: lambda,
            // The flux linkage that the d axis flux of the map is the change from: psi-d at zero current from
            // the fit, as the configured one can differ from it, which would show in the apparent Ld
            psiM: fit && fit.useD ? fit.lambda : lambda,
            pp: mMcConf.getParamInt("si_motor_poles") / 2,
            l: l,
            ld: l - 0.5 * dl,
            lq: l + 0.5 * dl,
            dl: dl
        }
    }

    // The angle in degrees that the firmware MTPA uses at current i, from the q axis
    function formulaAngle(i) {
        var m = motor()
        if (i <= 0) {
            return 0
        }
        // With the saturation model the firmware runs the formula with Lq - Ld of the model, also without
        // saliency at zero current
        var cm = configModel(satMtpa)
        return cm ? modelMtpaAngle(cm, m.lambda, i) : idToAngle(mtpaFormula(m.lambda, m.dl, i), i)
    }

    // The d axis current of the firmware MTPA formula at current i, with dl = Lq - Ld, as the firmware computes
    // it: (lambda - sqrt(lambda^2 + 8 * dl^2 * i^2)) / (4 * dl), without the division by dl, so that it goes to
    // zero with dl
    function mtpaFormula(lambda, dl, i) {
        var rootSum = lambda + Math.sqrt(lambda * lambda + 8 * dl * dl * i * i)
        return rootSum > 1e-9 ? -2 * dl * i * i / rootSum : 0
    }

    // The angle in degrees from the q axis towards negative id of the d axis current id at current i
    function idToAngle(id, i) {
        return Math.asin(Math.max(-1, Math.min(1, -id / i))) * 180 / Math.PI
    }

    // The bits of the saturation compensation: what uses the saturation model in the firmware
    property int satObserver: 1
    property int satMtpa: 2
    property int satDecoupling: 4
    property int satKp: 8

    function satBits() {
        return mMcConf.hasParam("foc_sat_iq") && mMcConf.isParamBitfield("foc_sat_comp_mode") ?
                    mMcConf.getParamInt("foc_sat_comp_mode") : 0
    }

    // The saturation model in the configuration, when the firmware uses it for bit, or null
    function configModel(bit) {
        if (!(satBits() & bit)) {
            return null
        }
        var m = motor()
        var inv = function(x) { return Math.abs(x) > 0.01 ? 1 / x : 0 }
        return {lq0: m.lq, ld0: m.ld, iqInv: inv(mMcConf.getParamDouble("foc_sat_iq")),
                idInv: inv(mMcConf.getParamDouble("foc_sat_id")), ixInv: inv(mMcConf.getParamDouble("foc_sat_ix")),
                ik: mMcConf.hasParam("foc_sat_ik") ? Math.max(mMcConf.getParamDouble("foc_sat_ik"), 0) : 0}
    }

    /*
     * The saturation model of the firmware with three currents and a knee: 1 / Lq grows linearly with id, and
     * with |iq| above the knee current Ik, below which Lq stays nearly flat, 1 / Ld grows linearly with id, and
     * the drop of the d axis flux with iq follows from the cross term of Lq, as the flux is reciprocal:
     * d psi-d / d iq = d psi-q / d id. The exact integral of that has a log, and the mean of psi-q^2 and
     * psi-q * Lq0 * iq is within 4 % of it until Lq has halved.
     *
     * f holds Lq0, Ld0, Ik and the inverses of the currents, which are 0 when off. The denominators are
     * limited, as beyond the measured currents they can reach zero.
     */
    function lqAt(f, id, iq) {
        return f.lq0 / Math.max(1 + kneeCurrent(f.ik, iq) * f.iqInv + id * f.ixInv, 0.5)
    }

    // sqrt(iq^2 + Ik^2) - Ik, which is |iq| without the knee, and grows with iq^2 / (2 Ik) below it
    function kneeCurrent(ik, iq) {
        return ik > 0 ? Math.sqrt(iq * iq + ik * ik) - ik : Math.abs(iq)
    }

    function ldAt(f, id) {
        return f.ld0 / Math.max(1 + id * f.idInv, 0.5)
    }

    function crossD(f, psiQ, iq) {
        return -psiQ * (psiQ + f.lq0 * iq) * f.ixInv / (4 * f.lq0)
    }

    // [psi-d, psi-q] of the model, with psi-d the change from the flux linkage
    function modelAt(f, id, iq) {
        var psiQ = lqAt(f, id, iq) * iq
        return [ldAt(f, id) * id + crossD(f, psiQ, iq), psiQ]
    }

    /*
     * The MTPA angle that the firmware would run at current i with the model: its MTPA formula, with Lq - Ld
     * of the model at the measured currents, every control cycle. That settles where the formula gives the
     * current it was evaluated at, which is iterated to here. Each step leaves a fraction of the error that
     * saturation keeps well below one.
     */
    function modelMtpaAngle(f, lambda, i) {
        var id = 0
        for (var k = 0; k < 50; k++) {
            var iq = Math.sqrt(Math.max(i * i - id * id, 0))
            var next = mtpaFormula(lambda, lqAt(f, id, iq) - ldAt(f, id), i)
            var done = Math.abs(next - id) < 1e-4 * i
            id = next
            if (done) {
                break
            }
        }
        return idToAngle(id, i)
    }

    /*
     * The incremental inductances of the model at id and iq, the change of the flux with the current, as the
     * firmware computes them, see foc_sat_update. The current controllers and HFI see these. They fall faster
     * with saturation than the apparent ones. Where a denominator is limited the inductance is constant.
     * ldq is d psi-q / d id, which by reciprocity is about d psi-d / d iq.
     */
    function incModelAt(f, id, iq) {
        var ik = f.ik > 0 ? f.ik : 0
        var u = kneeCurrent(ik, iq) + ik
        var dq = 1 + (u - ik) * f.iqInv + id * f.ixInv
        var dd = 1 + id * f.idInv
        var lq = f.lq0 / Math.max(dq, 0.5), ld = f.ld0 / Math.max(dd, 0.5)
        var qLin = dq > 0.5
        var knee = ik > 0 ? ik * (u - ik) * f.iqInv / u : 0
        var dlq = qLin ? -lq * f.ixInv / dq : 0
        return {lqq: qLin ? lq * (1 + id * f.ixInv - knee) / dq : lq, ldq: iq * dlq,
                ldd: (dd > 0.5 ? ld / dd : ld) - iq * iq * (2 * lq + f.lq0) * f.ixInv / (4 * f.lq0) * dlq}
    }

    // The inductance that the firmware observer uses at id and iq: the q axis inductance of the saturation
    // model when it is configured, or else the one between Ld and Lq with the angle of the current
    function firmwareL(m, id, iq) {
        var cm = configModel(satObserver)
        if (cm) {
            return lqAt(cm, id, iq)
        }
        var l = m.l
        if (m.dl !== 0 && (Math.abs(id) > 0.1 || Math.abs(iq) > 0.1)) {
            l = l - m.dl / 2 + m.dl * iq * iq / (id * id + iq * iq)
        }
        return l
    }

    function avg(list, key) {
        return list.reduce(function(s, x) { return s + x[key] }, 0) / list.length
    }

    /*
     * The measured rays of the map, one for each commanded angle at the mean measured angle of its points,
     * from the q axis towards negative id, sorted by that angle. Each holds the change of the d axis flux from
     * the flux linkage of the map, psiM, and the q axis flux against the current.
     */
    function buildRays() {
        var m = motor()
        var byAngle = {}
        points.forEach(function(p) {
            if (!atLimit(p)) {
                byAngle[p.angle] = (byAngle[p.angle] || []).concat([p])
            }
        })
        return Object.keys(byAngle).map(function(key) {
            var l = byAngle[key].sort(function(a, b) { return a.mi - b.mi })
            return {angle: avg(l, "ma"), pts: [{r: 0, psiD: 0, psiQ: 0}].concat(l.map(function(p) {
                return {r: p.mi, psiD: p.pd - m.psiM, psiQ: p.pq}
            }))}
        }).sort(function(a, b) { return a.angle - b.angle })
    }

    // [psi-d, psi-q] on a ray at current r, linear between the points, or null beyond the measured current
    function rayAt(ray, r) {
        var pts = ray.pts
        for (var k = 1; k < pts.length; k++) {
            if (r <= pts[k].r) {
                var span = pts[k].r - pts[k - 1].r
                var f = span > 0 ? (r - pts[k - 1].r) / span : 1
                return [pts[k - 1].psiD + f * (pts[k].psiD - pts[k - 1].psiD),
                        pts[k - 1].psiQ + f * (pts[k].psiQ - pts[k - 1].psiQ)]
            }
        }
        return null
    }

    /*
     * [psi-d, psi-q] at id and iq, with psi-d the change from psiM, or null outside of the measured map.
     * Linear along each ray and Catmull-Rom between the rays, which are about evenly spaced.
     */
    function mapAt(rays, id, iq) {
        if (iq < 0) {
            var m = mapAt(rays, id, -iq)
            return m ? [m[0], -m[1]] : null
        }

        var r = Math.sqrt(id * id + iq * iq)
        if (r < 1e-9) {
            return [0, 0]
        }

        var a = Math.atan2(-id, iq) * 180 / Math.PI
        var n = rays.length
        if (n === 0) {
            return null
        }
        if (n === 1 || a <= rays[0].angle || a >= rays[n - 1].angle) {
            var end = Math.abs(a - rays[0].angle) < 1e-6 ? rays[0] : (Math.abs(a - rays[n - 1].angle) < 1e-6 ? rays[n - 1] : null)
            return end ? rayAt(end, r) : null
        }

        var k = 0
        while (k < n - 2 && a > rays[k + 1].angle) {
            k++
        }
        var p1 = rayAt(rays[k], r)
        var p2 = rayAt(rays[k + 1], r)
        if (!p1 || !p2) {
            return null
        }
        var p0 = k > 0 ? rayAt(rays[k - 1], r) : null
        var p3 = k + 2 < n ? rayAt(rays[k + 2], r) : null
        // At the ends, and where a neighbour does not reach this current, the line is extended
        if (!p0) {
            p0 = [2 * p1[0] - p2[0], 2 * p1[1] - p2[1]]
        }
        if (!p3) {
            p3 = [2 * p2[0] - p1[0], 2 * p2[1] - p1[1]]
        }

        var t = (a - rays[k].angle) / (rays[k + 1].angle - rays[k].angle)
        var res = []
        for (var c = 0; c < 2; c++) {
            res.push(0.5 * (2 * p1[c] + (p2[c] - p0[c]) * t + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * t * t +
                            (3 * p1[c] - p0[c] - 3 * p2[c] + p3[c]) * t * t * t))
        }
        return res
    }

    // The largest current and the largest negative d axis current below the voltage limit
    function extent() {
        var iMax = 0, dMax = 0
        points.forEach(function(p) {
            if (!atLimit(p)) {
                iMax = Math.max(iMax, p.mi)
                dMax = Math.max(dMax, -p.id)
            }
        })
        return {iMax: iMax, dMax: dMax}
    }

    // Torque from the map at current i and angle a from the q axis towards negative id, with cross saturation
    function torqueAt(rays, m, i, a) {
        var id = -i * Math.sin(a * Math.PI / 180)
        var iq = i * Math.cos(a * Math.PI / 180)
        var p = mapAt(rays, id, iq)
        if (!p) {
            return NaN
        }
        return 1.5 * m.pp * ((m.psiM + p[0]) * iq - p[1] * id)
    }

    // The angle of the highest torque at current i, within the angles where the map reaches that current
    function bestAngle(rays, m, i) {
        var best = {angle: NaN, torque: -Infinity, limited: false}
        var last = NaN
        for (var a = -30; a <= 90; a += 0.25) {
            var t = torqueAt(rays, m, i, a)
            if (!isFinite(t)) {
                if (isFinite(last)) {
                    break
                }
                continue
            }
            last = a
            if (t > best.torque) {
                best = {angle: a, torque: t, limited: false}
            }
        }
        // At the end of the measured angles the maximum may be beyond them
        best.limited = best.angle === last && last < 90
        return best
    }

    // The incremental inductances of the map at id and iq, by central differences over h, which is about the
    // step between the currents, and one-sided at the edge of the map. Null outside of it.
    function incMapAt(rays, id, iq, h) {
        var c = mapAt(rays, id, iq)
        if (!c) {
            return null
        }
        var diff = function(plus, minus, comp) {
            if (plus && minus) {
                return (plus[comp] - minus[comp]) / (2 * h)
            }
            if (plus) {
                return (plus[comp] - c[comp]) / h
            }
            return minus ? (c[comp] - minus[comp]) / h : NaN
        }
        var qp = mapAt(rays, id, iq + h), qm = mapAt(rays, id, iq - h)
        var dp = mapAt(rays, id + h, iq), dm = mapAt(rays, id - h, iq)
        return {lqq: diff(qp, qm, 1), ldd: diff(dp, dm, 0), ldq: diff(dp, dm, 1)}
    }

    // Points along the MTPA path angleOf(i), from 10 % to the largest measured current, with the incremental
    // inductances of the map there, where the map reaches
    function incPath(rays, ext, angleOf) {
        var res = []
        for (var n = 2; n <= 20; n++) {
            var i = ext.iMax * n / 20
            var a = angleOf(i) * Math.PI / 180
            var id = -i * Math.sin(a), iq = i * Math.cos(a)
            var inc = incMapAt(rays, id, iq, ext.iMax / Math.max(currentList().length, 2))
            if (inc) {
                res.push({i: i, id: id, iq: iq, map: inc})
            }
        }
        return res
    }

    /*
     * The inductance that the firmware sets Kp of each axis of the current controller for, at id and iq, as
     * {ld, lq}: the motor inductance, or with gain scheduling the incremental inductance of the axis, from the
     * saturation model f when there is one, limited to between a quarter of and that at zero current, see
     * control_2dof.
     */
    function kpL(m, id, iq, sched, f) {
        if (!sched || !(m.l > 1e-9) || !(m.ld > 1e-9)) {
            return {ld: m.l, lq: m.l}
        }
        var ld0 = f ? f.ld0 : m.ld, lq0 = f ? f.lq0 : m.lq
        var inc = f ? incModelAt(f, id, iq) : {ldd: ld0, lqq: lq0}
        return {ld: Math.min(Math.max(inc.ldd, 0.25 * ld0), ld0), lq: Math.min(Math.max(inc.lqq, 0.25 * lq0), lq0)}
    }

    // The bandwidth of the current controllers over the one they are tuned for, along a path from incPath:
    // the inductance that Kp is set for over the incremental one of the map, as [min, max] for each axis
    function bandwidthRange(path, m, sched, f) {
        var r = {d: [Infinity, -Infinity], q: [Infinity, -Infinity]}
        path.forEach(function(p) {
            var kl = kpL(m, p.id, p.iq, sched, f)
            if (p.map.ldd > 0) {
                r.d = [Math.min(r.d[0], kl.ld / p.map.ldd), Math.max(r.d[1], kl.ld / p.map.ldd)]
            }
            if (p.map.lqq > 0) {
                r.q = [Math.min(r.q[0], kl.lq / p.map.lqq), Math.max(r.q[1], kl.lq / p.map.lqq)]
            }
        })
        return r
    }

    function rangeText(r) {
        return isFinite(r[0]) ? r[0].toFixed(2) + "–" + r[1].toFixed(2) + "×" : "unknown"
    }

    // Points along a line through the map: x from x0 to x1, and id and iq from x
    function mapLine(rays, x0, x1, comp, f) {
        var res = []
        for (var n = 0; n <= 40; n++) {
            var x = x0 + (x1 - x0) * n / 40
            var c = f(x)
            var p = mapAt(rays, c[0], c[1])
            if (p) {
                res.push([x, comp(p, c[0], c[1])])
            }
        }
        return res
    }

    // Solves a x = b by Gaussian elimination with pivoting, or null when singular
    function solve(a, b) {
        var n = b.length
        for (var c = 0; c < n; c++) {
            var piv = c
            for (var r = c + 1; r < n; r++) {
                if (Math.abs(a[r][c]) > Math.abs(a[piv][c])) {
                    piv = r
                }
            }
            if (!(Math.abs(a[piv][c]) > 1e-9 * Math.abs(a[0][0]))) {
                return null
            }
            var tr = a[c]; a[c] = a[piv]; a[piv] = tr
            var tb = b[c]; b[c] = b[piv]; b[piv] = tb
            for (r = c + 1; r < n; r++) {
                var g = a[r][c] / a[c][c]
                for (var k = c; k < n; k++) {
                    a[r][k] -= g * a[c][k]
                }
                b[r] -= g * b[c]
            }
        }
        var x = []
        for (c = n - 1; c >= 0; c--) {
            var sum = b[c]
            for (k = c + 1; k < n; k++) {
                sum -= a[c][k] * x[k]
            }
            x[c] = sum / a[c][c]
        }
        return x
    }

    // Weighted least squares of y on the columns x, from rows of {x, y, w}, as the coefficients c and the
    // weighted sum of the squared residuals, or null when singular
    function wls(rows) {
        var n = rows[0].x.length
        var a = [], b = []
        for (var i = 0; i < n; i++) {
            a.push([])
            for (var j = 0; j < n; j++) {
                a[i].push(0)
            }
            b.push(0)
        }
        rows.forEach(function(r) {
            for (var i = 0; i < n; i++) {
                b[i] += r.w * r.x[i] * r.y
                for (var j = 0; j < n; j++) {
                    a[i][j] += r.w * r.x[i] * r.x[j]
                }
            }
        })
        var c = solve(a, b)
        if (!c) {
            return null
        }
        var cost = 0
        rows.forEach(function(r) {
            var e = r.y
            r.x.forEach(function(x, k) { e -= x * c[k] })
            cost += r.w * e * e
        })
        return {c: c, cost: cost}
    }

    // The result of fn(x) with the lowest cost, for x in steps from x0 to x1 and then in tenths of a step
    // around the best one, or null
    function bestOf(fn, x0, x1, step) {
        var best = null
        var better = function(x) {
            var r = fn(x)
            if (r && (!best || r.cost < best.cost)) {
                best = r
            }
        }
        for (var x = x0; x <= x1; x += step) {
            better(x)
        }
        var xb = best ? best.x : NaN
        for (var k = -9; best && k <= 9; k++) {
            better(xb + k * step / 10)
        }
        return best
    }

    /*
     * Fits the saturation model to the points below the voltage limit. Unlike at standstill the points have
     * the whole flux, so Lq0, Ld0 and the flux linkage are fitted too, and apply writes Lq0 and Ld0 as the
     * motor inductance and its difference, which the firmware takes them from. For a knee current Ik, 1 / Lq
     * is linear in 1 / Lq0, 1 / (Iq * Lq0) and 1 / (Ix * Lq0), and for an Id, psi-d less the cross term of
     * that Ix is linear in the flux linkage and Ld0. Ik and Id are searched for. The weights turn the
     * residuals into residuals of the flux. Ix is also fitted to psi-d alone, which by reciprocity should
     * agree. With fewer than three currents Lq0 and the saturation are hard to tell apart.
     */
    function fitModel() {
        var pts = points.filter(function(p) { return !atLimit(p) && p.pq > 0 })
        if (!sensored() || currentList().length < 3 || pts.length < 6) {
            return null
        }
        var m = motor()
        var ext = extent()
        var s = ext.iMax
        var dMax = ext.dMax
        var useD = dMax > 0.05 * s

        // Ik stays below 0.9 Iq, so that d psi-q / d iq stays clear of zero at high current. A firmware with
        // the saturation model but without the knee gets none.
        var qPts = pts.filter(function(p) { return p.iq > 0.1 * s })
        var fitQ = function(ik) {
            var r = wls(qPts.map(function(p) {
                var x = [1, kneeCurrent(ik, p.iq) / s]
                return {x: useD ? x.concat([p.id / s]) : x, y: p.iq / p.pq, w: Math.pow(p.pq * p.pq / p.iq, 2)}
            }))
            if (!r || !(r.c[0] > 0) || ik * r.c[1] / s >= 0.9 * r.c[0]) {
                return null
            }
            return {x: ik, cost: r.cost, ik: ik, lq0: 1 / r.c[0], iqInv: r.c[1] / (r.c[0] * s),
                    ixInv: useD ? r.c[2] / (r.c[0] * s) : 0}
        }
        var withKnee = mMcConf.hasParam("foc_sat_ik") || !mMcConf.hasParam("foc_sat_iq")
        var f = withKnee ? bestOf(fitQ, 0, 1.5 * s, 0.01 * s) : fitQ(0)
        if (!f) {
            return null
        }
        f.ik = f.iqInv > 0 ? Math.max(f.ik, 0) : 0
        f.useD = useD
        f.ld0 = m.ld
        f.lambda = m.lambda
        f.idInv = 0
        f.ixInvD = NaN

        // Id from off to where the largest negative id doubles Ld. Positive only, as positive id saturates the
        // iron that the magnets already load, and the points only have negative id, where noise on psi-d can bend
        // the fit the other way.
        if (useD) {
            var dRow = function(p, idInv) { return [1, ldAt({ld0: 1, idInv: idInv}, p.id) * p.id] }
            var fitD = function(idInv) {
                var r = wls(pts.map(function(p) { return {x: dRow(p, idInv), y: p.pd - crossD(f, p.pq, p.iq), w: 1} }))
                return idInv >= 0 && r && r.c[1] > 0 ? {x: idInv, cost: r.cost, lambda: r.c[0], ld0: r.c[1]} : null
            }
            var d = bestOf(fitD, 0, 0.5 / dMax, 0.01 / s)
            if (d) {
                f.lambda = d.lambda
                f.ld0 = d.ld0
                f.idInv = d.x
            }
            var rx = wls(pts.map(function(p) {
                return {x: dRow(p, f.idInv).concat([crossD({lq0: f.lq0, ixInv: 1}, p.pq, p.iq)]), y: p.pd, w: 1}
            }))
            f.ixInvD = rx ? rx.c[2] : NaN
        }

        // The largest errors of the model at the points, against the largest flux change
        var errQ = 0, errD = 0, ref = 0
        pts.forEach(function(p) {
            var mp = modelAt(f, p.id, p.iq)
            errQ = Math.max(errQ, Math.abs(mp[1] - p.pq))
            errD = Math.max(errD, Math.abs(f.lambda + mp[0] - p.pd))
            ref = Math.max(ref, Math.hypot(p.pd - f.lambda, p.pq))
        })
        f.errQ = errQ / ref
        f.errD = errD / ref
        return f
    }

    // Encoder or Hall sensors, which the run keeps below the sensorless ERPM. Sensorless the observer turns its
    // frame so that psi-q is its own inductance times iq, so the fluxes show the observer and not the motor.
    // The torque does not depend on the frame.
    function sensored() {
        return [1, 2, 9].indexOf(mMcConf.getParamEnum("foc_sensor_mode")) >= 0
    }

    // A saturation current from its inverse, as the firmware parameter would hold it
    function satCurrent(inv) {
        return !isFinite(inv) ? "unknown" : (Math.abs(inv) < 1e-9 ? "off" : (1 / inv).toFixed(0) + " A")
    }

    function fitText(f) {
        if (!f) {
            if (currentList().length < 3) {
                return ""
            }
            return sensored() ? "The model could not be fitted to these points." :
                                "The saturation model needs an encoder or Hall sensors. Sensorless the observer turns its frame so that ψq " +
                                "is its own inductance times iq, so the flux plots show the observer and not the motor. The torque and the " +
                                "MTPA angle do not depend on the frame."
        }
        var s = "Saturation model fitted, see the table. Largest error of the model " + (f.errQ * 100).toFixed(1) + " % on ψq"
        if (f.useD) {
            return s + " and " + (f.errD * 100).toFixed(1) + " % on ψd, of the largest flux change. Ix from the drop of ψd alone is " +
                    satCurrent(f.ixInvD) + ", which by reciprocity should be close to the one in the table."
        }
        return s + ", of the largest flux change. The d axis was not measured, so Id and Ix are not fitted."
    }

    /*
     * The parameters of the motor configuration from the fit: the inductances at zero current of the model, as
     * the firmware takes Lq0 and Ld0 from the motor inductance and its difference, Kp as the detection sets
     * it with the time constant that the current controller has now, the flux linkage, with the observer
     * gain that the detection sets from it, and the saturation currents as the configuration holds them, with
     * Id and Ix only when the d axis was measured. The resistance cancels between the pulses.
     */
    function configParams(f) {
        var lConf = mMcConf.getParamDouble("foc_motor_l")
        var kpConf = mMcConf.getParamDouble("foc_current_kp")
        var tau = kpConf > 0 && lConf > 0 ? lConf / kpConf : NaN
        var l = 0.5 * (f.lq0 + f.ld0)
        var lambda = f.useD ? f.lambda : NaN
        var iq = satAmps(f.iqInv, true)
        return {l: l, dl: f.lq0 - f.ld0, tau: tau, kp: l / tau, lambda: lambda, gain: 1e3 / (lambda * lambda),
                iq: iq, ik: iq > 0 ? Math.min(f.ik, 3000) : 0, id: f.useD ? satAmps(f.idInv, false) : NaN,
                ix: f.useD ? satAmps(f.ixInv, false) : NaN}
    }

    function configText(f) {
        if (!f) {
            return ""
        }
        var c = configParams(f)
        var fmt = function(x, scale, unit) {
            return isFinite(x) ? (x * scale).toPrecision(4) + (unit ? " " + unit : "") : "–"
        }
        // A saturation current of 0 turns its term off
        var amps = function(x) {
            return !isFinite(x) ? "–" : (x === 0 ? "off" : x.toFixed(0) + " A")
        }
        var rows = [
            ["foc_motor_r", "cancels at speed", 1e3, "mΩ"],
            ["foc_motor_l", c.l, 1e6, "µH"],
            ["foc_motor_ld_lq_diff", c.dl, 1e6, "µH"],
            ["foc_current_kp", c.kp, 1, ""],
            ["foc_current_ki", "from the resistance", 1, ""],
            ["foc_motor_flux_linkage", c.lambda, 1e3, "mWb"],
            ["foc_observer_gain", c.gain, 1e-6, ""],
            ["foc_sat_iq", c.iq, 1, "A", amps],
            ["foc_sat_ik", c.ik, 1, "A", amps],
            ["foc_sat_id", c.id, 1, "A", amps],
            ["foc_sat_ix", c.ix, 1, "A", amps]
        ]
        var s = "<table cellpadding='3'><tr><th align='left'>Motor configuration</th><th align='right'>Measured</th>" +
                "<th align='right'>Configured</th></tr>"
        var show = function(r, x) {
            return typeof x === "string" ? x : (r[4] ? r[4](x) : fmt(x, r[2], r[3]))
        }
        rows.forEach(function(r) {
            var n = mMcConf.getLongName(r[0])
            // Firmware before 8.00 has no saturation model
            var conf = mMcConf.hasParam(r[0]) ? mMcConf.getParamDouble(r[0]) : NaN
            s += "<tr><td>" + (n ? n : r[0]) + "</td><td align='right'>" + show(r, r[1]) + "</td><td align='right'>" + show(r, conf) + "</td></tr>"
        })
        s += "</table>"

        var notes = ["Inductance at zero current of the fitted model, Lq " + fmt(f.lq0, 1e6, "µH") + " and Ld " + fmt(f.ld0, 1e6, "µH") +
                     (f.useD ? "." : ", the configured one, as the d axis was not measured."),
                     "The resistance cancels between the positive and negative pulses, so it and Ki are not measured."]
        if (isFinite(c.tau)) {
            notes.push("Kp keeps the time constant of the current controller now, " + (c.tau * 1e6).toFixed(0) + " µs.")
        }
        if (isFinite(c.lambda)) {
            notes.push("The flux linkage is ψd of the fit at zero current" +
                       (lambdaMeas > 0 ? ", and " + fmt(lambdaMeas, 1e3, "mWb") + " while coasting" : "") +
                       ". Apply leaves it and the observer gain as they are.")
        }
        return s + "<p>" + notes.join(" ") + "</p>"
    }

    // A saturation current to write from its inverse, 0 for off. The configuration holds up to 3000 A, and
    // a q axis saturation current below zero would raise Lq with the current.
    function satAmps(inv, positive) {
        return Math.abs(inv) > 1 / 3000 && (!positive || inv > 0) ? 1 / inv : 0
    }

    /*
     * The parameters that the fit gives, as [name, value, scale, unit, bitfield]: the inductances, Kp with the
     * time constant that the current controller has now, and when the firmware has it the saturation model and
     * its use for the observer, MTPA and the decoupling. Its use for the current controller Kp stays as it is.
     * Without the d axis Id and Ix stay as they are.
     */
    function changesFrom(f) {
        var c = configParams(f)
        var list = [["foc_motor_l", c.l, 1e6, "µH"], ["foc_motor_ld_lq_diff", c.dl, 1e6, "µH"], ["foc_current_kp", c.kp, 1, ""]]
        if (mMcConf.hasParam("foc_sat_iq")) {
            list.push(["foc_sat_iq", c.iq, 1, "A"])
            if (mMcConf.hasParam("foc_sat_ik")) {
                list.push(["foc_sat_ik", c.ik, 1, "A"])
            }
            // Id and Ix are NaN without the d axis, which the filter leaves out
            list.push(["foc_sat_id", c.id, 1, "A"], ["foc_sat_ix", c.ix, 1, "A"])
            if (mMcConf.isParamBitfield("foc_sat_comp_mode")) {
                list.push(["foc_sat_comp_mode", satBits() | satObserver | satMtpa | satDecoupling, 1, "", true])
            }
        }
        return list.filter(function(p) { return isFinite(p[1]) })
    }

    function changesText(changes) {
        var s = "<table cellpadding='3'><tr><th align='left'>Parameter</th><th align='right'>Now</th><th align='right'>New</th></tr>"
        var val = function(p, x) {
            if (p[4]) {
                var names = mMcConf.getParamEnumNames(p[0]).filter(function(n, k) { return x & (1 << k) })
                return names.length > 0 ? names.join(", ") : "None"
            }
            return (x * p[2]).toPrecision(4) + " " + p[3]
        }
        changes.forEach(function(p) {
            var n = mMcConf.getLongName(p[0])
            var now = p[4] ? mMcConf.getParamInt(p[0]) : mMcConf.getParamDouble(p[0])
            s += "<tr><td>" + (n ? n : p[0]) + "</td><td align='right'>" + val(p, now) + "</td><td align='right'>" + val(p, p[1]) + "</td></tr>"
        })
        s += "</table><p>The motor configuration is written to the controller, as with the write button. The flux linkage " +
                "and the other parameters stay as they are."
        if (!mMcConf.hasParam("foc_sat_iq")) {
            s += " The firmware has no saturation model, which came with firmware 8.00."
        } else {
            s += " The saturation model is used for the observer, MTPA and the current controller decoupling. Its use for " +
                    "the current controller Kp stays as it is."
            if (mMcConf.getParamEnum("foc_mtpa_mode") === 0) {
                s += " MTPA is off, so it does not use the model."
            }
        }
        return s + "</p>"
    }

    // Writes the fitted parameters to the motor configuration, and the controller
    function applyConfig(changes) {
        changes.forEach(function(p) {
            if (p[4]) {
                mMcConf.updateParamInt(p[0], p[1], null)
            } else {
                mMcConf.updateParamDouble(p[0], p[1], null)
            }
        })
        mCommands.setMcconf(true)
        fitInfo.text = fitText(fit)
        configInfo.text = configText(fit)
        plot.requestPaint()
        status.text = "Wrote " + changes.length + " parameters to the motor configuration"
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
            if (series.some(function(s) { return s.dash })) {
                series.push({name: "Acceleration, scaled", color: textColor, line: true, dash: true, pts: []})
            }
            series.push({name: "Firmware MTPA", color: textColor, line: true, dotted: true, pts: []})
            return {series: series, xLabel: "Measured current angle from q axis (°)", yLabel: "Torque (Nm)", fromZero: true,
                note: "Solid: from the voltages"}
        }

        var rays = buildRays()
        var ext = extent()
        var note = ""
        // Ld from the map along the lowest level of iq, as the angles do not reach the d axis. From a fifth of the
        // d axis current, as the noise of psi-d over a small id swamped it below that.
        var iqLow = levels[1] * ext.iMax
        var ldMap = mapLine(rays, 0.2 * ext.dMax, ext.dMax, function(p, id) { return p[0] / id * 1e6 }, function(x) { return [-x, iqLow] })

        if (tab === 1) {
            var q0 = points.filter(function(p) { return p.angle === 0 && !atLimit(p) }).sort(function(a, b) { return a.iq - b.iq })
            series.push({name: "id = 0 A", color: plotColors[0], line: true, dots: true, pts: q0.map(function(p) { return [p.iq, p.pq] })})
            for (var k = 1; k < levels.length; k++) {
                var idL = -levels[k] * ext.dMax
                series.push({name: "id = " + idL.toFixed(0) + " A", color: plotColors[k], line: true,
                                pts: mapLine(rays, 0, ext.iMax, function(p) { return p[1] }, function(x) { return [idL, x] })})
            }
            series.push({name: "Lq·iq (config)", color: textColor, line: true, dash: true, pts: [[0, 0], [ext.iMax, m.lq * ext.iMax]]})
            return {series: series, xLabel: "iq (A)", yLabel: "ψq (Wb)", fromZero: true,
                note: "Saturation shows as the distance from the dashed line, cross saturation as the distance between the lines"}
        }

        if (tab === 2) {
            for (k = 1; k < levels.length; k++) {
                var iqL = levels[k] * ext.iMax
                series.push({name: "iq = " + iqL.toFixed(0) + " A", color: plotColors[k], line: true,
                                pts: mapLine(rays, -ext.dMax, 0, function(p) { return p[0] }, function(x) { return [x, iqL] })})
            }
            series.push({name: "Ld·id (config)", color: textColor, line: true, dash: true, pts: [[-ext.dMax, -m.ld * ext.dMax], [0, 0]]})
            if (lambdaMeas > 0) {
                series.push({name: "λ coasting", color: textColor, dots: true, pts: [[0, lambdaMeas - m.psiM]]})
            }
            return {series: series, xLabel: "id (A)", yLabel: "ψd - λ (Wb)", fromZero: false,
                note: "Change of the d axis flux from the flux linkage of the fit. Negative id works against the magnets"}
        }

        if (tab === 3) {
            // The lowest currents are left out, as the flux over the current is noisy there
            for (k = 0; k < levels.length; k++) {
                var idK = -levels[k] * ext.dMax
                series.push({name: "Lq, id = " + idK.toFixed(0) + " A", color: plotColors[k], line: true,
                                pts: mapLine(rays, 0.1 * ext.iMax, ext.iMax, function(p, id, iq) { return p[1] / iq * 1e6 },
                                             function(x) { return [idK, x] })})
            }
            series.push({name: "Ld, iq = " + iqLow.toFixed(0) + " A", color: plotColors[4], line: true, pts: ldMap})
            series.push({name: "Lq (config)", color: plotColors[0], line: true, dash: true, pts: [[0, m.lq * 1e6], [ext.iMax, m.lq * 1e6]]})
            series.push({name: "Ld (config)", color: plotColors[4], line: true, dash: true, pts: [[0, m.ld * 1e6], [ext.iMax, m.ld * 1e6]]})
            return {series: series, xLabel: "Current (A)", yLabel: "Flux / current (µH)", fromZero: true,
                note: "The apparent inductances, ψq / iq against iq and the change of ψd / id against -id"}
        }

        if (tab === 4) {
            var meas = [], measAcc = [], form = [], withFit = [], fromMap = [], lim = [], top = null
            for (var i = 0; i < cl.length; i++) {
                var pts = pointsAt(cl[i])
                if (pts.length === 0) {
                    continue
                }
                meas.push([meanAmp(pts), peakAngle(pts, "t")])
                // There is no acceleration with a load motor holding the speed
                if (pts.some(function(p) { return p.acc > 0 })) {
                    measAcc.push([meanAmp(pts), peakAngle(pts, "acc")])
                }
            }
            for (var n = 1; n <= 20; n++) {
                i = ext.iMax * n / 20
                var best = bestAngle(rays, m, i)
                if (isFinite(best.angle)) {
                    (best.limited ? lim : fromMap).push([i, best.angle])
                    if (!best.limited) {
                        top = {i: i, torque: best.torque}
                    }
                }
                form.push([i, formulaAngle(i)])
                if (fit) {
                    withFit.push([i, modelMtpaAngle(fit, m.lambda, i)])
                }
            }
            // The torque that the firmware angle loses at the highest current where the maximum is within the map
            if (top) {
                var tFw = torqueAt(rays, m, top.i, formulaAngle(top.i))
                note = isFinite(tFw) ?
                            "At " + top.i.toFixed(0) + " A the firmware angle gives " + ((1 - tFw / top.torque) * 100).toFixed(1) + " % less torque" :
                            "The firmware angle at " + top.i.toFixed(0) + " A needs more d axis current than was measured"
            }
            series.push({name: "Measured (voltages)", color: plotColors[0], dots: true, pts: meas})
            series.push({name: "Measured (acceleration)", color: plotColors[1], dots: true, pts: measAcc})
            series.push({name: "From the map", color: plotColors[0], line: true, pts: fromMap})
            series.push({name: "At the edge of the map", color: plotColors[3], dots: true, pts: lim})
            series.push({name: "Firmware MTPA", color: plotColors[2], line: true, dash: true, pts: form})
            if (fit) {
                series.push({name: "Formula, model L", color: plotColors[4], line: true, pts: withFit})
            }
            return {series: series, xLabel: "Current (A)", yLabel: "MTPA angle (°)", fromZero: true, note: note}
        }

        if (tab === 6) {
            if (fit) {
                // The model is drawn dashed in the colour of the map line, over the currents the map covers
                for (k = 0; k < levels.length; k++) {
                    var idM = -levels[k] * ext.dMax
                    var mapPts = mapLine(rays, 0.1 * ext.iMax, ext.iMax, function(p, id, iq) { return p[1] / iq * 1e6 },
                                         function(x) { return [idM, x] })
                    series.push({name: "Lq, id = " + idM.toFixed(0) + " A", color: plotColors[k], line: true, pts: mapPts})
                    series.push({color: plotColors[k], line: true, dash: true,
                                    pts: mapPts.map(function(q) { return [q[0], lqAt(fit, idM, q[0]) * 1e6] })})
                    if (!fit.useD) {
                        break
                    }
                }
                if (fit.useD) {
                    series.push({name: "Ld, iq = " + iqLow.toFixed(0) + " A", color: plotColors[4], line: true, pts: ldMap})
                    series.push({color: plotColors[4], line: true, dash: true,
                                    pts: ldMap.map(function(q) { return [q[0], modelAt(fit, -q[0], iqLow)[0] / -q[0] * 1e6] })})
                }
                series.push({name: "Model", color: textColor, line: true, dash: true, pts: []})
            }
            return {series: series, xLabel: "Current (A)", yLabel: "Flux / current (µH)", fromZero: true,
                note: fit ? "The apparent inductances of the map and of the fitted model" : ""}
        }

        if (tab === 7) {
            // The incremental inductances along the firmware MTPA path, of the map and of the fitted model, and
            // the bandwidth of the current controllers that follows with the configuration
            var path = incPath(rays, ext, formulaAngle)
            var incKeys = [["lqq", "Lqq = dψq / diq", 0], ["ldd", "Ldd = dψd / did", 4], ["ldq", "Ldq = dψq / did", 3]]
            incKeys.forEach(function(key) {
                series.push({name: key[1], color: plotColors[key[2]], line: true, dots: true,
                                pts: path.filter(function(p) { return isFinite(p.map[key[0]]) })
                                .map(function(p) { return [p.i, p.map[key[0]] * 1e6] })})
                if (fit) {
                    series.push({color: plotColors[key[2]], line: true, dash: true,
                                    pts: path.map(function(p) { return [p.i, incModelAt(fit, p.id, p.iq)[key[0]] * 1e6] })})
                }
            })
            if (fit) {
                series.push({name: "Model", color: textColor, line: true, dash: true, pts: []})
            }
            if (path.length > 0) {
                var sched = (satBits() & satKp) !== 0
                var bw = bandwidthRange(path, m, sched, configModel(satKp))
                note = "Current controller bandwidth over the tuned one " + rangeText(bw.q) + " on q" +
                        (isFinite(bw.d[0]) ? " and " + rangeText(bw.d) + " on d" : "") +
                        (sched ? ", with Kp of each axis from its incremental inductance" : "")
            }
            return {series: series, xLabel: "Current on the firmware MTPA path (A)", yLabel: "Incremental inductance (µH)",
                fromZero: true, note: note}
        }

        // The inductance that puts the observer angle on the rotor d axis is ψq / iq, along the currents
        // that the firmware MTPA commands. The error is the angle of ψ - L·i from the d axis with the
        // inductance of the firmware.
        var need = [], fw = [], mod2 = [], errMax = 0, errAt = 0, errMod = 0
        for (n = 2; n <= 20; n++) {
            i = ext.iMax * n / 20
            var a = formulaAngle(i) * Math.PI / 180
            var id = -i * Math.sin(a), iq = i * Math.cos(a)
            var p = mapAt(rays, id, iq)
            if (!p) {
                continue
            }
            var lFw = firmwareL(m, id, iq)
            need.push([i, p[1] / iq * 1e6])
            fw.push([i, lFw * 1e6])
            if (fit) {
                var lMod = lqAt(fit, id, iq)
                mod2.push([i, lMod * 1e6])
                errMod = Math.max(errMod, Math.abs(Math.atan2(p[1] - lMod * iq, m.psiM + p[0] - lMod * id)) * 180 / Math.PI)
            }
            var err = Math.abs(Math.atan2(p[1] - lFw * iq, m.psiM + p[0] - lFw * id)) * 180 / Math.PI
            if (err > errMax) {
                errMax = err
                errAt = i
            }
        }
        series.push({name: "Needed, ψq / iq", color: plotColors[0], line: true, dots: true, pts: need})
        series.push({name: "Firmware", color: plotColors[2], line: true, dash: true, pts: fw})
        if (fit) {
            series.push({name: "Model", color: plotColors[4], line: true, pts: mod2})
        }
        if (need.length > 0) {
            note = "The firmware observer angle is off by up to " + errMax.toFixed(1) + "° at " + errAt.toFixed(0) + " A" +
                    (fit ? ", with the model " + errMod.toFixed(1) + "°" : "")
        }
        return {series: series, xLabel: "Current on the firmware MTPA path (A)", yLabel: "Observer inductance (µH)", fromZero: true, note: note}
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
            ctx.setLineDash(lineDash(s))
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
        ctx.fillRect(w - r - 198, t + 2, 196, named.length * 16 + 6)
        ctx.globalAlpha = 1
        var ly = t + 14
        series.forEach(function(s) {
            if (s.name) {
                // A sample of the line in its dash, or a dot for points without a line. The dash scales with the
                // line width, so the sample is long enough for two dashes.
                ctx.strokeStyle = s.color
                ctx.fillStyle = s.color
                ctx.beginPath()
                if (s.line) {
                    ctx.setLineDash(lineDash(s))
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
            }
        })
        ctx.setLineDash([])
    }

    // Vertical lines are dotted, so that they differ from dashed curves
    function lineDash(s) {
        return s.vline !== undefined || s.dotted ? [2, 3] : (s.dash ? [6, 4] : [])
    }

    function csv() {
        var res = "current,angle,id,iq,psi_d,psi_q,torque,acc,duty_max,rejected,v_in_min,v_in_max\n"
        points.forEach(function(p) {
            res += [p.cur, p.angle, p.id, p.iq, p.pd, p.pq, p.t, p.acc, p.duty, p.rej, p.vMin, p.vMax].join(",") + "\n"
        })
        if (lambdaMeas > 0) {
            res += "lambda," + lambdaMeas + "\n"
        }
        // The fitted model, with the saturation currents in A and 0 when off
        if (fit) {
            var inv = function(x) { return Math.abs(x) < 1e-9 ? 0 : 1 / x }
            res += "\nlambda_fit," + fit.lambda + "\nlq0," + fit.lq0 + "\nld0," + fit.ld0 + "\niq_sat," + inv(fit.iqInv) +
                    "\niq_knee," + fit.ik + "\nid_sat," + inv(fit.idInv) + "\nix," + inv(fit.ixInv) + "\nix_from_psi_d," + inv(fit.ixInvD) +
                    "\nerr_psi_q," + fit.errQ + "\nerr_psi_d," + fit.errD + "\n"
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
            // Strings from LispBM end with a null. Each starts with a sequence number, which is acknowledged also
            // when it repeats because the acknowledge was lost, but handled only once.
            var parts = data.toString().replace(/\0/g, "").split(" ")
            var seq = parseInt(parts[0])
            sendCode("(ack " + seq + ")")
            if (!(seq > lastSeq)) {
                return
            }
            lastSeq = seq
            var tag = parts[1]
            var v = parts.slice(2).map(parseFloat)

            if (tag === "pt") {
                points = points.concat([{cur: v[0], angle: v[1], id: v[2], iq: v[3], pd: v[4], pq: v[5], t: v[6], acc: v[7], duty: v[8],
                                            rej: v[9], vMin: v[10], vMax: v[11],
                                            ma: Math.atan2(-v[2], v[3]) * 180 / Math.PI, mi: Math.hypot(v[2], v[3])}])
                setStatus("Measuring at " + v[0].toFixed(1) + " A")
                plot.requestPaint()
            } else if (tag === "cur") {
                setStatus("Measuring at " + v[1].toFixed(1) + " A")
            } else if (tag === "lambda") {
                lambdaMeas = v[0]
            } else if (tag === "err") {
                setStatus(errors[v[0].toString()] || ("Error " + v[0]))
                failed = true
            } else if (tag === "done") {
                running = false
                if (!failed) {
                    setStatus("Done, " + points.length + " points")
                }
                fit = fitModel()
                fitInfo.text = fitText(fit)
                configInfo.text = configText(fit)
                configChanges = fit ? changesFrom(fit) : []
                plot.requestPaint()
            }
        }
    }
}
