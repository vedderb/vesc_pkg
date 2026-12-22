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
                    visible: statusDetail !== "" || fitInfo.text !== "" || configRows.length > 0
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
    // The floor of Lq as a part of Lq0, see lqAt. A proposed parameter that the firmware does not have yet.
    property string floorParam: "foc_sat_lq_floor"
    // The steps that the fit searches the floor in, the smallest floor that it keeps, and the share of the flux
    // residuals without a floor that the ones with it have to stay below, see fitModelWith
    property real floorStep: 0.05
    property real floorMin: 0.05
    property real floorGain: 0.9

    function satBits() {
        return mMcConf.hasParam("foc_sat_iq") && mMcConf.isParamBitfield("foc_sat_comp_mode") ?
                    mMcConf.getParamInt("foc_sat_comp_mode") : 0
    }

    // The saturation model in the configuration as the fit holds it, when the firmware uses it for bit, or null
    function configModel(bit) {
        if (!(satBits() & bit)) {
            return null
        }
        var m = motor()
        var inv = function(x) { return Math.abs(x) > 0.01 ? 1 / x : 0 }
        var ixx = mMcConf.hasParam("foc_sat_ixx") ? inv(mMcConf.getParamDouble("foc_sat_ixx")) : 0
        return {lq0: m.lq, ld0: m.ld, iqInv: inv(mMcConf.getParamDouble("foc_sat_iq")),
                idInv: inv(mMcConf.getParamDouble("foc_sat_id")), ixInv: inv(mMcConf.getParamDouble("foc_sat_ix")),
                ixxInv2: ixx * ixx,
                ik: mMcConf.hasParam("foc_sat_ik") ? Math.max(mMcConf.getParamDouble("foc_sat_ik"), 0) : 0,
                floor: mMcConf.hasParam(floorParam) ? Math.min(Math.max(mMcConf.getParamDouble(floorParam), 0), 0.95) : 0}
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
     * top of the map by 3 degrees.
     */
    function buildRays(minRuns) {
        var nMin = Math.min(minRuns || 1, points.reduce(function(s, p) { return Math.max(s, p.n) }, 1))
        var byAngle = {}
        points.forEach(function(p) {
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

    /*
     * The saturation model with four currents and a knee, for the firmware: 1 / Lq grows linearly with id and
     * with id^2, as on motors where id of either sign saturates the iron of the q axis, and with |iq| above the
     * knee current Ik, below which Lq stays nearly flat, 1 / Ld grows linearly with id, and the drop of the d
     * axis flux with iq follows from the change of the cross terms of Lq with id, as the flux is reciprocal:
     * d psi-d / d iq = d psi-q / d id. With the id^2 term that makes Ld fall with iq. The exact integral of
     * that has a log, and the mean of psi-q^2 and psi-q * Lq0 * iq is within 4 % of it until Lq has halved.
     *
     * With a floor only the iron part of Lq saturates: Lq0 less the leakage Ll = floor * Lq0, which stays.
     * All of the above holds for the iron part, so that Lq and the incremental Lq fall towards Ll instead of
     * zero, as they do when the iron is saturated through. Without the floor the incremental Lq falls towards
     * zero at currents above the measured ones.
     *
     * f holds Lq0, Ld0, Ik, the floor and the inverses of the currents, which are 0 when off. The
     * denominators are limited, as beyond the measured currents they can reach zero.
     */
    function lqAt(f, id, iq) {
        var ll = leakage(f)
        return ll + (f.lq0 - ll) / Math.max(1 + kneeCurrent(f.ik, iq) * f.iqInv + id * (f.ixInv + id * f.ixxInv2), 0.5)
    }

    // The part of Lq that does not saturate, Ll
    function leakage(f) {
        return f.floor > 0 ? f.floor * f.lq0 : 0
    }

    // sqrt(iq^2 + Ik^2) - Ik, which is |iq| without the knee, and grows with iq^2 / (2 Ik) below it
    function kneeCurrent(ik, iq) {
        return ik > 0 ? Math.sqrt(iq * iq + ik * ik) - ik : Math.abs(iq)
    }

    function ldAt(f, id) {
        return f.ld0 / Math.max(1 + id * f.idInv, 0.5)
    }

    // The drop of psi-d with iq, from the iron part of psi-q, as only that changes with id, and the change of the
    // cross terms of Lq with id
    function crossD(f, psiQ, iq, id) {
        var ll = leakage(f), lf0 = f.lq0 - ll, psiF = psiQ - ll * iq
        return -psiF * (psiF + lf0 * iq) * (f.ixInv + 2 * id * f.ixxInv2) / (4 * lf0)
    }

    // [psi-d, psi-q] of the model, with psi-d the change from the magnet flux
    function modelAt(f, id, iq) {
        var psiQ = lqAt(f, id, iq) * iq
        return [ldAt(f, id) * id + crossD(f, psiQ, iq, id), psiQ]
    }

    /*
     * The incremental inductances of the model at id and iq, the change of the flux with the current, as the
     * firmware computes them, see foc_sat_update. The current controllers and HFI see these. They fall faster
     * with saturation than the apparent ones. Where a denominator is limited the inductance is constant.
     * ldq is d psi-q / d id, which by reciprocity is about d psi-d / d iq. lf is the iron part of Lq, which
     * is all of it without a floor.
     */
    function incModelAt(f, id, iq) {
        var ik = f.ik > 0 ? f.ik : 0
        var ll = leakage(f), lf0 = f.lq0 - ll
        var u = kneeCurrent(ik, iq) + ik
        // The id terms of dq are id * xId, and their change with id is cross
        var xId = f.ixInv + id * f.ixxInv2, cross = xId + id * f.ixxInv2
        var dq = 1 + (u - ik) * f.iqInv + id * xId
        var dd = 1 + id * f.idInv
        var lf = lf0 / Math.max(dq, 0.5), ld = f.ld0 / Math.max(dd, 0.5)
        var qLin = dq > 0.5
        var knee = ik > 0 ? ik * (u - ik) * f.iqInv / u : 0
        var dlq = qLin ? -lf * cross / dq : 0
        var psiF = lf * iq
        return {lqq: ll + (qLin ? lf * (1 + id * xId - knee) / dq : lf), ldq: iq * dlq,
                ldd: (dd > 0.5 ? ld / dd : ld) - iq * iq * (2 * lf + lf0) * cross / (4 * lf0) * dlq -
                     2 * f.ixxInv2 * psiF * (psiF + lf0 * iq) / (4 * lf0)}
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
     * Fits the model to the measured points, the negative polarity mirrored to positive iq. Lq0 and Ld0 are
     * held at those that the firmware takes from the motor inductance and its difference: the ones at zero
     * current, which apply writes, or the configured ones when they were not measured. Then Lq0 / Lq - 1 is
     * linear in 1 / Iq, 1 / Ix and 1 / Ixx^2, and on the d axis, with the cross terms from those, Ld0 / Ld - 1
     * in 1 / Id. The weights turn the residuals into residuals of the flux. The lowest currents are left out,
     * as the flux over the current is noisy there. Ix is also fitted to the drop of the d axis flux alone, with
     * Ixx of the fit, which by reciprocity should agree.
     *
     * The fit is the one that the firmware can use. When the firmware has the saturation model but not its
     * floor, the fit with the floor is in floorFit as well, or null when the floor does not fit clearly better,
     * to show what the floor would give.
     */
    function fitModel() {
        var withFloor = mMcConf.hasParam(floorParam) || !mMcConf.hasParam("foc_sat_iq")
        var f = fitModelWith(withFloor)
        if (f && !withFloor) {
            var g = fitModelWith(true)
            f.floorFit = g && g.floor > 0 ? g : null
        }
        return f
    }

    // The fit, with a floor of Lq when withFloor is true, see fitModel
    function fitModelWith(withFloor) {
        var ext = extent()
        var m = motor()
        var s = ext.iMax
        if (!(s > 0)) {
            return null
        }

        // The cross current puts the points of the q axis on either side of id = 0, and they count as id <= 0
        var pts = points.filter(function(p) { return dirs[p.dir] && Math.sqrt(p.id * p.id + p.iq * p.iq) > 0.1 * s })
            .map(function(p) {
                var sgn = p.iq < 0 ? -1 : 1
                return {id: p.id, iq: sgn * p.iq, psiD: p.psiD, psiQ: sgn * p.psiQ, negD: p.id <= 0 || dirs[p.dir].angle === 0}
            })
        var useD = ext.dMax > 0.05 * s

        var c = configParams()
        var measured = isFinite(c.l) && isFinite(c.dl)
        var f = {lq0: measured ? c.lq : m.lq, ld0: measured ? c.ld : m.ld, l0Measured: measured,
                 iqInv: 0, idInv: 0, ixInv: 0, ixxInv2: 0, ik: 0, floor: 0, ixInvD: NaN, useD: useD}
        if (!(f.lq0 > 0) || !(f.ld0 > 0)) {
            return null
        }

        // For a knee current Ik and a floor, the iron part of Lq0 over that of Lq, (Lq0 - Ll) / (Lq - Ll) - 1, is
        // linear in 1 / Iq, 1 / Ix and 1 / Ixx^2. Ik is searched for, up to 1.5 times the largest current, with that fit for
        // each. It stays below Iq, so that the iron part of psi-q grows with iq at all currents, and without a
        // floor below 0.9 Iq, so that d psi-q / d iq stays clear of zero at high current. With Ik = Iq the iron
        // flux levels off to a constant, as in iron that saturates through. A firmware with the saturation model
        // but without the knee gets none. The weights turn the residuals into residuals of the flux, so that the
        // costs compare between floors and with those of psi-d below.
        var qPts = pts.filter(function(p) { return p.iq > 0.1 * s && p.psiQ > 0 })
        if (qPts.length < 3) {
            return null
        }
        // The id^2 term only when the firmware has it. The configuration holds it with Lq falling with id^2, so
        // where it would rise it is left out.
        var withIxx = useD && (mMcConf.hasParam("foc_sat_ixx") || !mMcConf.hasParam("foc_sat_iq"))
        var cols = useD ? (withIxx ? 3 : 2) : 1
        // The cross terms also set the drop of psi-d with iq, psi-d - Ld * id = -U * (1 / Ix + 2 * id / Ixx^2), so
        // they are fitted to that as well, at id <= 0 where Id is fitted. psi-q alone leaves them far from psi-d
        // where its change with id is small or noisy.
        var dPts = useD ? pts.filter(function(p) { return p.negD && p.iq > 0.1 * s }) : []
        var fitQ = function(ik, floor) {
            var ll = floor * f.lq0, lf0 = f.lq0 - ll
            var rows = qPts.map(function(p) {
                var g = kneeCurrent(ik, p.iq)
                var psiF = p.psiQ - ll * p.iq
                var u = p.id / s
                return {x: [g / s, u, u * u].slice(0, cols), y: lf0 * p.iq / psiF - 1, w: Math.pow(psiF * psiF / (lf0 * p.iq), 2)}
            })
            dPts.forEach(function(p) {
                var psiF = p.psiQ - ll * p.iq
                var u = psiF * (psiF + lf0 * p.iq) / (4 * lf0 * s)
                rows.push({x: [0, -u, -2 * p.id / s * u].slice(0, cols), y: p.psiD - ldAt(f, p.id) * p.id, w: 1})
            })
            var cq = wls(rows)
            if (cq && cols > 2 && cq[2] < 0) {
                rows.forEach(function(r) { r.x.pop() })
                cq = wls(rows)
            }
            if (!cq || ik * cq[0] / s >= (floor > 0 ? 1 : 0.9)) {
                return null
            }
            var cost = 0
            rows.forEach(function(r) {
                var e = r.y
                r.x.forEach(function(x, j) { e -= x * cq[j] })
                cost += r.w * e * e
            })
            return {cost: cost, ik: ik, floor: floor, iqInv: cq[0] / s, ixInv: useD ? cq[1] / s : 0,
                ixxInv2: cq.length > 2 ? cq[2] / (s * s) : 0}
        }
        var withKnee = mMcConf.hasParam("foc_sat_ik") || !mMcConf.hasParam("foc_sat_iq")
        // Ik in steps of 1 % of the largest current and then of 0.1 %, or when coarse in steps of 5 % and then 1 %
        var fitKnee = function(floor, coarse) {
            var best = fitQ(0, floor)
            if (withKnee) {
                var better = function(r) {
                    if (r && (!best || r.cost < best.cost)) {
                        best = r
                    }
                }
                var step = coarse ? 0.05 : 0.01
                for (var k = 1; k * step <= 1.5 + 1e-9; k++) {
                    better(fitQ(step * s * k, floor))
                }
                if (best && best.ik > 0) {
                    var ik0 = best.ik
                    var fine = coarse ? 0.01 * s : 0.001 * s
                    var nFine = coarse ? 4 : 9
                    for (k = -nFine; k <= nFine; k++) {
                        better(fitQ(ik0 + fine * k, floor))
                    }
                }
            }
            return best
        }
        // The fit to psi-d needs Ld, so with the d axis it runs again with Id from the first
        for (var pass = 0; pass < (useD ? 2 : 1); pass++) {
            var best = fitKnee(0, false)

            // The floor is searched for in steps of floorStep and then of a fifth of that, below the lowest Lq of the
            // points, as their iron part has to stay, with the coarse knee search and then the fine one at the best.
            // It is kept when it is at least floorMin and lowers the flux residuals by floorGain, as a floor fits
            // anything a little better: some of the noise and of the error of Lq0, or a shape that is not the one
            // of the model. A smaller floor changes little.
            if (withFloor && best && best.iqInv > 0) {
                var floorMax = 0.9
                qPts.forEach(function(p) { floorMax = Math.min(floorMax, 0.95 * p.psiQ / (p.iq * f.lq0)) })
                var top = null
                var higher = function(r) {
                    if (r && r.iqInv > 0 && (!top || r.cost < top.cost)) {
                        top = r
                    }
                }
                for (var fl = floorStep; fl < floorMax; fl += floorStep) {
                    higher(fitKnee(fl, true))
                }
                if (top) {
                    var fl0 = top.floor
                    for (var j = -4; j <= 4; j++) {
                        var x = fl0 + 0.2 * floorStep * j
                        if (j !== 0 && x > 0 && x < floorMax) {
                            higher(fitKnee(x, true))
                        }
                    }
                    top = fitKnee(top.floor, false)
                }
                if (top && top.iqInv > 0 && top.floor >= floorMin && top.cost < floorGain * best.cost) {
                    best = top
                }
            }
            if (!best) {
                return null
            }
            f.iqInv = best.iqInv
            f.ixInv = best.ixInv
            f.ixxInv2 = best.ixxInv2
            f.ik = best.iqInv > 0 ? best.ik : 0
            f.floor = best.iqInv > 0 ? best.floor : 0

            if (useD) {
                // Negative id only, where MTPA, field weakening and the observer run. Motors where only positive id
                // saturates leave the one Id term of the model off there, rather than wrong on both sides.
                var rows = []
                pts.forEach(function(p) {
                    if (p.id < -0.1 * ext.dMax) {
                        var r = p.psiD - crossD(f, p.psiQ, p.iq, p.id)
                        if (r * p.id > 0) {
                            rows.push({x: [p.id / s], y: f.ld0 * p.id / r - 1, w: Math.pow(r * r / p.id, 2)})
                        }
                    }
                })
                var cd = rows.length > 1 ? wls(rows) : null
                if (cd) {
                    f.idInv = Math.max(cd[0] / s, 0)
                }
            }
        }

        if (useD) {
            var num = 0, den = 0
            pts.forEach(function(p) {
                if (p.iq > 0.1 * s) {
                    var g = crossD({lq0: f.lq0, floor: f.floor, ixInv: 1, ixxInv2: 0}, p.psiQ, p.iq, p.id)
                    var r2 = p.psiD - ldAt(f, p.id) * p.id - crossD({lq0: f.lq0, floor: f.floor, ixInv: 0, ixxInv2: f.ixxInv2},
                                                                    p.psiQ, p.iq, p.id)
                    num += r2 * g
                    den += g * g
                }
            })
            f.ixInvD = den > 0 ? num / den : NaN
        }

        // The largest errors of the model at the points, against the largest flux change. Only at id <= 0, where
        // the firmware runs, as Id is fitted there and positive id can saturate far more than one Id term follows.
        var errQ = 0, errD = 0, ref = 0
        pts.forEach(function(p) {
            var mp = modelAt(f, p.id, p.iq)
            if (p.negD) {
                errQ = Math.max(errQ, Math.abs(mp[1] - p.psiQ))
                errD = Math.max(errD, Math.abs(mp[0] - p.psiD))
            }
            ref = Math.max(ref, Math.sqrt(p.psiD * p.psiD + p.psiQ * p.psiQ))
        })
        f.errQ = ref > 0 ? errQ / ref : NaN
        f.errD = ref > 0 ? errD / ref : NaN

        // How the model does on the map, as the firmware would use it: the torque that the MTPA formula with the
        // model loses, and the observer angle error with its inductance, along that MTPA path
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
        // controllers with gain scheduling from them, and with the same Kp for both axes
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
        f.bwSched = bandwidthRange(path, m, true, f)
        f.bwFixed = bandwidthRange(path, m, false, null)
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
            var lq = lqAt(f, id, iq), inc = incModelAt(f, id, iq)
            var lambda = m.lambda + crossD(f, lq * iq, iq, id) + 2 * inc.ldq * iq
            var next = 0.5 * (id + mtpaFormula(lambda, lq - inc.ldd, inc.lqq - ldAt(f, id), ik))
            var done = k >= 19 && Math.abs(next - id) < 1e-4 * i
            id = next
            if (done) {
                break
            }
        }
        return idToAngle(id, i)
    }

    // A saturation current from its inverse, as the firmware parameter would hold it
    function satCurrent(inv) {
        return !isFinite(inv) ? "unknown" : (Math.abs(inv) < 1e-9 ? "off" : (1 / inv).toFixed(0) + " A")
    }

    function fitText(f) {
        if (!f) {
            return points.length > 0 ? "The model could not be fitted to these points." : ""
        }
        var s = "Saturation model fitted, see the table" + (f.useD ? "" : ", without Id and Ix as the d axis was not measured") +
                (f.l0Measured ? "" : ", on Lq0 and Ld0 from the configuration, as they were not measured")
        s += ". Largest error of the model at id ≤ 0 " + (f.errQ * 100).toFixed(1) + " % on ψq and " + (f.errD * 100).toFixed(1) +
                " % on ψd, of the largest flux change."
        if (f.useD) {
            s += " Ix from the drop of ψd alone is " + satCurrent(f.ixInvD) + ", which by reciprocity should be close to the one in the table."
        }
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
        if (f.floorFit !== undefined) {
            s += "\n\n" + floorFitText(f, f.floorFit)
        }
        return s
    }

    function floorText(f) {
        return f.floor > 0 ? ", Lq falling towards " + (f.floor * 100).toFixed(0) + " % of Lq0 (" + (f.floor * f.lq0 * 1e6).toFixed(1) + " µH)" : ""
    }

    // What the floor of Lq would give, which this firmware does not have, against the fit without it
    function floorFitText(f, g) {
        if (!g) {
            return "A floor of Lq, which this firmware does not have, does not fit these points clearly better."
        }
        var pct = function(x) { return (x * 100).toFixed(1) + " %" }
        var deg = function(x) { return x.toFixed(1) + "°" }
        var s = "With a floor of Lq, which this firmware does not have: Iq " + satCurrent(g.iqInv) +
                (g.ik > 0 ? " above the knee at Ik " + g.ik.toFixed(0) + " A" : " without a knee") + floorText(g) +
                (g.useD ? ", Ix " + satCurrent(g.ixInv) + ", Ixx " + satCurrent(Math.sqrt(g.ixxInv2)) : "") + "."
        // Only what differs as shown
        var parts = []
        var compare = function(text, a, b, show) {
            if (isFinite(a) && isFinite(b) && show(a) !== show(b)) {
                parts.push(text + show(a) + " instead of " + show(b))
            }
        }
        compare("largest error on ψq ", g.errQ, f.errQ, pct)
        compare("incremental Lq on the MTPA path off from the map by up to ", g.incErrQ, f.incErrQ, pct)
        compare("observer angle off by up to ", g.err, f.err, deg)
        compare("MTPA torque up to ", g.loss, f.loss, function(x) { return pct(x) + " below the best" })
        if (parts.length > 0) {
            s += " Against the model without it: " + parts.join(", ") + "."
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

    // A saturation current to write from its inverse, 0 for off. The configuration holds up to 3000 A, and
    // a q axis saturation current below zero would raise Lq with the current.
    function satAmps(inv, positive) {
        return Math.abs(inv) > 1 / 3000 && (!positive || inv > 0) ? 1 / inv : 0
    }

    // The saturation parameters as the configuration holds them, with Id, Ix and Ixx only when the d axis was
    // measured
    function satParams(f) {
        var iq = satAmps(f.iqInv, true)
        return {iq: iq, ik: iq > 0 ? Math.min(f.ik, 3000) : 0, floor: iq > 0 ? f.floor : 0,
                id: f.useD ? satAmps(f.idInv, false) : NaN, ix: f.useD ? satAmps(f.ixInv, false) : NaN,
                ixx: f.useD ? satAmps(Math.sqrt(f.ixxInv2), true) : NaN}
    }

    /*
     * The parameters that the measurement gives, as [name, value, scale, unit, enum], only those that were
     * measured. With the fit also the saturation model, when the firmware has it: the saturation currents, the knee
     * current, the floor of Lq when the firmware has that, and its use for the observer, MTPA and the
     * decoupling in the saturation compensation bits. Its
     * use for the current controller Kp stays as it is. The fit holds Lq0 and Ld0 at those that the firmware
     * will use. Without the d axis only Iq and the knee are fitted, and Id, Ix and Ixx stay as they are.
     */
    function changesFrom(c, f) {
        var list = [["foc_motor_r", c.r, 1e3, "mΩ"], ["foc_current_ki", c.ki, 1, ""]]
        // Beyond this the q axis flux is mostly the magnet flux that the turn sweeps, which can give Lq below Ld
        if (maxMotion() > motionLimit) {
            return list.filter(function(p) { return isFinite(p[1]) })
        }
        list.push(["foc_motor_l", c.l, 1e6, "µH"], ["foc_motor_ld_lq_diff", c.dl, 1e6, "µH"], ["foc_current_kp", c.kp, 1, ""])
        if (f && mMcConf.hasParam("foc_sat_iq")) {
            var sat = satParams(f)
            list.push(["foc_sat_iq", sat.iq, 1, "A"])
            if (mMcConf.hasParam("foc_sat_ik")) {
                list.push(["foc_sat_ik", sat.ik, 1, "A"])
            }
            if (mMcConf.hasParam(floorParam)) {
                list.push([floorParam, sat.floor, 100, "%"])
            }
            // Id, Ix and Ixx are NaN without the d axis, which the filter leaves out
            list.push(["foc_sat_id", sat.id, 1, "A"], ["foc_sat_ix", sat.ix, 1, "A"])
            if (mMcConf.hasParam("foc_sat_ixx")) {
                list.push(["foc_sat_ixx", sat.ixx, 1, "A"])
            }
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
        return (x * p[2]).toPrecision(4) + (p[3] ? " " + p[3] : "")
    }

    function changesNote() {
        var s = "The motor configuration is written to the controller, as with the write button. The flux linkage " +
                "and the other parameters stay as they are."
        if (fit && !mMcConf.hasParam("foc_sat_iq")) {
            s += " The firmware has no saturation model, which came with firmware 8.00."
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
        if (f) {
            // A saturation parameter of 0 turns its term off, and firmware before 8.00 has no saturation model
            var conf = function(p) { return mMcConf.hasParam(p) ? mMcConf.getParamDouble(p) : NaN }
            var off = function(x, text) { return !isFinite(x) ? "–" : (x === 0 ? "off" : text) }
            var amps = function(x) { return off(x, x.toFixed(0) + " A") }
            var pct = function(x) { return off(x, (x * 100).toFixed(0) + " %") }
            var sat = satParams(f)
            rows.push([name("foc_sat_iq"), amps(sat.iq), amps(conf("foc_sat_iq"))],
                      [name("foc_sat_ik"), amps(sat.ik), amps(conf("foc_sat_ik"))])
            if (mMcConf.hasParam(floorParam)) {
                rows.push([name(floorParam), pct(sat.floor), pct(conf(floorParam))])
            }
            rows.push([name("foc_sat_id"), amps(sat.id), amps(conf("foc_sat_id"))],
                      [name("foc_sat_ix"), amps(sat.ix), amps(conf("foc_sat_ix"))])
            if (mMcConf.hasParam("foc_sat_ixx")) {
                rows.push([name("foc_sat_ixx"), amps(sat.ixx), amps(conf("foc_sat_ixx"))])
            }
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
        var need = [], fw = [], mod2 = [], errNo = [], errWith = [], errMax = 0, errAt = 0, errMod = 0
        // Without the model from Lq0 and Ld0 of the fit, which apply writes, so that only the model differs
        var l0 = fit ? {l: (fit.lq0 + fit.ld0) / 2, dl: fit.lq0 - fit.ld0} : m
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

        // The fitted model, with the saturation currents in A and 0 when off
        if (fit) {
            var inv = function(x) { return Math.abs(x) < 1e-9 ? 0 : 1 / x }
            var inv2 = function(x) { return x < 1e-12 ? 0 : 1 / Math.sqrt(x) }
            res += "\nlq0," + fit.lq0 + "\nld0," + fit.ld0 + "\niq_sat," + inv(fit.iqInv) + "\niq_knee," + fit.ik + "\nid_sat," + inv(fit.idInv) +
                    "\nix," + inv(fit.ixInv) + "\nixx," + inv2(fit.ixxInv2) + "\nix_from_psi_d," + inv(fit.ixInvD) + "\nerr_psi_q," + fit.errQ + "\nerr_psi_d," + fit.errD +
                    "\nmtpa_loss," + fit.loss + "\nobserver_err_deg," + fit.err + "\nlq_floor," + fit.floor + "\n"
            var g = fit.floorFit
            if (g) {
                // The fit with a floor of Lq, which the firmware does not have
                res += "\nfloor_fit_lq_floor," + g.floor + "\nfloor_fit_iq_sat," + inv(g.iqInv) + "\nfloor_fit_iq_knee," + g.ik +
                        "\nfloor_fit_id_sat," + inv(g.idInv) + "\nfloor_fit_ix," + inv(g.ixInv) + "\nfloor_fit_ixx," + inv2(g.ixxInv2) +
                        "\nfloor_fit_err_psi_q," + g.errQ +
                        "\nfloor_fit_err_psi_d," + g.errD + "\nfloor_fit_mtpa_loss," + g.loss + "\nfloor_fit_observer_err_deg," + g.err + "\n"
            }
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
        updateFromConfig()
    }

    // The fit, the table and the plots, which all depend on the motor configuration
    function updateFromConfig() {
        fit = fitModel()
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
