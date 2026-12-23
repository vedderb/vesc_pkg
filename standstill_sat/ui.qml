import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

import Vedder.vesc.commands 1.0
import Vedder.vesc.configparams 1.0
import Vedder.vesc.utility 1.0
import "qrc:/mobile"

Item {
    id: container
    anchors.fill: parent

    property Commands mCommands: VescIf.commands()
    property ConfigParams mMcConf: VescIf.mcConfig()
    property var points: []
    property var dirs: []
    property var info: null
    property var fit: null
    property var resMeas: null
    // The first run on the q axis, sample by sample
    property var trace: []
    // The polarity difference of psi-d on the q axis in each repeat, see ext-sat-rep
    property var reps: []
    // The parameters that apply writes, from the last measurement
    property var configChanges: []
    // [name, measured, configured] of the motor configuration, and the notes that go with them
    property var configRows: []
    property string configNote: ""
    // What goes with the status of the run
    property string statusDetail: ""
    // Rotor turn in degrees electrical above which the correction is too far off to apply Lq
    property real motionLimit: 30
    property bool running: false
    // The rotor is aligned and held for locking, and Start continues the run
    property bool waitLock: false
    property int lastSeq: 0
    property bool failed: false
    readonly property bool landscape: width > height
    readonly property color ink: Utility.getAppHexColor("titleText")
    readonly property color muted: Utility.getAppHexColor("mutedText")
    readonly property color textColor: Utility.getAppHexColor("normalText")
    readonly property color card: Utility.getAppHexColor("cardBackground")
    readonly property color cardEdge: Utility.getAppHexColor("lineStrong")
    property var plotColors: ["plot_graph8", "plot_graph3", "plot_graph4", "plot_graph2", "plot_graph7", "plot_graph5",
        "plot_graph6", "plot_graph10"].map(c => Utility.getAppHexColor(c))

    // The settings with what they do, for the help
    readonly property var settingHelp: [
        [qsTr("Current"), qsTr("Peak current of the triangles, at most 85 % of the motor current limits, as the current may run ahead of the ramps. The controller, the motor and the supply must deliver it for a few milliseconds.")],
        [qsTr("D current"), qsTr("Largest d axis current, in both directions. The map, and the MTPA angle, only reach the negative d axis current that was measured. Negative d axis current works against the magnets, so stay within what the motor is rated for. 0 measures only the q axis.")],
        [qsTr("Angles"), qsTr("Current angles from the q axis to the negative d axis, evenly spaced. Each is also measured in the opposite direction, which gives the positive d axis side of the map. More angles resolve the map better and take longer.")],
        [qsTr("Ramp"), qsTr("Shortest time of each ramp from zero to the peak current, where 0 ramps as fast as the voltage allows. The torque turns the rotor by the square of this time. That is corrected for, but less well the more it turns, so keep it short.")],
        [qsTr("Align current"), qsTr("Current that turns the d axis of the rotor to a known angle before each run. High enough to overcome friction and cogging.")],
        [qsTr("Repeats"), qsTr("Runs at each angle that are averaged, each with the rotor at another position and aligned from the other side than the one before. An even number cancels the friction and, with the triangle order alternating, the errors that follow the order, and 4 or more the slots and the differences between the phases. One run takes about 1.5 seconds, most of it aligning the rotor.")],
        [qsTr("Measure resistance"), qsTr("Measures the resistance before the run, from the voltage at two DC currents up to half of the current, and uses it in place of the one in the configuration. The flux is the integral of the voltage less the resistance times the current, so the resistance of the motor as it is now, warm or cold, makes the map more accurate.")],
        [qsTr("Triangle order"), qsTr("Positive, negative, negative and positive, or negative, positive, positive and negative. The polarities of the q axis should give the same d axis flux, and on a rotor that turns during the run they differed with the order rather than the current, as the motion correction is only approximate. Alternating changes the order with each repeat, so that an even number of repeats cancels that.")],
        [qsTr("Locked rotor"), qsTr("Aligns the rotor once while it is free and holds it there with the align current for up to 60 seconds, to lock it, and then runs every repeat at that position. The rotor does not turn during the runs then, so there is no motion correction and the ramps can be longer, but the repeats do not average over the rotor position.")]
    ]

    Component.onCompleted: {
        current.realValue = Math.round(mMcConf.getParamDouble("l_current_max") * 0.8)
        currentD.realValue = Math.round(current.realValue * 0.7)
        alignCurrent.realValue = Math.max(1, Math.round(current.realValue * 0.25))
    }

    // The d axis current levels of the plots, as fractions of the largest that was measured
    property var levels: [0, 0.25, 0.5, 0.75]

    // The levels of id for the lines of Lq, negative and then positive, as with Ixx Lq falls with id of either
    // sign. Each size has its colour, dotted at positive id.
    function idLevels(ext) {
        var res = levels.map(function(f, k) { return {id: -f * ext.dMax, color: plotColors[k]} })
        return res.concat(levels.slice(1).map(function(f, k) { return {id: f * ext.dMax, color: plotColors[k + 1], dot: true} }))
    }

    function idName(id) {
        return "id = " + (id > 0 ? "+" : "") + id.toFixed(0) + " A"
    }

    component Hint: Text {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: container.muted
        font.pixelSize: 12
    }

    GridLayout {
        anchors.fill: parent
        anchors.margins: 10
        columns: container.landscape ? 2 : 1
        rowSpacing: 10
        columnSpacing: 14

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: container.landscape
            Layout.preferredHeight: container.landscape ? -1 : Math.max(280, container.height * 0.55)
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Button {
                    text: waitLock ? qsTr("Continue") : qsTr("Start")
                    highlighted: enabled
                    enabled: !running || waitLock
                    onClicked: waitLock ? sendCode("(cont)") : start()
                }

                // As the stop of the Controls page
                Button {
                    text: qsTr("Stop")
                    enabled: running
                    Material.background: enabled ? Qt.darker(Utility.getAppHexColor("danger"), 1.2) : undefined
                    Material.foreground: enabled ? Utility.getAppHexColor("white") : undefined
                    onClicked: {
                        if (fetchItem >= 0) {
                            setStatus("Stopped fetching the results")
                            failed = true
                            finish()
                        } else {
                            sendCode("(stop)")
                            stopRetry.start()
                        }
                    }
                }

                Text {
                    id: status
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.WordWrap
                    text: qsTr("Ready")
                    color: container.ink
                    font.pixelSize: 15
                    font.weight: Font.Medium
                }
            }

            RowLayout {
                Layout.fillWidth: true

                SubgroupBar {
                    id: tabs
                    Layout.fillWidth: true
                    model: [qsTr("Flux Q"), qsTr("Flux D"), qsTr("Inductance"), qsTr("MTPA Angle"), qsTr("MTPA Error"),
                        qsTr("Observer"), qsTr("Observer Error"), qsTr("Model"), qsTr("Incremental")]
                    onCurrentIndexChanged: plot.requestPaint()
                }

                // Qt takes no images to the clipboard on Android, and older VESC Tool versions have no way to copy one
                ToolButton {
                    Layout.preferredHeight: 44
                    Layout.alignment: Qt.AlignTop
                    visible: Qt.platform.os !== "android" && typeof Utility.copyImageToClipboard === "function"
                    icon.source: "qrc" + Utility.getThemePath() + "icons_textedit/Copy-96.png"
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Copy the plot as an image")
                    onClicked: plotWell.grabToImage(function(r) {
                        Utility.copyImageToClipboard(r.image)
                        VescIf.emitStatusMessage(qsTr("Plot copied to the clipboard"), true)
                    })
                }
            }

            Rectangle {
                id: plotWell
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 5
                color: Utility.getAppHexColor("wellBackground")
                border.color: Utility.getAppHexColor("line")

                Canvas {
                    id: plot
                    anchors.fill: parent
                    anchors.margins: 6
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()

                    onPaint: {
                        var ctx = getContext("2d")
                        ctx.reset()
                        var p = (points.length > 0 ? plotData(tabs.currentIndex) : {series: []})
                        drawPlot(ctx, width, height, p.series, p.xLabel, p.yLabel, p.fromZero)
                        plotNote.text = p.note || ""
                    }
                }
            }

            // Below the plot, as one line in it would be cut off on a phone
            Text {
                id: plotNote
                Layout.fillWidth: true
                visible: text !== ""
                wrapMode: Text.WordWrap
                color: container.muted
                font.pixelSize: 12
            }
        }

        ScrollView {
            id: panel
            Layout.fillWidth: !container.landscape
            Layout.fillHeight: true
            Layout.preferredWidth: container.landscape ? Math.min(400, container.width * 0.4) : -1
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: panel.availableWidth
                spacing: 8

                SectionHeader { Layout.topMargin: 0; text: qsTr("Measurement") }

                Hint {
                    text: qsTr("The rotor is aligned with current and then pulsed with current triangles at angles from " +
                               "the q axis to the negative d axis, at standstill. It must be free to turn a little for " +
                               "the alignment, and can be loaded or braked.")
                    color: container.textColor
                    font.pixelSize: 13
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 10
                    rowSpacing: 8
                    uniformCellWidths: true
                    enabled: !running

                    LabeledSpinBox {
                        id: current
                        Layout.fillWidth: true
                        label: qsTr("Current")
                        decimals: 0
                        realFrom: 1
                        realTo: 1000
                        realValue: 50
                        suffix: " A"
                    }

                    LabeledSpinBox {
                        id: currentD
                        Layout.fillWidth: true
                        label: qsTr("D current")
                        decimals: 0
                        realFrom: 0
                        realTo: 1000
                        realValue: 30
                        suffix: " A"
                    }

                    LabeledSpinBox {
                        id: angles
                        Layout.fillWidth: true
                        label: qsTr("Angles")
                        decimals: 0
                        realFrom: 2
                        realTo: 10
                        realValue: 7
                    }

                    LabeledSpinBox {
                        id: rampMs
                        Layout.fillWidth: true
                        label: qsTr("Ramp")
                        decimals: 1
                        realFrom: 0
                        realTo: 10
                        realStepSize: 0.1
                        realValue: 0
                        suffix: " ms"
                    }

                    LabeledSpinBox {
                        id: alignCurrent
                        Layout.fillWidth: true
                        label: qsTr("Align current")
                        decimals: 0
                        realFrom: 1
                        realTo: 1000
                        realValue: 10
                        suffix: " A"
                    }

                    LabeledSpinBox {
                        id: repeats
                        Layout.fillWidth: true
                        label: qsTr("Repeats")
                        decimals: 0
                        realFrom: 1
                        realTo: 50
                        realValue: 5
                    }
                }

                Text {
                    Layout.topMargin: 4
                    text: qsTr("Triangle order")
                    color: container.textColor
                    font.pointSize: 11
                }

                SegmentedBar {
                    id: triOrder
                    Layout.fillWidth: true
                    enabled: !running
                    model: [qsTr("Alternating"), qsTr("Positive first"), qsTr("Negative first")]
                    onActivated: function(index) { currentIndex = index }
                }

                Switch {
                    id: measRes
                    Layout.fillWidth: true
                    enabled: !running
                    checked: true
                    text: qsTr("Measure resistance")
                }

                Switch {
                    id: locked
                    Layout.fillWidth: true
                    enabled: !running
                    text: qsTr("Locked rotor")
                }

                Button {
                    Layout.alignment: Qt.AlignLeft
                    text: qsTr("What the settings do")
                    icon.source: "qrc" + Utility.getThemePath() + "icons/Help-96.png"
                    flat: true
                    onClicked: helpDialog.open()
                }

                SectionHeader {
                    text: qsTr("Result")
                    visible: statusDetail !== "" || fitInfo.text !== "" || configRows.length > 0 || fitJob !== null
                }

                Hint {
                    visible: text !== ""
                    text: statusDetail
                }

                Text {
                    id: fitInfo
                    Layout.fillWidth: true
                    visible: text !== ""
                    wrapMode: Text.WordWrap
                    color: container.textColor
                    font.pixelSize: 13
                }

                // The fit takes a while, and runs again only with Fit again, after the flux linkage or the
                // inductances in the motor configuration changed
                RowLayout {
                    Layout.fillWidth: true
                    visible: fitJob !== null || (points.length > 0 && !running)
                    spacing: 8

                    ProgressBar {
                        Layout.fillWidth: true
                        visible: fitJob !== null
                        from: 0
                        to: 1
                        value: fitProgress
                    }

                    Item {
                        Layout.fillWidth: true
                        visible: fitJob === null
                    }

                    Button {
                        text: qsTr("Fit again")
                        flat: true
                        enabled: fitJob === null && !running && points.length > 0
                        onClicked: startFit()
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    visible: configRows.length > 0

                    Item { Layout.fillWidth: true }

                    Repeater {
                        model: [qsTr("Measured"), qsTr("Configured")]

                        Text {
                            Layout.preferredWidth: 96
                            horizontalAlignment: Text.AlignRight
                            text: modelData
                            color: container.muted
                            font.pixelSize: 12
                        }
                    }
                }

                Repeater {
                    model: configRows

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            Layout.fillWidth: true
                            text: modelData[0]
                            wrapMode: Text.WordWrap
                            color: container.textColor
                            font.pixelSize: 13
                        }

                        Text {
                            Layout.preferredWidth: 96
                            horizontalAlignment: Text.AlignRight
                            text: modelData[1]
                            wrapMode: Text.WordWrap
                            color: container.ink
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }

                        Text {
                            Layout.preferredWidth: 96
                            horizontalAlignment: Text.AlignRight
                            text: modelData[2]
                            color: container.muted
                            font.pixelSize: 13
                        }
                    }
                }

                Hint {
                    visible: text !== ""
                    text: configNote
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    columns: 3
                    columnSpacing: 8
                    uniformCellWidths: true

                    Button {
                        Layout.fillWidth: true
                        text: qsTr("Apply")
                        highlighted: enabled
                        enabled: !running && configChanges.length > 0
                        onClicked: applyDialog.open()
                    }

                    Button {
                        Layout.fillWidth: true
                        text: qsTr("Reload")
                        enabled: !running
                        onClicked: mCommands.getMcconf()
                    }

                    Button {
                        Layout.fillWidth: true
                        text: qsTr("Copy CSV")
                        enabled: points.length > 0
                        onClicked: {
                            clip.text = csv()
                            clip.selectAll()
                            clip.copy()
                        }
                    }
                }

                Hint {
                    text: qsTr("Apply writes the measured resistance, inductances, current controller gains and " +
                               "saturation model to the motor configuration. Reload reads the motor configuration from " +
                               "the controller again, for the table, the fit and the plots.")
                }
            }
        }
    }

    TextEdit { id: clip; visible: false }

    SheetDialog {
        id: helpDialog
        fullHeight: true
        title: qsTr("Settings")

        ScrollView {
            id: helpScroll
            anchors.fill: parent
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: helpScroll.availableWidth
                spacing: 12

                Repeater {
                    model: container.settingHelp

                    StepHint {
                        title: modelData[0]
                        hint: modelData[1]
                    }
                }
            }
        }
    }

    SheetDialog {
        id: applyDialog
        title: qsTr("Write to the motor configuration")
        rejectText: qsTr("Cancel")
        acceptText: qsTr("Write")
        onAccepted: applyConfig(configChanges)

        ColumnLayout {
            anchors.fill: parent
            spacing: 8

            ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(changeColumn.implicitHeight, 360)
                contentWidth: availableWidth
                clip: true

                ColumnLayout {
                    id: changeColumn
                    width: parent.width
                    spacing: 0

                    Repeater {
                        model: applyDialog.visible ? configChanges : []

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumHeight: 40
                            spacing: 8

                            Text {
                                Layout.fillWidth: true
                                text: mMcConf.getLongName(modelData[0]) || modelData[0]
                                wrapMode: Text.Wrap
                                color: Utility.getAppHexColor("lightText")
                            }

                            Text {
                                text: changeValue(modelData, modelData[4] ? mMcConf.getParamInt(modelData[0]) :
                                                                            mMcConf.getParamDouble(modelData[0]))
                                font.strikeout: true
                                color: Utility.getAppHexColor("disabledText")
                            }

                            Text {
                                text: "→"
                                color: Utility.getAppHexColor("disabledText")
                            }

                            Text {
                                text: changeValue(modelData, modelData[1])
                                font.weight: Font.Medium
                                color: Utility.getAppHexColor("accentText")
                            }
                        }
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                Layout.bottomMargin: 8
                text: applyDialog.visible ? changesNote() : ""
                wrapMode: Text.WordWrap
                color: Utility.getAppHexColor("normalText")
                font.pointSize: 11
            }
        }
    }

    // Stop is sent again until the run reports that it ended, as a short link dropout can lose it
    Timer {
        id: stopRetry
        interval: 200
        repeat: true
        onTriggered: {
            if (container.running && fetchItem < 0) {
                sendCode("(stop)")
            } else {
                stop()
            }
        }
    }

    function sendCode(str) {
        mCommands.sendCustomAppData(str + "\0")
    }

    function start() {
        // Otherwise a Stop still being sent could stop the new run
        stopRetry.stop()
        lastSeq = 0
        points = []
        dirs = []
        info = null
        fit = null
        fitTimer.stop()
        fitJob = null
        fitBase = null
        resMeas = null
        trace = []
        reps = []
        configChanges = []
        fitInfo.text = ""
        configRows = []
        configNote = ""
        statusDetail = ""
        running = true
        failed = false
        if (measRes.checked) {
            setStatus("Measuring the resistance")
        }
        plot.requestPaint()
        sendCode("(start " + current.realValue + " " + currentD.realValue + " " + angles.realValue + " " +
                 rampMs.realValue.toFixed(1) + " " + alignCurrent.realValue + " " + repeats.realValue + " " +
                 (measRes.checked ? 1 : 0) + " " + [0, 1, -1][triOrder.currentIndex] + " " + (locked.checked ? 1 : 0) + " " +
                 mMcConf.getParamDouble("foc_dt_us").toFixed(3) + ")")
    }

    // The machine parameters in the configuration, for the model lines
    function motor() {
        var l = mMcConf.getParamDouble("foc_motor_l")
        var dl = mMcConf.getParamDouble("foc_motor_ld_lq_diff")
        return {
            lambda: mMcConf.getParamDouble("foc_motor_flux_linkage"),
            l: l,
            ld: l - 0.5 * dl,
            lq: l + 0.5 * dl,
            dl: dl,
            pp: mMcConf.getParamInt("si_motor_poles") / 2
        }
    }

    // The MTPA maximum of the map is flat at high current, so that a single noisy bin at the top of the map,
    // which only the runs that reached that current fill, can move it by 15 degrees. The MTPA angle and the
    // torque losses use only bins with at least this many runs.
    property int mtpaMinRuns: 3

    // The angle in degrees that the firmware MTPA uses at current i, from the q axis
    function formulaAngle(i) {
        var m = motor()
        if (mMcConf.getParamEnum("foc_mtpa_mode") === 0 || i <= 0) {
            return 0
        }
        // With the saturation model the firmware runs at the maximum torque of the model, also without saliency
        // at zero current
        var cm = configModel(satMtpa)
        if (cm) {
            return modelMtpaAngle(cm, m, i)
        }
        return m.dl === 0 ? 0 : idToAngle(mtpaFormula(m.lambda, m.dl, m.dl, i), i)
    }

    /*
     * The d axis current of the maximum torque at current i, where
     * (Lq - Ldd) * iq^2 + (Ld - Lqq) * id^2 + 2 * Ldq * id * iq + (lambda - psi_x) * id = 0, with a = Lq - Ldd,
     * b = Lqq - Ld and lambda the flux linkage - psi_x + 2 * Ldq * iq, and without saturation a = b = Lq - Ld.
     * The firmware solves it as here, at the total current with the inductances at the measured currents, see
     * mcpwm_foc.c. It is rearranged as there without the division by a + b, so that it goes to zero with a, and
     * limited to 0.9 of the current as there, which the model can exceed beyond the measured currents.
     */
    function mtpaFormula(lambda, a, b, i) {
        var rootSum = lambda + Math.sqrt(Math.max(lambda * lambda + 4 * (a + b) * a * i * i, 0))
        var id = rootSum > 1e-9 ? -2 * a * i * i / rootSum : 0
        return Math.max(-0.9 * i, Math.min(0.9 * i, id))
    }

    // The bits of the saturation compensation: what uses the saturation model in the firmware
    property int satObserver: 1
    property int satMtpa: 2
    property int satDecoupling: 4
    property int satKp: 8
    function satBits() {
        return mMcConf.hasParam("foc_sat_lq0") && mMcConf.isParamBitfield("foc_sat_comp_mode") ?
                    mMcConf.getParamInt("foc_sat_comp_mode") : 0
    }

    // The saturation model in the configuration, when the firmware uses it for bit, or null
    function configModel(bit) {
        return satBits() & bit ? satConfigModel() : null
    }

    // The angle in degrees from the q axis towards negative id of the d axis current id at current i
    function idToAngle(id, i) {
        return Math.asin(Math.max(-1, Math.min(1, -id / i))) * 180 / Math.PI
    }

    // The inductance that the firmware observer uses at id and iq: the q axis inductance of the saturation
    // model when it is configured, or else the one between Ld and Lq with the angle of the current
    function firmwareL(m, id, iq) {
        var cm = configModel(satObserver)
        return cm ? lqAt(cm, id, iq) : angleL(m.l, m.dl, id, iq)
    }

    // The inductance between Ld and Lq with the angle of the current, which the observer uses without the
    // saturation model, from the motor inductance l and Lq - Ld
    function angleL(l, dl, id, iq) {
        if (dl !== 0 && (Math.abs(id) > 0.1 || Math.abs(iq) > 0.1)) {
            l = l - dl / 2 + dl * iq * iq / (id * id + iq * iq)
        }
        return l
    }

    function branch(dir, pol) {
        return points.filter(function(p) { return p.dir === dir && p.pol === pol }).sort(function(a, b) { return a.bin - b.bin })
    }

    // Whether point p has all runs of its branch. The flux differs between the runs, with the position and the
    // motion of the rotor, so where some did not fill the bin the average jumps, by 0.7 mWb on one motor.
    function hasAllRuns(p) {
        return branch(p.dir, p.pol).every(function(q) { return q.n <= p.n })
    }

    // Index of the measured angle closest to a, or -1
    function dirAt(a) {
        for (var j = 0; j < dirs.length; j++) {
            if (dirs[j] && Math.abs(dirs[j].angle - a) < 0.01) {
                return j
            }
        }
        return -1
    }

    function avg(list, key) {
        return list.reduce(function(s, x) { return s + x[key] }, 0) / list.length
    }

    /*
     * The measured rays of the map in the half plane of positive iq, sorted by their angle from the q axis
     * towards negative id. Each holds the change of the d axis flux and the q axis flux against the current.
     * The negative polarity is mirrored to positive iq, which turns the sign of the q axis flux and keeps the
     * d axis flux, and on the q axis both polarities are averaged. Bins with fewer than minRuns runs are left
     * out, but never more runs are asked for than the run had repeats. The cross current turns each point from
     * the angle of its ray, so its flux is moved back to that angle along the slope of the flux between the
     * neighbouring rays at the same current. The slope is over the angles that the neighbours were measured at,
     * as the cross current turns them too, by up to 17 degrees on a rotor that turned 36 degrees, where the
     * spacing of their rays gave half the move. A neighbour that stops at a lower current is extended, as
     * otherwise the top bins kept the flux of the angle they were measured at and moved the MTPA angle at the
     * top of the map by 3 degrees. From the points list, or all of them without it.
     */
    function buildRays(minRuns, list) {
        var from = list || points
        var nMin = Math.min(minRuns || 1, from.reduce(function(s, p) { return Math.max(s, p.n) }, 1))
        var byAngle = {}
        from.forEach(function(p) {
            var dir = dirs[p.dir]
            if (!dir || p.n < nMin) {
                return
            }
            var a = p.pol === 0 ? dir.angle : -dir.angle
            var key = a.toFixed(2)
            if (!byAngle[key]) {
                byAngle[key] = {angle: a, bins: {}}
            }
            var bins = byAngle[key].bins
            if (!bins[p.bin]) {
                bins[p.bin] = []
            }
            var sgn = p.pol === 0 ? 1 : -1
            bins[p.bin].push({r: Math.sqrt(p.id * p.id + p.iq * p.iq), a: Math.atan2(-p.id, sgn * p.iq) * 180 / Math.PI,
                              psiD: p.psiD, psiQ: sgn * p.psiQ})
        })

        var rays = []
        Object.keys(byAngle).forEach(function(key) {
            var e = byAngle[key]
            var pts = [{r: 0, a: e.angle, psiD: 0, psiQ: 0}]
            Object.keys(e.bins).map(Number).sort(function(a, b) { return a - b }).forEach(function(b) {
                var l = e.bins[b]
                pts.push({r: avg(l, "r"), a: avg(l, "a"), psiD: avg(l, "psiD"), psiQ: avg(l, "psiQ")})
            })
            rays.push({angle: e.angle, pts: pts})
        })
        rays.sort(function(a, b) { return a.angle - b.angle })

        var measured = rays.map(function(ray) { return {angle: ray.angle, pts: ray.pts} })
        rays.forEach(function(ray, k) {
            var lo = measured[Math.max(k - 1, 0)], hi = measured[Math.min(k + 1, rays.length - 1)]
            if (lo === hi) {
                return
            }
            ray.pts = ray.pts.map(function(p) {
                var pl = measuredAt(lo, p.r), ph = measuredAt(hi, p.r)
                var f = (p.a - ray.angle) / (ph.a - pl.a)
                // Neighbours that the cross current turned past each other give no slope
                return ph.a > pl.a ? {r: p.r, psiD: p.psiD - f * (ph.psiD - pl.psiD), psiQ: p.psiQ - f * (ph.psiQ - pl.psiQ)} : p
            })
        })
        return rays
    }

    // The flux and the measured angle of a ray of buildRays before the cross current correction, at current r,
    // linear between the bins and beyond the last one
    function measuredAt(ray, r) {
        var pts = ray.pts, k = 1
        while (k < pts.length - 1 && r > pts[k].r) {
            k++
        }
        var p0 = pts[k - 1], p1 = pts[k]
        var f = p1.r > p0.r ? (r - p0.r) / (p1.r - p0.r) : 1
        return {psiD: p0.psiD + f * (p1.psiD - p0.psiD), psiQ: p0.psiQ + f * (p1.psiQ - p0.psiQ), a: p0.a + f * (p1.a - p0.a)}
    }

    // [psi-d, psi-q] on a ray at current r, linear between the bins, or null beyond the measured current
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
     * [psi-d, psi-q] at id and iq, with psi-d the change from the magnet flux, or null outside of the
     * measured map. Linear along each ray and Catmull-Rom between the rays, which are evenly spaced.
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

    // The largest current and the largest d axis current that were measured
    function extent() {
        var iMax = 0, dMax = 0
        points.forEach(function(p) {
            iMax = Math.max(iMax, Math.sqrt(p.id * p.id + p.iq * p.iq))
            dMax = Math.max(dMax, Math.abs(p.id))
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
        return 1.5 * m.pp * ((m.lambda + p[0]) * iq - p[1] * id)
    }

    // The angle of the highest torque at current i, within the angles where the map reaches that current
    // Saturation can move the maximum to positive id, where Lq has saturated below Ld, so the search starts
    // there.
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
        // At the end of the measured d axis range the maximum may be beyond it
        best.limited = best.angle === last && last < 90
        return best
    }

    // The angles around the best one that give at least 1 - frac of its torque, up to the edge of the map and of
    // the search in bestAngle, as with no points the current is 0 and every angle gives the same torque
    function angleBand(rays, m, i, best, frac) {
        var lo = best.angle, hi = best.angle
        while (lo > -30 && torqueAt(rays, m, i, lo - 0.25) >= best.torque * (1 - frac)) {
            lo -= 0.25
        }
        while (hi < 90 && torqueAt(rays, m, i, hi + 0.25) >= best.torque * (1 - frac)) {
            hi += 0.25
        }
        return [lo, hi]
    }

    // ---------------------------------------------------------------------------------------------------------
    // The saturation model of the firmware and its fit. The same in Standstill Saturation and Saturation
    // Detection.

    /*
     * The saturation model, see foc_sat_update, in the currents x = id / I and y = iq / I and the fluxes over
     * the flux linkage lambda, so that an inductance is L * I / lambda. p holds Lq0, Ld0, the floor f, a1, a2,
     * b0, b1, d1 and d2:
     *   Lq = Lq0 * (f + (1 - f) / r), r = sqrt(a^2 + (c y)^2), a = 1 + a1 x + a2 x^2, c = b0 + b1 x
     *   Ld = Ld0 / (1 + d1 x + d2 x^2)
     *   psi-q = Lq y and psi-d = lambda + Ld x - psi-x, where psi-x follows from the co-energy, so that the flux
     *   is reciprocal: d psi-d / d iq = d psi-q / d id.
     * a and the denominator of Ld are limited to 0.3, as in the firmware. out gets psi-d - lambda, psi-q, the
     * incremental inductances Ldd, Lqq and Ldq, and Lq, Ld and psi-x.
     */
    function satEval(p, x, y, out) {
        var ll = p[2] * p[0], l1 = p[0] - ll, u = y * y
        var a = 1 + x * (p[3] + x * p[4]), a1 = p[3] + 2 * x * p[4], a2 = 2 * p[4]
        if (!(a > 0.3)) {
            a = 0.3; a1 = 0; a2 = 0
        }
        var c = p[5] + x * p[6]
        var r = Math.sqrt(a * a + c * c * u), ir = 1 / r, ira = 1 / (r + a)
        // The change of r with x, and the part of the co-energy that saturates, l1 y^2 / (r + a), with the change
        // of the log of its denominator, of which psi-x is minus the change with x
        var r1 = (a * a1 + c * p[6] * u) * ir
        var r2 = (a1 * a1 + a * a2 + p[6] * p[6] * u - r1 * r1) * ir
        var s1 = (r1 + a1) * ira, w = l1 * u * ira
        var dd = 1 + x * (p[7] + x * p[8]), dd1 = p[7] + 2 * x * p[8]
        if (!(dd > 0.3)) {
            dd = 0.3; dd1 = 0
        }
        var ld = p[1] / dd, lq = ll + l1 * ir, psiX = w * s1
        out[0] = ld * x - psiX
        out[1] = lq * y
        out[2] = ld * (dd - x * dd1) / dd + w * (2 * s1 * s1 - (r2 + a2) * ira)
        out[3] = ll + l1 * a * a * ir * ir * ir
        out[4] = -l1 * y * r1 * ir * ir
        out[5] = lq
        out[6] = ld
        out[7] = psiX
    }

    // The model f at id and iq in amperes, f from satFromConfig or satFit: psiD is the change from the flux linkage
    function satAt(f, id, iq) {
        var o = [0, 0, 0, 0, 0, 0, 0, 0]
        satEval(f.p, id / f.i, iq / f.i, o)
        var l = f.lambda / f.i
        return {psiD: o[0] * f.lambda, psiQ: o[1] * f.lambda, ldd: o[2] * l, lqq: o[3] * l, ldq: o[4] * l, lq: o[5] * l,
            ld: o[6] * l, psiX: o[7] * f.lambda}
    }

    // The names of the parameters of the model in the configuration
    readonly property var satParamNames: ["foc_sat_lq0", "foc_sat_ld0", "foc_sat_lq_floor", "foc_sat_iq", "foc_sat_iqx",
        "foc_sat_ix", "foc_sat_ixx", "foc_sat_id", "foc_sat_idd"]

    /*
     * The model of the values c of satParamNames in that order: Lq0, Ld0, the floor and the saturation currents Iq,
     * Iqx, Ix, Ixx, Id and Idd, where a current of 0 is off, as in foc_precalc_live_values:
     *   a = 1 + id / Ix +- (id / Ixx)^2, c = sqrt(3) / Iq * (1 + id / Iqx), Ld0 / Ld = 1 + id / Id +- (id / Idd)^2
     * with the sign of Ixx and Idd. Iq is the q current at which the part of Lq0 above the floor has halved, at
     * id = 0. An inductance of 0 is lq or ld, those of the motor inductance. In amperes and henries, so with I = 1
     * and lambda = 1.
     */
    function satFromConfig(c, lq, ld) {
        var inv = function(v) { return Math.abs(v) > 0.01 ? 1 / v : 0 }
        var inv2 = function(v) { return Math.abs(v) > 0.01 ? Math.sign(v) / (v * v) : 0 }
        var b0 = Math.sqrt(3) * inv(Math.abs(c[3]))
        return {i: 1, lambda: 1, p: [c[0] > 1e-9 ? c[0] : lq, c[1] > 1e-9 ? c[1] : ld, Math.min(Math.max(c[2], 0), 1),
            inv(c[5]), inv2(c[6]), b0, b0 * inv(c[4]), inv(c[7]), inv2(c[8])]}
    }

    // The model in the configuration, or null when it has none
    function satConfigModel() {
        if (!mMcConf.hasParam("foc_sat_lq0")) {
            return null
        }
        var l = mMcConf.getParamDouble("foc_motor_l")
        var dl = mMcConf.getParamDouble("foc_motor_ld_lq_diff")
        var f = satFromConfig(satParamNames.map(function(n) { return mMcConf.getParamDouble(n) }), l + 0.5 * dl, l - 0.5 * dl)
        return f.p[0] > 0 && f.p[1] > 0 ? f : null
    }

    // The values of satParamNames for model f. A current beyond a million amperes is off.
    function satToConfig(f) {
        var p = f.p, s = f.i
        // c enters squared, so its sign does not count
        var b0 = p[5] < 0 ? -p[5] : p[5], b1 = p[5] < 0 ? -p[6] : p[6]
        var cur = function(v) { return v !== 0 && Math.abs(s / v) <= 1e6 ? s / v : 0 }
        var cur2 = function(v) { return cur(Math.sign(v) * Math.sqrt(Math.abs(v))) }
        var iq = b0 > 0 ? cur(b0 / Math.sqrt(3)) : 0
        return [p[0] * f.lambda / s, p[1] * f.lambda / s, Math.round(p[2] * 1e4) / 1e4, iq, iq !== 0 ? cur(b1 / b0) : 0,
            cur(p[3]), cur2(p[4]), cur(p[7]), cur2(p[8])]
    }

    /*
     * Prepares the fit of the model to the flux, which satFitStep runs a part at a time. pts are the points as
     * {id, iq, psiD, psiQ}, with psiD the change from the flux linkage lambda, at iq >= 0 and id <= 0, where the
     * firmware runs. rays are the rays from the q axis towards negative id as {angle, pts}, angle in degrees from
     * the q axis and pts as {r, psiD, psiQ} at current r along the ray, sorted by r. lq0 and ld0 are the
     * inductances at zero current, which the current controllers are tuned for. With qOnly, when the d axis was
     * not measured, Ld0 stays at ld0 and the terms of id at 0.
     *
     * The fit is least squares of the flux by Levenberg-Marquardt, from three starts, each in its own
     * parameters, with these constraints:
     *  - The incremental inductance of the model along each ray, which Kp of the current controllers follows with
     *    gain scheduling, stays below 1.1 times the slope of the measured flux plus twice its standard error, as
     *    a higher Kp than the motor has can make them unstable. Capped at lq0 and ld0, as the firmware caps it.
     *  - Out to 1.5 times the largest current and id from -1.5 to 0.5 times it, beyond the measured currents, a
     *    and the denominator of Ld stay above 0.35, the incremental inductances above 3 % of Ld0 and 2 % of Lq0
     *    and the inductance matrix clearly positive definite, so that the current controllers, MTPA and the
     *    observer never see a flux that turns back.
     *  - Lq0 and Ld0 stay within 0.3 to 3 and 0.3 to 6 times lq0 and ld0, and the floor within 0 to 0.8.
     * The constraints are checked on a finer grid at the end, and the fit runs again with the points that fail.
     */
    function satFitStart(pts, rays, lambda, lq0, ld0, qOnly) {
        var s = 0
        pts.forEach(function(p) { s = Math.max(s, Math.sqrt(p.id * p.id + p.iq * p.iq)) })
        if (!(s > 0) || !(lambda > 0) || !(lq0 > 0) || !(ld0 > 0) || pts.length < 10) {
            return null
        }
        var ln = s / lambda
        var job = {i: s, lambda: lambda, lq0: lq0 * ln, ld0: ld0 * ln, x: [], y: [], pd: [], pq: [],
            kx: [], ky: [], nd: [], nq: [], kb: [], gx: [], gy: []}
        pts.forEach(function(p) {
            job.x.push(p.id / s); job.y.push(p.iq / s); job.pd.push(p.psiD / lambda); job.pq.push(p.psiQ / lambda)
        })

        // The slope of the flux along each ray, of psi . n with n the direction of the ray, from a straight line
        // through each bin and two on either side. Its standard error is from the noise, which is estimated from
        // how far each bin is from the line through its neighbours.
        var sl = []
        var e2 = 0, ne = 0
        rays.forEach(function(ray) {
            var a = ray.angle * Math.PI / 180, nd = -Math.sin(a), nq = Math.cos(a)
            var r = [], v = []
            ray.pts.forEach(function(q) {
                if (q.r > 0) {
                    r.push(q.r / s); v.push((q.psiD * nd + q.psiQ * nq) / lambda)
                }
            })
            for (var k = 1; k + 1 < r.length; k++) {
                var span = r[k + 1] - r[k - 1]
                if (span > 0) {
                    var t = (r[k] - r[k - 1]) / span
                    var e = v[k] - (v[k - 1] + t * (v[k + 1] - v[k - 1]))
                    e2 += e * e / (1 + t * t + (1 - t) * (1 - t))
                    ne++
                }
            }
            for (k = 0; k < r.length; k++) {
                var lo = Math.max(0, k - 2), hi = Math.min(r.length, k + 3)
                if (hi - lo < 3) {
                    continue
                }
                var mr = 0, mv = 0
                for (var j = lo; j < hi; j++) {
                    mr += r[j]; mv += v[j]
                }
                mr /= hi - lo; mv /= hi - lo
                var srr = 0, srv = 0
                for (j = lo; j < hi; j++) {
                    srr += (r[j] - mr) * (r[j] - mr); srv += (r[j] - mr) * (v[j] - mv)
                }
                if (srr > 0) {
                    sl.push({x: r[k] * nd, y: r[k] * nq, nd: nd, nq: nq, slope: srv / srr, srr: srr})
                }
            }
        })
        var noise = ne > 0 ? Math.sqrt(e2 / ne) : 0
        sl.forEach(function(q) {
            if (q.slope > 0) {
                job.kx.push(q.x); job.ky.push(q.y); job.nd.push(q.nd); job.nq.push(q.nq)
                job.kb.push(1.1 * (q.slope + 2 * noise / Math.sqrt(q.srr)))
            }
        })
        job.noise = noise * lambda
        job.grid = satGrid(21)
        job.gx = job.grid.x.slice(); job.gy = job.grid.y.slice()
        job.starts = [0.5, 1.5, 4].map(function(b0) { return [job.lq0, job.ld0, 0.05, 0, 0, b0, 0, 0, 0] })
        job.free = qOnly ? [0, 2, 5] : [0, 1, 2, 3, 4, 5, 6, 7, 8]
        job.best = null
        job.stage = 0
        job.recheck = 0
        job.lm = null
        job.iters = 0
        job.done = false
        job.progress = 0
        return job
    }

    // The grid of the constraints, n by n over id from -1.5 to 0.5 and iq from 0 to 1.5 times the largest current,
    // within 1.5 times it
    function satGrid(n) {
        var g = {x: [], y: []}
        for (var j = 0; j < n; j++) {
            for (var k = 0; k < n; k++) {
                var x = -1.5 + 2 * k / (n - 1), y = 1.5 * j / (n - 1)
                if (x * x + y * y <= 2.25 + 1e-9) {
                    g.x.push(x); g.y.push(y)
                }
            }
        }
        return g
    }

    // Whether the model breaks a constraint on the grid at x, y, see satFitStart
    function satBad(p, x, y, o) {
        satEval(p, x, y, o)
        var a = 1 + x * (p[3] + x * p[4]), dd = 1 + x * (p[7] + x * p[8])
        var det = o[2] * o[3] - o[4] * o[4]
        return a < 0.35 || dd < 0.35 || !(o[2] / p[1] >= 0.03) || !(o[3] / p[0] >= 0.02) ||
                !(det / Math.max(Math.abs(o[2] * o[3]), 1e-9) >= 0.1)
    }

    // The residuals of the fit at the parameters p, see satFitStart
    function satResiduals(job, p) {
        var lo = [0.3 * job.lq0, 0.3 * job.ld0, 0], hi = [3 * job.lq0, 6 * job.ld0, 0.8]
        var pc = p.slice(), res = []
        for (var k = 0; k < 3; k++) {
            if (p[k] < lo[k]) {
                res.push(10 * (lo[k] - p[k])); pc[k] = lo[k]
            } else if (p[k] > hi[k]) {
                res.push(10 * (p[k] - hi[k])); pc[k] = hi[k]
            } else {
                res.push(0)
            }
        }
        var o = [0, 0, 0, 0, 0, 0, 0, 0]
        for (k = 0; k < job.x.length; k++) {
            satEval(pc, job.x[k], job.y[k], o)
            res.push(o[0] - job.pd[k], o[1] - job.pq[k])
        }
        for (k = 0; k < job.kx.length; k++) {
            satEval(pc, job.kx[k], job.ky[k], o)
            var nd = job.nd[k], nq = job.nq[k]
            var l = nd * nd * Math.min(o[2], job.ld0) + 2 * nd * nq * o[4] + nq * nq * Math.min(o[3], job.lq0)
            res.push(2 * Math.max(l / job.kb[k] - 1, 0))
        }
        for (k = 0; k < job.gx.length; k++) {
            var x = job.gx[k]
            satEval(pc, x, job.gy[k], o)
            var a = 1 + x * (pc[3] + x * pc[4]), dd = 1 + x * (pc[7] + x * pc[8])
            res.push(Math.SQRT2 * Math.max(0.35 - a, 0), Math.max(0.35 - dd, 0), Math.max(0.03 - o[2] / pc[1], 0),
                     Math.max(0.02 - o[3] / pc[0], 0),
                     10 * Math.max(0.1 - (o[2] * o[3] - o[4] * o[4]) / Math.max(Math.abs(o[2] * o[3]), 1e-9), 0))
        }
        for (k = 0; k < res.length; k++) {
            if (!isFinite(res[k])) {
                res[k] = 1e3
            }
        }
        return res
    }

    function satCost(r) {
        var c = 0
        for (var k = 0; k < r.length; k++) {
            c += r[k] * r[k]
        }
        return c
    }

    // One step of Levenberg-Marquardt in the free parameters, with the Jacobian by forward differences. False when
    // it is done.
    function satLmStep(job, lm) {
        var free = job.free, n = free.length, r = lm.r, m = r.length
        var jac = []
        for (var k = 0; k < n; k++) {
            var q = lm.p.slice()
            var h = 1e-6 * Math.max(1, Math.abs(q[free[k]]))
            q[free[k]] += h
            var rq = satResiduals(job, q)
            var col = new Array(m)
            for (var j = 0; j < m; j++) {
                col[j] = (rq[j] - r[j]) / h
            }
            jac.push(col)
        }
        var a = [], g = []
        for (k = 0; k < n; k++) {
            a.push(new Array(n).fill(0))
            var gk = 0, ck = jac[k]
            for (j = 0; j < m; j++) {
                gk += ck[j] * r[j]
            }
            g.push(gk)
            for (var l = 0; l <= k; l++) {
                var s = 0, cl = jac[l]
                for (j = 0; j < m; j++) {
                    s += ck[j] * cl[j]
                }
                a[k][l] = s
                a[l][k] = s
            }
        }
        var step = null
        for (var t = 0; t < 20; t++) {
            var am = a.map(function(row, i) { var c = row.slice(); c[i] += lm.mu * (row[i] + 1e-12); return c })
            step = solve(am, g.map(function(v) { return -v }))
            if (!step) {
                lm.mu *= 10
                continue
            }
            var pn = lm.p.slice()
            for (k = 0; k < n; k++) {
                pn[free[k]] += step[k]
            }
            var rn = satResiduals(job, pn)
            var cn = satCost(rn)
            if (isFinite(cn) && cn < lm.cost) {
                lm.p = pn; lm.r = rn; lm.cost = cn
                lm.mu = Math.max(lm.mu / 3, 1e-9)
                lm.hist.push(cn)
                lm.it++
                var small = step.every(function(v) { return Math.abs(v) < 1e-9 })
                var h3 = lm.hist.length > 3 ? lm.hist[lm.hist.length - 4] : Infinity
                return !small && lm.it < 200 && !(h3 - cn < 1e-4 * h3)
            }
            lm.mu *= 4
        }
        return false
    }

    function satLmInit(job, p0) {
        var r = satResiduals(job, p0)
        return {p: p0.slice(), r: r, cost: satCost(r), mu: 1e-3, it: 0, hist: [satCost(r)]}
    }

    /*
     * Runs the fit of job from satFitStart for about ms milliseconds. True when it is done, with the model in
     * job.result, or null when it failed. job.progress goes from 0 to 1.
     */
    function satFitStep(job, ms) {
        var t0 = Date.now()
        var nStarts = job.starts.length
        while (!job.done && Date.now() - t0 < ms) {
            if (!job.lm) {
                job.lm = satLmInit(job, job.stage < nStarts ? job.starts[job.stage] : job.best.p)
            }
            var more = satLmStep(job, job.lm)
            job.iters++
            if (more) {
                job.progress = Math.min((job.stage + Math.min(job.lm.it / 40, 0.95)) / (nStarts + 1), 0.98)
                continue
            }
            if (!job.best || job.lm.cost < job.best.cost) {
                job.best = {p: job.lm.p, cost: job.lm.cost}
            }
            job.lm = null
            job.stage++
            job.progress = Math.min(job.stage / (nStarts + 1), 0.98)
            if (job.stage < nStarts) {
                continue
            }
            // The constraints on a finer grid, where the points that fail join the grid of the fit
            var fine = satGrid(61), o = [0, 0, 0, 0, 0, 0, 0, 0], bad = 0
            for (var k = 0; k < fine.x.length; k++) {
                if (satBad(job.best.p, fine.x[k], fine.y[k], o)) {
                    job.gx.push(fine.x[k]); job.gy.push(fine.y[k])
                    bad++
                }
            }
            if (bad > 0 && job.recheck < 3) {
                job.recheck++
                // The cost changes with the grid
                job.best.cost = Infinity
                continue
            }
            job.done = true
        }
        if (!job.done) {
            return false
        }
        var p = job.best.p.slice()
        var lo = [0.3 * job.lq0, 0.3 * job.ld0, 0], hi = [3 * job.lq0, 6 * job.ld0, 0.8]
        for (var j = 0; j < 3; j++) {
            p[j] = Math.min(Math.max(p[j], lo[j]), hi[j])
        }
        job.progress = 1
        job.result = p.every(isFinite) ? {i: job.i, lambda: job.lambda, p: p} : null
        return true
    }

    // The apparent inductances, the flux with psi-d the change from the flux linkage, and the incremental
    // inductances lqq, ldd and ldq of model f at id and iq
    function lqAt(f, id, iq) {
        return satAt(f, id, iq).lq
    }

    function ldAt(f, id) {
        return satAt(f, id, 0).ld
    }

    function modelAt(f, id, iq) {
        var m = satAt(f, id, iq)
        return [m.psiD, m.psiQ]
    }

    function incModelAt(f, id, iq) {
        return satAt(f, id, iq)
    }

    // The incremental inductances of the map at id and iq, by central differences over h, which is about one bin
    // of the measurement, and one-sided at the edge of the map. Null outside of it.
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
            var inc = incMapAt(rays, id, iq, ext.iMax / 16)
            if (inc) {
                res.push({i: i, id: id, iq: iq, map: inc})
            }
        }
        return res
    }

    /*
     * The inductance that the firmware sets Kp of each axis of the current controller for, at id and iq, as
     * {ld, lq}: the motor inductance from lq and ld, the inductances at zero current that Kp is tuned for, or
     * with gain scheduling the incremental inductance of the axis from the saturation model f when there is one,
     * limited to between 5 % of and that at zero current, see control_2dof.
     */
    function kpL(lq, ld, id, iq, sched, f) {
        var l = 0.5 * (lq + ld)
        if (!sched || !(l > 1e-9) || !(ld > 1e-9)) {
            return {ld: l, lq: l}
        }
        var inc = f ? satAt(f, id, iq) : {ldd: ld, lqq: lq}
        return {ld: Math.min(Math.max(inc.ldd, 0.05 * ld), ld), lq: Math.min(Math.max(inc.lqq, 0.05 * lq), lq)}
    }

    // The bandwidth of the current controllers over the one they are tuned for, along a path from incPath: the
    // inductance that Kp is set for over the incremental one of the map, as [min, max] for each axis. lq, ld,
    // sched and f as for kpL.
    function bandwidthRange(path, lq, ld, sched, f) {
        var r = {d: [Infinity, -Infinity], q: [Infinity, -Infinity]}
        path.forEach(function(p) {
            var kl = kpL(lq, ld, p.id, p.iq, sched, f)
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

    function gainSched() {
        return (satBits() & satKp) !== 0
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

    // Weighted least squares of y on the columns x, from rows of {x, y, w}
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
        return solve(a, b)
    }

    /*
     * Starts the fit of the model to the measured points, see satFitStart, which fitTimer runs a part at a time
     * so that the UI stays responsive. The points at id <= 0, where the firmware runs, with the negative
     * polarity mirrored to positive iq, and the rays of buildRays there. The inductances at zero current, which
     * apply writes, hold Kp, or the configured ones when they were not measured. The fit has its own Lq0 and Ld0,
     * the best over all currents. Without the d axis only Lq0, the floor and Iq are fitted. Bins without all runs
     * are left out, as a jump in the flux gives a false slope there, which the Kp constraint would hold the whole
     * model below.
     */
    function startFit() {
        fitTimer.stop()
        fitJob = null
        fitBase = null
        var ext = extent()
        var m = motor()
        var c = configParams()
        var measured = isFinite(c.lq) && isFinite(c.ld)
        var useD = ext.dMax > 0.05 * ext.iMax
        var pts = [], flux = 0
        var full = points.filter(hasAllRuns)
        full.forEach(function(p) {
            var dir = dirs[p.dir]
            if (dir && (p.id <= 0 || dir.angle === 0)) {
                var sgn = p.iq < 0 ? -1 : 1
                pts.push({id: p.id, iq: sgn * p.iq, psiD: p.psiD, psiQ: sgn * p.psiQ})
                flux = Math.max(flux, Math.sqrt(p.psiD * p.psiD + p.psiQ * p.psiQ))
            }
        })
        var rays = buildRays(1, full).filter(function(r) { return r.angle >= 0 && (useD || r.angle === 0) })
        // The flux linkage only scales the fit
        var job = satFitStart(pts, rays, m.lambda > 0 ? m.lambda : flux, measured ? c.lq : m.lq, measured ? c.ld : m.ld, !useD)
        if (job) {
            job.useD = useD
            job.l0Measured = measured
            fitJob = job
            fitProgress = 0
            fitTimer.start()
        }
        updateFromConfig()
    }

    // The fit runs a part at a time
    property var fitJob: null
    property real fitProgress: 0
    // The fitted model, which fitStats evaluates with the configuration
    property var fitBase: null

    Timer {
        id: fitTimer
        interval: 5
        repeat: true
        onTriggered: {
            if (!fitJob) {
                stop()
                return
            }
            var done = satFitStep(fitJob, 30)
            fitProgress = fitJob.progress
            if (done) {
                stop()
                var r = fitJob.result
                if (r) {
                    fitBase = {i: r.i, lambda: r.lambda, p: r.p, useD: fitJob.useD, l0Measured: fitJob.l0Measured,
                        lqRef: fitJob.lq0 * fitJob.lambda / fitJob.i, ldRef: fitJob.ld0 * fitJob.lambda / fitJob.i}
                }
                fitJob = null
                updateFromConfig()
            }
        }
    }

    // Model f of the fit with how it does on the map, as the firmware with the configuration would use it
    function fitStats(base) {
        var f = {i: base.i, lambda: base.lambda, p: base.p, useD: base.useD, l0Measured: base.l0Measured, lqRef: base.lqRef,
            ldRef: base.ldRef}
        var ext = extent()
        var m = motor()

        // The largest errors of the model at the points, against the largest flux change. Only at id <= 0 and
        // in bins with all runs, which it was fitted to.
        var errQ = 0, errD = 0, ref = 0
        points.forEach(function(p) {
            if (!dirs[p.dir]) {
                return
            }
            var mp = modelAt(f, p.id, p.iq)
            if ((p.id <= 0 || dirs[p.dir].angle === 0) && hasAllRuns(p)) {
                errQ = Math.max(errQ, Math.abs(mp[1] - p.psiQ))
                errD = Math.max(errD, Math.abs(mp[0] - p.psiD))
            }
            ref = Math.max(ref, Math.sqrt(p.psiD * p.psiD + p.psiQ * p.psiQ))
        })
        f.errQ = ref > 0 ? errQ / ref : NaN
        f.errD = ref > 0 ? errD / ref : NaN

        // The torque that the firmware MTPA with the model loses, and the observer angle error with its
        // inductance, along that MTPA path
        var rays = buildRays()
        var mtpaRays = buildRays(mtpaMinRuns)
        f.loss = NaN
        f.lossAt = 0
        f.err = NaN
        f.errAt = 0
        for (var n = 2; n <= 20; n++) {
            var i = ext.iMax * n / 20
            var a = modelMtpaAngle(f, m, i)
            var best = bestAngle(mtpaRays, m, i)
            var t = torqueAt(mtpaRays, m, i, a)
            if (isFinite(best.angle) && !best.limited && isFinite(t)) {
                var loss = Math.max(0, 1 - t / best.torque)
                if (!(loss <= f.loss)) {
                    f.loss = loss
                    f.lossAt = i
                }
            }
            var id = -i * Math.sin(a * Math.PI / 180), iq = i * Math.cos(a * Math.PI / 180)
            var p = mapAt(rays, id, iq)
            if (p) {
                var l = lqAt(f, id, iq)
                var err = Math.abs(Math.atan2(p[1] - l * iq, m.lambda + p[0] - l * id)) * 180 / Math.PI
                if (!(err <= f.err)) {
                    f.err = err
                    f.errAt = i
                }
            }
        }

        // Its incremental inductances against those of the map along that path, and the bandwidth of the current
        // controllers with gain scheduling from them, and with the same Kp for both axes, after apply
        var path = incPath(rays, ext, function(i) { return modelMtpaAngle(f, m, i) })
        f.incErrQ = NaN
        f.incErrD = NaN
        path.forEach(function(p) {
            var inc = incModelAt(f, p.id, p.iq)
            if (p.map.lqq > 0) {
                f.incErrQ = Math.max(isFinite(f.incErrQ) ? f.incErrQ : 0, Math.abs(inc.lqq / p.map.lqq - 1))
            }
            if (p.map.ldd > 0) {
                f.incErrD = Math.max(isFinite(f.incErrD) ? f.incErrD : 0, Math.abs(inc.ldd / p.map.ldd - 1))
            }
        })
        f.bwSched = bandwidthRange(path, f.lqRef, f.ldRef, true, f)
        f.bwFixed = bandwidthRange(path, f.lqRef, f.ldRef, false, null)
        return f
    }

    /*
     * The MTPA angle that the firmware would run at current i with the model: its MTPA formula, with the
     * inductances of the model at the measured currents, every control cycle. That settles where the formula
     * gives the current it was evaluated at, which is iterated to here, halfway each step, as at high current
     * the formula can overshoot. The current rises over the first steps, as the firmware limits it to the
     * measured one: at full current from id = 0 the formula can have no solution on a strongly saturated motor,
     * where the firmware reaches the maximum from lower current.
     */
    function modelMtpaAngle(f, m, i) {
        var id = 0
        for (var k = 0; k < 100; k++) {
            var ik = i * Math.min((k + 1) / 20, 1)
            var iq = Math.sqrt(Math.max(ik * ik - id * id, 0))
            var s = satAt(f, id, iq)
            var lambda = m.lambda - s.psiX + 2 * s.ldq * iq
            var next = 0.5 * (id + mtpaFormula(lambda, s.lq - s.ldd, s.lqq - s.ld, ik))
            var done = k >= 19 && Math.abs(next - id) < 1e-4 * i
            id = next
            if (done) {
                break
            }
        }
        return idToAngle(id, i)
    }

    function fitText(f) {
        if (fitJob) {
            return "Fitting the saturation model to the points."
        }
        if (!f) {
            return points.length > 0 ? "The model could not be fitted to these points." : ""
        }
        var uh = function(x) { return (x * 1e6).toPrecision(4) + " µH" }
        var s = "Saturation model fitted, see the table" + (f.useD ? "" : ", only on the q axis as the d axis was not measured") +
                ". At zero current it has Lq0 " + uh(lqAt(f, 0, 0)) + " and Ld0 " + uh(ldAt(f, 0)) + ", the best fit over all currents, against " +
                uh(f.lqRef) + " and " + uh(f.ldRef) + (f.l0Measured ? " from the flux at low current" : " in the configuration, as they were not measured") +
                ", which the current controllers are tuned for."
        s += " Largest error of the model at id ≤ 0 " + (f.errQ * 100).toFixed(1) + " % on ψq and " + (f.errD * 100).toFixed(1) +
                " % on ψd, of the largest flux change."
        if (isFinite(f.loss)) {
            s += " With the model in the firmware MTPA, the torque is up to " +
                    (f.loss * 100).toFixed(1) + " % below the best of the map, at " + f.lossAt.toFixed(0) + " A."
        }
        if (isFinite(f.err)) {
            s += " With its inductance in the observer, along that path, the observer angle is off by up to " + f.err.toFixed(1) +
                    "°, at " + f.errAt.toFixed(0) + " A."
        }
        if (isFinite(f.incErrQ)) {
            s += " Its incremental inductances there are within " + (f.incErrQ * 100).toFixed(0) + " % of the map on q" +
                    (isFinite(f.incErrD) ? " and " + (f.incErrD * 100).toFixed(0) + " % on d" : "") +
                    ", and with them in current controller gain scheduling the bandwidth is " + rangeText(f.bwSched.q) + " of the tuned one on q" +
                    (isFinite(f.bwSched.d[0]) ? " and " + rangeText(f.bwSched.d) + " on d" : "") +
                    ", against " + rangeText(f.bwFixed.q) + (isFinite(f.bwFixed.d[0]) ? " and " + rangeText(f.bwFixed.d) : "") +
                    " with the same Kp for both axes."
        }
        return s
    }

    /*
     * The inductance at zero current on one axis, from the measured angle j on it: the slope at zero of a
     * cubic through zero, fitted to the flux of both polarities up to 30 % of the largest current iMax. The
     * even term takes up the asymmetry of the d axis, where positive id saturates the iron that the magnets
     * already load. Null without points on both sides.
     */
    function lowInductance(j, qAxis, iMax) {
        var rows = []
        var pos = false, neg = false
        points.forEach(function(p) {
            var x = qAxis ? p.iq : p.id
            if (p.dir === j && Math.abs(x) > 0.02 * iMax && Math.abs(x) <= 0.3 * iMax) {
                var u = x / iMax
                rows.push({x: [u, u * u, u * u * u], y: qAxis ? p.psiQ : p.psiD, w: 1})
                if (x > 0) {
                    pos = true
                } else {
                    neg = true
                }
            }
        })
        if (rows.length < 4 || !pos || !neg) {
            return null
        }
        var c = wls(rows)
        return c && c[0] > 0 ? c[0] / iMax : null
    }

    /*
     * The parameters of the motor configuration that do not model saturation, from the measurement, next to
     * the configured ones. The inductances are those at zero current, as the motor detection measures them,
     * and the current controller gains follow from them as the detection sets them, with the time constant
     * that the current controller has now. The flux linkage needs the motor turning, as at standstill the
     * magnets induce no voltage.
     */
    function configParams() {
        var ext = extent()
        var res = {r: resMeas ? resMeas.r : NaN, lq: NaN, ld: NaN, iFit: 0.3 * ext.iMax}
        if (ext.iMax > 0) {
            var jq = dirAt(0), jd = dirAt(90)
            var lq = jq >= 0 ? lowInductance(jq, true, ext.iMax) : null
            var ld = jd >= 0 ? lowInductance(jd, false, ext.iMax) : null
            res.lq = lq === null ? NaN : lq
            res.ld = ld === null ? NaN : ld
        }
        res.l = 0.5 * (res.ld + res.lq)
        res.dl = res.lq - res.ld
        var lConf = mMcConf.getParamDouble("foc_motor_l")
        var kpConf = mMcConf.getParamDouble("foc_current_kp")
        res.tau = kpConf > 0 && lConf > 0 ? lConf / kpConf : NaN
        res.kp = res.l / res.tau
        res.ki = res.r / res.tau
        return res
    }

    function maxMotion() {
        return Math.max.apply(null, dirs.filter(function(d) { return d && d.target > 0 }).map(function(d) { return d.motion }))
    }

    // The units of the parameters of the model as [scale, unit], see satParamNames
    readonly property var satUnits: [[1e6, "µH"], [1e6, "µH"], [100, "%"], [1, "A"], [1, "A"], [1, "A"], [1, "A"], [1, "A"], [1, "A"]]

    // The values of satParamNames that the fit f gives. Without the d axis only Lq0, the floor and Iq, and the
    // others NaN.
    function satValues(f) {
        var v = satToConfig(f)
        return f.useD ? v : v.map(function(x, k) { return [0, 2, 3].indexOf(k) >= 0 ? x : NaN })
    }

    /*
     * The parameters that the measurement gives, as [name, value, scale, unit, enum], only those that were
     * measured. With the fit also the saturation model, when the firmware has it, and its use for the observer,
     * MTPA and the decoupling in the saturation compensation bits. Its use for the current controller Kp stays as
     * it is. Without the d axis only Lq0, the floor and Iq are fitted, and the others stay as they are.
     */
    function changesFrom(c, f) {
        var list = [["foc_motor_r", c.r, 1e3, "mΩ"], ["foc_current_ki", c.ki, 1, ""]]
        // Beyond this the q axis flux is mostly the magnet flux that the turn sweeps, which can give Lq below Ld
        if (maxMotion() > motionLimit) {
            return list.filter(function(p) { return isFinite(p[1]) })
        }
        list.push(["foc_motor_l", c.l, 1e6, "µH"], ["foc_motor_ld_lq_diff", c.dl, 1e6, "µH"], ["foc_current_kp", c.kp, 1, ""])
        if (f && mMcConf.hasParam("foc_sat_lq0")) {
            var v = satValues(f)
            satParamNames.forEach(function(n, k) {
                list.push([n, v[k], satUnits[k][0], satUnits[k][1]])
            })
            if (mMcConf.isParamBitfield("foc_sat_comp_mode")) {
                list.push(["foc_sat_comp_mode", satBits() | satObserver | satMtpa | satDecoupling, 1, "", true])
            }
        }
        return list.filter(function(p) { return isFinite(p[1]) })
    }

    function changeValue(p, x) {
        if (p[4]) {
            var names = mMcConf.getParamEnumNames(p[0]).filter(function(n, k) { return x & (1 << k) })
            return names.length > 0 ? names.join(", ") : "None"
        }
        // In the model a current of 0 is off, and an inductance of 0 that of the motor inductance
        if (x === 0 && satParamNames.indexOf(p[0]) >= 0 && p[3] !== "%") {
            return p[3] === "A" ? "off" : "motor L"
        }
        return (x * p[2]).toPrecision(4) + (p[3] ? " " + p[3] : "")
    }

    function changesNote() {
        var s = "The motor configuration is written to the controller, as with the write button. The flux linkage " +
                "and the other parameters stay as they are."
        if (fit && !mMcConf.hasParam("foc_sat_lq0")) {
            s += " The firmware does not have this saturation model, so it is left out. It needs a firmware with foc_sat_lq0."
        } else if (fit) {
            s += " The saturation model is used for the observer, MTPA and the current controller decoupling. Its use for " +
                    "the current controller Kp stays as it is."
            if (mMcConf.getParamEnum("foc_mtpa_mode") === 0) {
                s += " MTPA is off, so it does not use the model."
            }
        }
        return s
    }

    // Writes the measured parameters to the motor configuration, and the controller
    function applyConfig(changes) {
        changes.forEach(function(p) {
            if (p[4]) {
                mMcConf.updateParamInt(p[0], p[1], null)
            } else {
                mMcConf.updateParamDouble(p[0], p[1], null)
            }
        })
        mCommands.setMcconf(true)
        showConfig(configParams(), fit)
        fitInfo.text = fitText(fit)
        plot.requestPaint()
        status.text = "Wrote " + changes.length + " parameters to the motor configuration"
    }

    function showConfig(c, f) {
        configRows = []
        configNote = ""
        if (!resMeas && points.length === 0) {
            return
        }
        var fmt = function(x, scale, unit) {
            return isFinite(x) ? (x * scale).toPrecision(4) + (unit ? " " + unit : "") : "–"
        }
        var name = function(p) {
            var n = mMcConf.getLongName(p)
            return n ? n : p
        }
        var rows = [
            [name("foc_motor_r"), fmt(c.r, 1e3, "mΩ"), fmt(mMcConf.getParamDouble("foc_motor_r"), 1e3, "mΩ")],
            [name("foc_motor_l"), fmt(c.l, 1e6, "µH"), fmt(mMcConf.getParamDouble("foc_motor_l"), 1e6, "µH")],
            [name("foc_motor_ld_lq_diff"), fmt(c.dl, 1e6, "µH"), fmt(mMcConf.getParamDouble("foc_motor_ld_lq_diff"), 1e6, "µH")],
            [name("foc_current_kp"), fmt(c.kp, 1, ""), fmt(mMcConf.getParamDouble("foc_current_kp"), 1, "")],
            [name("foc_current_ki"), fmt(c.ki, 1, ""), fmt(mMcConf.getParamDouble("foc_current_ki"), 1, "")],
            [name("foc_motor_flux_linkage"), "needs rotation", fmt(mMcConf.getParamDouble("foc_motor_flux_linkage"), 1e3, "mWb")],
            [name("foc_observer_gain"), "from the flux linkage", fmt(mMcConf.getParamDouble("foc_observer_gain"), 1e-6, "")]
        ]
        if (f && mMcConf.hasParam("foc_sat_lq0")) {
            var v = satValues(f)
            satParamNames.forEach(function(n, k) {
                var u = satUnits[k]
                var show = function(x) { return !isFinite(x) ? "–" : changeValue([n, x, u[0], u[1]], x) }
                rows.push([name(n), show(v[k]), show(mMcConf.getParamDouble(n))])
            })
        }
        configRows = rows

        var notes = []
        if (isFinite(c.lq) || isFinite(c.ld)) {
            notes.push("Inductance at zero current, Lq " + fmt(c.lq, 1e6, "µH") + " and Ld " + fmt(c.ld, 1e6, "µH") +
                       ", from the flux up to " + c.iFit.toFixed(0) + " A." + (isFinite(c.ld) ? "" : " The d axis was not measured."))
        }
        if (resMeas) {
            notes.push("Resistance from the slope of the voltage between " + resMeas.i1.toFixed(1) + " and " + resMeas.i2.toFixed(1) +
                       " A. The voltage over the current at " + resMeas.i2.toFixed(1) + " A, as the motor detection measures it, gives " +
                       fmt(resMeas.r2, 1e3, "mΩ") + ": the rest is " + ((resMeas.r2 - resMeas.r) * resMeas.i2).toFixed(3) +
                       " V that does not grow with the current, from the dead time.")
        } else {
            notes.push("The resistance was not measured, and the map used the configured one.")
        }
        if (isFinite(c.tau)) {
            notes.push("Kp and Ki keep the time constant of the current controller now, " + (c.tau * 1e6).toFixed(0) + " µs.")
        }
        configNote = notes.join(" ")
    }

    function setStatus(str) {
        var s = ""
        var meas = dirs.filter(function(d) { return d && d.target > 0 })
        if (info && meas.length > 0) {
            var reach = meas.map(function(d) { return d.peak / d.target })
            s += "Control loop " + (1e-3 / info.dt).toFixed(1) + " kHz, settling " + (info.settle * 1e3).toFixed(1) + " ms" +
                    ", ramp " + (Math.max.apply(null, meas.map(function(d) { return d.ramp })) * 1e3).toFixed(2) + " ms" +
                    ", peaks " + (Math.min.apply(null, reach) * 100).toFixed(0) + " to " + (Math.max.apply(null, reach) * 100).toFixed(0) + " % of the targets"
            // The rotor turns with the torque during each run. That is corrected for, from how much the two
            // polarities differ on the q axis, but less well the more it turns.
            var motion = maxMotion()
            s += info.locked ? ", the rotor locked" : ", the rotor turned up to " + motion.toFixed(1) + "° electrical"
            if (motion > motionLimit) {
                s += ", which is too far for the correction, so apply leaves out the inductance, Kp and the saturation model" +
                        ", brake the rotor or use shorter ramps or less current"
            } else if (motion > 20) {
                s += ", which is too far for the correction to be accurate, use shorter ramps or less current"
            }
            // A swing turns the axes of the run, which mixes psi-q into psi-d by its angle
            var swing = Math.max.apply(null, meas.map(function(d) { return d.swing }))
            if (isFinite(swing)) {
                s += ", and still swung by up to ±" + swing.toFixed(1) + "° electrical at the end of the alignment"
            }
            if (Math.max.apply(null, meas.map(function(d) { return d.duty })) > 0.97) {
                s += ". The ramps reached the voltage limit, make them longer"
            }
            s += "."
        }
        status.text = str
        statusDetail = s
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

    function plotData(tab) {
        var series = []
        var m = motor()
        var rays = buildRays()
        var ext = extent()
        var jq = dirAt(0), jd = dirAt(90)

        if (tab === 0) {
            var qPts = branch(jq, 1).reverse().concat(branch(jq, 0)).map(function(p) { return [p.iq, p.psiQ] })
            series.push({name: "id = 0 A", color: plotColors[0], line: true, dots: true, pts: qPts})
            idLevels(ext).slice(1).forEach(function(lv) {
                series.push({name: idName(lv.id), color: lv.color, line: true, dot: lv.dot,
                                pts: mapLine(rays, 0, ext.iMax, function(p) { return p[1] }, function(x) { return [lv.id, x] })})
            })
            series.push({name: "Lq·iq (config)", color: textColor, line: true, dash: true, pts: [[-ext.iMax, -m.lq * ext.iMax], [ext.iMax, m.lq * ext.iMax]]})
            return {series: series, xLabel: "iq (A)", yLabel: "ψq (Wb)", fromZero: false,
                note: "Saturation shows as the distance from the dashed line, cross saturation as the distance between the lines"}
        }

        if (tab === 1) {
            var dPts = branch(jd, 0).reverse().concat(branch(jd, 1)).map(function(p) { return [p.id, p.psiD] })
            series.push({name: "iq = 0 A", color: plotColors[0], line: true, dots: true, pts: dPts})
            for (var k = 1; k < levels.length; k++) {
                var iqL = levels[k] * ext.iMax
                series.push({name: "iq = " + iqL.toFixed(0) + " A", color: plotColors[k], line: true,
                                pts: mapLine(rays, -ext.dMax, ext.dMax, function(p) { return p[0] }, function(x) { return [x, iqL] })})
            }
            series.push({name: "Ld·id (config)", color: textColor, line: true, dash: true, pts: [[-ext.dMax, -m.ld * ext.dMax], [ext.dMax, m.ld * ext.dMax]]})
            return {series: series, xLabel: "id (A)", yLabel: "ψd - λ (Wb)", fromZero: false,
                note: "Change of the d axis flux from the magnet flux. Negative id works against the magnets"}
        }

        if (tab === 2) {
            // The lowest currents are left out, as the flux over the current is noisy there
            idLevels(ext).forEach(function(lv) {
                series.push({name: "Lq, " + idName(lv.id), color: lv.color, line: true, dot: lv.dot,
                                pts: mapLine(rays, 0.1 * ext.iMax, ext.iMax, function(p, id, iq) { return p[1] / iq * 1e6 },
                                             function(x) { return [lv.id, x] })})
            })
            var ldNames = ["Ld, negative id", "Ld, positive id"]
            for (var pol = 0; pol < 2; pol++) {
                var b = branch(jd, pol).filter(function(p) { return Math.abs(p.id) > 0.1 * ext.dMax })
                if (b.length > 0) {
                    series.push({name: ldNames[pol], color: plotColors[4 + pol], line: true, dots: true,
                                    pts: b.map(function(p) { return [Math.abs(p.id), p.psiD / p.id * 1e6] })})
                }
            }
            series.push({name: "Lq (config)", color: plotColors[0], line: true, dash: true, pts: [[0, m.lq * 1e6], [ext.iMax, m.lq * 1e6]]})
            series.push({name: "Ld (config)", color: plotColors[4], line: true, dash: true, pts: [[0, m.ld * 1e6], [ext.iMax, m.ld * 1e6]]})
            return {series: series, xLabel: "Current (A)", yLabel: "Flux / current (µH)", fromZero: true,
                note: "The apparent inductances, ψq / iq against iq and ψd change / id on the d axis"}
        }

        var note = ""
        if (tab === 3) {
            var meas = [], lim = [], form = [], bandLo = [], bandHi = [], worst = null, beyond = NaN
            var mtpaRays = buildRays(mtpaMinRuns)
            for (var n = 1; n <= 20; n++) {
                var i = ext.iMax * n / 20
                var best = bestAngle(mtpaRays, m, i)
                if (isFinite(best.angle)) {
                    (best.limited ? lim : meas).push([i, best.angle])
                    if (!best.limited) {
                        var band = angleBand(mtpaRays, m, i, best, 0.003)
                        bandLo.push([i, band[0]])
                        bandHi.unshift([i, band[1]])
                    }
                    // The torque that the firmware angle loses, at the currents where the maximum is within the map
                    var tFw = best.limited ? NaN : torqueAt(mtpaRays, m, i, formulaAngle(i))
                    if (!best.limited && !isFinite(tFw)) {
                        beyond = isFinite(beyond) ? beyond : i
                    } else if (isFinite(tFw) && (!worst || 1 - tFw / best.torque > worst.loss)) {
                        worst = {i: i, loss: 1 - tFw / best.torque}
                    }
                }
                form.push([i, formulaAngle(i)])
            }
            if (worst) {
                note = "The firmware angle gives up to " + (worst.loss * 100).toFixed(1) + " % less torque, at " + worst.i.toFixed(0) + " A"
            }
            if (isFinite(beyond)) {
                note += (worst ? ". " : "") + "From " + beyond.toFixed(0) + " A it needs more d axis current than was measured"
            }
            note += (note ? ". " : "") + "Bins with fewer than " + mtpaMinRuns + " runs are left out"

            series.push({name: "Within 0.3 % of best", color: plotColors[0], fill: true, pts: bandLo.concat(bandHi)})
            series.push({name: "From the map", color: plotColors[0], line: true, dots: true, pts: meas})
            series.push({name: "At the edge of the map", color: plotColors[3], dots: true, pts: lim})
            series.push({name: "Firmware MTPA", color: plotColors[2], line: true, dash: true, pts: form})
            if (fit) {
                var mod = []
                for (n = 1; n <= 20; n++) {
                    mod.push([ext.iMax * n / 20, modelMtpaAngle(fit, m, ext.iMax * n / 20)])
                }
                series.push({name: "Fitted model", color: plotColors[4], line: true, pts: mod})
            }
            return {series: series, xLabel: "Current (A)", yLabel: "MTPA angle (°)", fromZero: true, note: note}
        }

        if (tab === 4) {
            var lossRays = buildRays(mtpaMinRuns)
            var bests = []
            for (n = 1; n <= 20; n++) {
                i = ext.iMax * n / 20
                bests.push({i: i, best: bestAngle(lossRays, m, i)})
            }
            var sources = [{name: "Firmware MTPA", color: plotColors[2], angle: formulaAngle}]
            if (fit) {
                sources.push({name: "Fitted model", color: plotColors[4], angle: function(i) { return modelMtpaAngle(fit, m, i) }})
            }
            bests = bests.filter(function(b) { return isFinite(b.best.angle) && !b.best.limited })
            // For the same torque the best angle needs less current, from the slope of its torque with the current.
            // That is taken from a cubic through zero fitted to the best torque, as from one current to the next it
            // follows the noise of the bins of the map, which moved the copper loss by a third.
            var ct = bests.length >= 3 ? wls(bests.map(function(b) {
                var u = b.i / ext.iMax
                return {x: [u, u * u, u * u * u], y: b.best.torque, w: 1}
            })) : null
            var notes = []
            sources.forEach(function(src) {
                var torque = [], copper = [], worst = null
                bests.forEach(function(b) {
                    var t = torqueAt(lossRays, m, b.i, src.angle(b.i))
                    var u = b.i / ext.iMax
                    var slope = ct ? (ct[0] + 2 * ct[1] * u + 3 * ct[2] * u * u) / ext.iMax : NaN
                    if (isFinite(t) && slope > 0) {
                        var lost = Math.max(0, 1 - t / b.best.torque)
                        // The copper loss grows with the square of the current
                        var more = Math.pow(b.i / (b.i - lost * b.best.torque / slope), 2) - 1
                        torque.push([b.i, lost * 100])
                        copper.push([b.i, more * 100])
                        if (!worst || lost > worst.torque) {
                            worst = {i: b.i, torque: lost, copper: more}
                        }
                    }
                })
                series.push({name: src.name, color: src.color, line: true, dots: true, pts: torque})
                series.push({color: src.color, line: true, dash: true, pts: copper})
                if (worst) {
                    notes.push(notes.length === 0 ?
                                   src.name + " up to " + (worst.torque * 100).toFixed(1) + " % less torque or " +
                                   (worst.copper * 100).toFixed(1) + " % more copper loss, at " + worst.i.toFixed(0) + " A" :
                                   src.name + " " + (worst.torque * 100).toFixed(1) + " % and " + (worst.copper * 100).toFixed(1) +
                                   " %, at " + worst.i.toFixed(0) + " A")
                }
            })
            series.push({name: "Less torque", color: textColor, line: true, pts: []})
            series.push({name: "More copper loss", color: textColor, line: true, dash: true, pts: []})
            return {series: series, xLabel: "Current (A)", yLabel: "Loss against the best angle of the map (%)", fromZero: true,
                note: notes.join(". ")}
        }

        if (tab === 7) {
            if (fit) {
                // The model is drawn dashed in the colour of the map line, over the currents the map covers
                var lvs = fit.useD ? idLevels(ext) : idLevels(ext).slice(0, 1)
                lvs.forEach(function(lv) {
                    var mapPts = mapLine(rays, 0.1 * ext.iMax, ext.iMax, function(p, id, iq) { return p[1] / iq * 1e6 },
                                         function(x) { return [lv.id, x] })
                    series.push({name: "Lq, " + idName(lv.id), color: lv.color, line: true, dot: lv.dot, pts: mapPts})
                    series.push({color: lv.color, line: true, dash: true,
                                    pts: mapPts.map(function(q) { return [q[0], lqAt(fit, lv.id, q[0]) * 1e6] })})
                })
                var names = ["Ld, negative id", "Ld, positive id"]
                for (var pl = 0; pl < 2; pl++) {
                    var bd = branch(jd, pl).filter(function(p) { return Math.abs(p.id) > 0.1 * ext.dMax })
                    if (bd.length > 0) {
                        series.push({name: names[pl], color: plotColors[4 + pl], dots: true,
                                        pts: bd.map(function(p) { return [Math.abs(p.id), p.psiD / p.id * 1e6] })})
                        series.push({color: plotColors[4 + pl], line: true, dash: true,
                                        pts: bd.map(function(p) { return [Math.abs(p.id), ldAt(fit, p.id) * 1e6] })})
                    }
                }
                series.push({name: "Model", color: textColor, line: true, dash: true, pts: []})
            }
            return {series: series, xLabel: "Current (A)", yLabel: "Flux / current (µH)", fromZero: true,
                note: fit ? "The apparent inductances of the map and of the fitted model" : ""}
        }

        if (tab === 8) {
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
                var sched = gainSched()
                var bw = bandwidthRange(path, m.lq, m.ld, sched, configModel(satKp))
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
        var need = [], fw = [], mod2 = [], errNo = [], errWith = [], errMax = 0, errAt = 0, errMod = 0
        // Without the model from the inductances at zero current, which apply writes, so that only the model differs
        var l0 = fit ? {l: (fit.lqRef + fit.ldRef) / 2, dl: fit.lqRef - fit.ldRef} : m
        var angleErr = function(p, l, id, iq) {
            return Math.atan2(p[1] - l * iq, m.lambda + p[0] - l * id) * 180 / Math.PI
        }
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
            errNo.push([i, angleErr(p, angleL(l0.l, l0.dl, id, iq), id, iq)])
            if (fit) {
                var lMod = lqAt(fit, id, iq)
                mod2.push([i, lMod * 1e6])
                errWith.push([i, angleErr(p, lMod, id, iq)])
                errMod = Math.max(errMod, Math.abs(errWith[errWith.length - 1][1]))
            }
            var err = Math.abs(angleErr(p, lFw, id, iq))
            if (err > errMax) {
                errMax = err
                errAt = i
            }
        }
        if (tab === 6) {
            var largest = function(pts) { return Math.max.apply(null, pts.map(function(q) { return Math.abs(q[1]) })) }
            series.push({name: "Without the model", color: plotColors[2], line: true, dots: true, pts: errNo})
            if (fit) {
                series.push({name: "With the model", color: plotColors[4], line: true, dots: true, pts: errWith})
            }
            if (errNo.length > 0) {
                note = "Largest angle error without the model " + largest(errNo).toFixed(1) + "°" +
                        (fit ? ", with the model " + largest(errWith).toFixed(1) + "°" : "")
            }
            return {series: series, xLabel: "Current on the firmware MTPA path (A)", yLabel: "Observer angle error (°)",
                fromZero: true, note: note}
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

    function drawPlot(ctx, w, h, series, xLabel, yLabel, fromZero) {
        var x0 = Infinity, x1 = -Infinity, y0 = Infinity, y1 = -Infinity
        series.forEach(function(s) {
            (s.pts || []).forEach(function(p) {
                if (isFinite(p[0]) && isFinite(p[1])) {
                    x0 = Math.min(x0, p[0]); x1 = Math.max(x1, p[0])
                    y0 = Math.min(y0, p[1]); y1 = Math.max(y1, p[1])
                }
            })
        })

        ctx.fillStyle = muted
        ctx.font = "12px sans-serif"

        if (!isFinite(x0)) {
            ctx.textAlign = "center"
            ctx.fillText(running ? qsTr("Waiting for data") : qsTr("Start a measurement to see the map"), w / 2, h / 2)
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

        var l = 75, r = 10, t = 10, b = 40
        var px = function(x) { return l + (x - x0) / (x1 - x0) * (w - l - r) }
        var py = function(y) { return h - b - (y - y0) / (y1 - y0) * (h - t - b) }

        // Grid and tick labels
        ctx.lineWidth = 1
        ctx.strokeStyle = Utility.getAppHexColor("line")
        ctx.beginPath()
        for (var x = x0; x <= x1 + xs / 2; x += xs) { ctx.moveTo(px(x), t); ctx.lineTo(px(x), h - b) }
        for (var y = y0; y <= y1 + ys / 2; y += ys) { ctx.moveTo(l, py(y)); ctx.lineTo(w - r, py(y)) }
        ctx.stroke()
        // The steps add up to a little below zero, which would show as -0
        var tick = function(v, s) { return (Math.abs(v) < s / 2 ? 0 : v).toFixed(Math.max(0, -Math.floor(Math.log(s) / Math.LN10))) }
        ctx.textAlign = "center"
        for (x = x0; x <= x1 + xs / 2; x += xs) { ctx.fillText(tick(x, xs), px(x), h - b + 15) }
        ctx.fillText(xLabel, l + (w - l - r) / 2, h - b + 32)
        ctx.textAlign = "right"
        for (y = y0; y <= y1 + ys / 2; y += ys) { ctx.fillText(tick(y, ys), l - 5, py(y) + 4) }
        ctx.textAlign = "left"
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
            ctx.setLineDash(s.dot ? [2, 3] : (s.dash ? [6, 4] : []))
            var pts = s.pts.filter(function(p) { return isFinite(p[0]) && isFinite(p[1]) })
            if ((s.line || s.fill) && pts.length > 1) {
                ctx.beginPath()
                ctx.moveTo(px(pts[0][0]), py(pts[0][1]))
                for (var i = 1; i < pts.length; i++) {
                    ctx.lineTo(px(pts[i][0]), py(pts[i][1]))
                }
                if (s.fill) {
                    ctx.globalAlpha = 0.25
                    ctx.fill()
                    ctx.globalAlpha = 1
                } else {
                    ctx.stroke()
                }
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
        ctx.fillStyle = card
        ctx.strokeStyle = cardEdge
        ctx.lineWidth = 1
        ctx.fillRect(w - r - 198, t + 2, 196, named.length * 16 + 6)
        ctx.strokeRect(w - r - 197.5, t + 2.5, 195, named.length * 16 + 5)
        ctx.lineWidth = 2
        var ly = t + 14
        series.forEach(function(s) {
            if (s.name) {
                // A sample of the line in its dash, or a dot for points without a line. The dash scales with the
                // line width, so the sample is long enough for two dashes.
                ctx.strokeStyle = s.color
                ctx.fillStyle = s.color
                ctx.beginPath()
                if (s.line) {
                    ctx.setLineDash(s.dot ? [2, 3] : (s.dash ? [6, 4] : []))
                    ctx.moveTo(w - r - 190, ly - 4)
                    ctx.lineTo(w - r - 158, ly - 4)
                    ctx.stroke()
                } else if (s.fill) {
                    ctx.globalAlpha = 0.25
                    ctx.fillRect(w - r - 190, ly - 9, 32, 10)
                    ctx.globalAlpha = 1
                } else {
                    ctx.arc(w - r - 174, ly - 4, 3, 0, 2 * Math.PI)
                    ctx.fill()
                }
                ctx.fillStyle = ink
                ctx.fillText(s.name, w - r - 152, ly)
                ly += 16
            }
        })
        ctx.setLineDash([])
    }

    function csv() {
        var res = "angle,polarity,bin,id,iq,psi_d,psi_q,runs,raw_psi_d,raw_psi_q\n"
        points.forEach(function(p) {
            res += [dirs[p.dir] ? dirs[p.dir].angle : "", p.pol === 0 ? "pos" : "neg", p.bin, p.id, p.iq, p.psiD, p.psiQ, p.n,
                    p.rawD, p.rawQ].join(",") + "\n"
        })

        res += "\nangle,target,peak,ramp,drift_par,drift_perp,duty,motion,swing\n"
        dirs.forEach(function(d) {
            if (d) {
                res += [d.angle, d.target, d.peak, d.ramp, d.driftPar, d.driftPerp, d.duty, d.motion, d.swing].join(",") + "\n"
            }
        })

        if (info) {
            res += "\ndt," + info.dt + "\nsettle," + info.settle + "\nk_motion," + info.kMotion + "\norder," + ["negative first", "alternating", "positive first"][info.order + 1] + "\nlocked," + (info.locked ? 1 : 0) + "\n"
        }

        // The parameters of the motor configuration, empty where not measured
        var c = configParams()
        var num = function(x) { return isFinite(x) ? x : "" }
        res += "\nfoc_motor_r," + num(c.r) + "\nfoc_motor_l," + num(c.l) + "\nfoc_motor_ld_lq_diff," + num(c.dl) +
                "\nfoc_current_kp," + num(c.kp) + "\nfoc_current_ki," + num(c.ki) + "\nlq_zero_current," + num(c.lq) +
                "\nld_zero_current," + num(c.ld) + "\n"
        if (resMeas) {
            res += "res_i1," + resMeas.i1 + "\nres_r1," + resMeas.r1 + "\nres_i2," + resMeas.i2 + "\nres_r2," + resMeas.r2 + "\n"
        }

        // The fitted model as the configuration holds it, with the saturation currents in A and 0 when off
        if (fit) {
            var v = satToConfig(fit)
            res += "\n" + satParamNames.map(function(n, k) { return n + "," + v[k] }).join("\n") + "\nerr_psi_q," + fit.errQ +
                    "\nerr_psi_d," + fit.errD + "\nmtpa_loss," + fit.loss + "\nobserver_err_deg," + fit.err + "\n"
        }

        // psi_par without the drift line or the motion correction, and psi_motion what the correction takes
        // out of the q axis flux at that sample before the drift line
        if (trace.length > 0) {
            var k = info ? info.kMotion : 0
            res += "\nt,ref,i_par,i_perp,psi_par,disp,psi_motion\n"
            trace.forEach(function(p) {
                res += [p.t, p.ref, p.iPar, p.iPerp, p.psiPar, p.disp, k * p.disp].join(",") + "\n"
            })
        }

        // The difference of psi_d on the q axis between the polarities in each repeat, in columns by the current
        // of the bins, empty where a polarity has no data
        if (reps.length > 0) {
            var j0 = dirAt(0)
            var cols = []
            for (var bin = 0; bin < 16; bin++) {
                var l = points.filter(function(p) { return p.dir === j0 && p.bin === bin })
                cols.push(l.length ? "i_" + Math.round(l.reduce(function(s, p) { return s + Math.abs(p.iq) }, 0) / l.length) : "bin_" + bin)
            }
            res += "\nrepeat,position,order,side," + cols.join(",") + "\n"
            reps.forEach(function(r, n) {
                res += [n, r.pos, r.order, r.side].concat(r.psiD.map(num)).join(",") + "\n"
            })
        }

        // The map on a grid, with psi_d the change from the magnet flux, empty outside of the measured range
        var rays = buildRays()
        var ext = extent()
        res += "\nid,iq,psi_d,psi_q\n"
        for (var a = -10; a <= 10; a++) {
            for (var b = 0; b <= 10; b++) {
                var id = ext.dMax * a / 10, iq = ext.iMax * b / 10
                var p = mapAt(rays, id, iq)
                res += [id, iq, p ? p[0] : "", p ? p[1] : ""].join(",") + "\n"
            }
        }
        return res
    }

    property var errors: ({"-1": "Stopped", "-2": "Stopped by a fault", "-3": "A run took longer than it may",
                           "-4": "The firmware has no raw drive of the bridge for packages",
                           "-5": "The voltage is too low for the resistance at this current, or the align current too low for it",
                           "-6": "The resistance measurement failed, by a fault or as the voltage did not grow with the current",
                           "-7": "Timed out waiting for the rotor to be locked",
                           "-8": "A current or the input voltage went out of its limits, or the current limits are too low",
                           "-9": "The motor must be off and at rest, and the other motor of a dual controller off as well",
                           "-10": "An interrupt of the motor came late",
                           "-11": "The current did not follow the ramps, or the motor configuration does not allow the drive. It needs FOC with V0 sampling and a detected motor"})

    // The limit or the check of the motor at rest that stopped the run, from the values after the state, see WHY_
    // in raw_drive.h
    function whyText(v) {
        var a = (v[2] || 0).toFixed(1), b = (v[3] || 0).toFixed(1)
        return [
            "",
            ". The firmware stopped the drive at " + a + " V. The sum of the phase currents before reached " + b +
                " A, with an RMS of " + (v[4] || 0).toFixed(1) + " A. It stops at its input voltage limits, when the motor current" +
                " limits went below those in the configuration, or when the phase currents did not add up to zero",
            "",
            ". The current reached " + a + " A, where the run allows " + b + " A",
            "", "",
            ". The firmware refused a voltage of " + a + " V, where it takes up to " + b + " V",
            "",
            ". The firmware did not start the drive, at " + a + " ERPM. It starts below 10 ERPM, with the motor off and no input holding it",
            ". The firmware did not switch on the bridge, at " + a + " ERPM, as the phase currents read above its idle limit",
            ". The rotor did not come to rest within 0.75 s after a run: " + a + " ERPM at the end, up to " + b + " ERPM"
        ][v[0] === -8 || v[0] === -9 ? v[1] : 0] || ""
    }

    // The result item being fetched, see send-item in the script
    property int fetchItem: -1
    property int fetchTotal: 0

    Timer {
        id: fetchTimer
        // Asks again when the answer was lost
        interval: 500
        repeat: true
        onTriggered: sendCode("(send-item " + fetchItem + ")")
    }

    function fetch(k) {
        setStatus("Fetching the results, " + Math.floor(100 * k / fetchTotal) + " %")
        fetchItem = k
        sendCode("(send-item " + k + ")")
        fetchTimer.restart()
    }

    function finish() {
        fetchTimer.stop()
        fetchItem = -1
        running = false
        waitLock = false
        if (!failed) {
            setStatus("Done, " + points.length + " points")
        }
        startFit()
    }

    // The table, the plots and what the fit does with the motor configuration. The fit itself runs again with Fit
    // again, as it takes a while.
    function updateFromConfig() {
        fit = fitBase ? fitStats(fitBase) : null
        fitInfo.text = fitText(fit)
        var cp = configParams()
        showConfig(cp, fit)
        configChanges = changesFrom(cp, fit)
        plot.requestPaint()
    }

    // A motor configuration read from the controller, with Reload or by VESC Tool
    Connections {
        target: mMcConf

        function onUpdated() {
            if (running) {
                return
            }
            status.text = "Read the motor configuration"
            if (points.length > 0) {
                updateFromConfig()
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

            // Result items start with their index, and one that was asked for again can come twice
            var item = ["pt ", "dir ", "info ", "tr ", "rep ", "end "].some(function(t) { return str.startsWith(t) })
            if (item) {
                if (v[0] !== fetchItem) {
                    return
                }
                v = v.slice(1)
            }

            if (str.startsWith("pt ")) {
                if (v.length > 3) {
                    points = points.filter(function(p) { return p.dir !== v[0] || p.pol !== v[1] || p.bin !== v[2] })
                            .concat([{dir: v[0], pol: v[1], bin: v[2], id: v[3], iq: v[4], psiD: v[5], psiQ: v[6], n: v[7], rawD: v[8], rawQ: v[9]}])
                }
            } else if (str.startsWith("dir ")) {
                var d = dirs.slice()
                d[v[0]] = {angle: v[1], target: v[2], peak: v[3], ramp: v[4], driftPar: v[5], driftPerp: v[6], duty: v[7], motion: v[8],
                    swing: v[9]}
                dirs = d
            } else if (str.startsWith("res ")) {
                resMeas = {r: v[0], i1: v[1], r1: v[2], i2: v[3], r2: v[4]}
                setStatus("Resistance " + (v[0] * 1e3).toPrecision(4) + " mΩ")
            } else if (str.startsWith("tr ")) {
                trace = trace.concat([{t: v[0], ref: v[1], iPar: v[2], iPerp: v[3], psiPar: v[4], disp: v[5]}])
            } else if (str.startsWith("rep ")) {
                reps = reps.concat([{pos: v[0], order: v[1], side: v[2], psiD: v.slice(3)}])
            } else if (str.startsWith("info ")) {
                info = {dt: v[0], settle: v[1], nDirs: v[2], kMotion: v[3], order: v[5], locked: v[7] > 0}
            } else if (str === "lock") {
                waitLock = true
                setStatus("The rotor is aligned and held by the align current. Lock it and press Continue within 60 seconds")
            } else if (str.startsWith("run ")) {
                waitLock = false
                setStatus("Run " + Math.min(v[0] + 1, v[1]) + " of " + v[1])
            } else if (str.startsWith("err ")) {
                setStatus((errors[v[0].toString()] || ("Error " + v[0])) + whyText(v))
                failed = true
            } else if (str.startsWith("results ")) {
                // stopRetry runs from Stop until the run ends, and then the results are not fetched
                if (stopRetry.running) {
                    finish()
                } else {
                    fetchTotal = v[0]
                    fetch(0)
                }
            } else if (str === "done") {
                finish()
            }

            if (item) {
                if (str.startsWith("end ")) {
                    finish()
                } else {
                    fetch(fetchItem + 1)
                }
            }
        }
    }
}
