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
    readonly property bool landscape: width > height
    readonly property color ink: Utility.getAppHexColor("titleText")
    readonly property color muted: Utility.getAppHexColor("mutedText")
    readonly property color normal: Utility.getAppHexColor("normalText")
    readonly property color card: Utility.getAppHexColor("cardBackground")
    readonly property color cardEdge: Utility.getAppHexColor("lineStrong")
    property var plotColors: ["plot_graph8", "plot_graph3", "plot_graph4", "plot_graph2", "plot_graph7", "plot_graph5"]
        .map(c => Utility.getAppHexColor(c))

    // 1 LC-HFI, 2 flux observer, 3 saturation model, 0 nothing yet
    property int op: 0
    property bool running: false
    property bool stopping: false
    property int lastSeq: 0
    // The results of the last calibration, see send-item in the script
    property var res: null
    property var pts: []
    property var configChanges: []
    // The saturation model fitted to the points, see fitSat, and what MTPA gains with it, see mtpaGain
    property var satFit: null
    property var mtpaFit: null
    // [name, measured, configured] of the last calibration, and what goes with them
    property var resultRows: []
    property string resultNote: ""
    // The try of the calibration and its part of the motor current, see scales in the script
    property int tryNow: 0
    property real scaleNow: 1

    readonly property int opLcHfi: 1
    readonly property int opFlux: 2
    readonly property int opSat: 3
    readonly property int satCompModel: 7
    readonly property int sensorModeLcHfi: 10
    readonly property int observerFlux: 4
    readonly property int ccDecouplingCrossBemf: 3
    readonly property int mtpaIqMeasured: 1
    // The torque that MTPA with the measured model has to gain over the same current on the q axis for Apply to turn
    // it on, see mtpaGain. At the same torque that saves about twice as much of the copper loss.
    readonly property real mtpaGainMin: 0.01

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
    // Codes that end the full setup, as the next calibrations would end the same, see retry in the script
    readonly property var finalCodes: [1, 7, 13, 14]
    property var fluxStages: ["Aligning the rotor", "Lower current", "Checking the slope", "Releasing", "Settling",
        "Finding the axes", "Ramping the q current", "Damping"]
    property var rayNames: ["q axis", "45° ray", "d axis"]
    readonly property var calNames: ["", qsTr("LC-HFI"), qsTr("Flux Observer"), qsTr("Saturation Model")]

    // The motor types of the setup wizard of VESC Tool, with the power loss that sets the current limits and the
    // ERPM of the open loop and of sensorless operation that the detection takes
    readonly property var motorTypes: [
        ["Mini Outrunner (~75 g)", 20, 1400, 4000],
        ["Small Outrunner (~200 g)", 50, 1400, 4000],
        ["Medium Outrunner (~750 g)", 120, 700, 4000],
        ["Large Outrunner (~2000 g)", 400, 700, 4000],
        ["Small Inrunner (~200 g)", 50, 1400, 4000],
        ["Medium Inrunner (~750 g)", 140, 1400, 4000],
        ["Large Inrunner (~2000 g)", 400, 1000, 4000],
        ["E-Bike DD hub motor (~6 kg)", 150, 300, 2000],
        ["EDF Inrunner Small (~200 g)", 110, 1400, 4000]
    ]

    // The resistance of the motor temperature sensor and the temperature of the configured type, see temp-info in
    // the script, and the type that the setup writes
    property real tempRes: NaN
    property real tempNow: NaN
    property int tempType: 0
    readonly property var tempReadings: tempNames().map((n, k) => tempAt(k, tempRes))
    readonly property int tempGuess: guessTemp(tempReadings)

    // The steps of the full setup as [name, state, note], with state 0 waiting, 1 running, 2 done, 3 failed and 4
    // left out, and the step that runs, -1 when none does
    property var setupSteps: []
    property int setupStep: -1
    property var setupArgs: null
    // The step waits for its calibration, which finish ends
    property bool setupCal: false
    readonly property bool busy: running || setupStep >= 0

    component Hint: Text {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: container.normal
        font.pointSize: 11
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

                // As the stop of the Controls page
                Button {
                    text: qsTr("Stop")
                    enabled: container.busy
                    Material.background: enabled ? Qt.darker(Utility.getAppHexColor("danger"), 1.2) : undefined
                    Material.foreground: enabled ? Utility.getAppHexColor("white") : undefined
                    onClicked: container.stopAll()
                }

                Column {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0

                    Text {
                        id: status
                        width: parent.width
                        elide: Text.ElideRight
                        text: qsTr("Ready")
                        color: container.ink
                        font.pixelSize: 15
                        font.weight: Font.Medium
                    }

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: container.detailText()
                        color: container.muted
                        font.pixelSize: 13
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true

                SubgroupBar {
                    id: tabs
                    Layout.fillWidth: true
                    model: [qsTr("Flux Q"), qsTr("Lq"), qsTr("Flux D"), qsTr("Cross Response"), qsTr("Saliency")]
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
                        var p = plotData(tabs.currentIndex)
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
            Layout.preferredWidth: container.landscape ? Math.min(380, container.width * 0.4) : -1
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: panel.availableWidth
                spacing: 8

                SectionHeader { Layout.topMargin: 0; text: qsTr("Full setup") }

                Hint {
                    text: qsTr("Detects the motor and runs every calibration, writing each result before the next, " +
                               "so that a default motor configuration ends up complete.")
                }

                Button {
                    Layout.fillWidth: true
                    text: qsTr("Full Setup")
                    highlighted: true
                    enabled: !container.busy
                    onClicked: setupDialog.open()
                }

                Repeater {
                    model: container.setupSteps

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: 16
                            text: ["○", "●", "✓", "✕", "–"][modelData[1]]
                            color: Utility.getAppHexColor(["disabledText", "accentText", "lightAccent", "dangerText",
                                                           "disabledText"][modelData[1]])
                            font.pixelSize: 14
                        }

                        Column {
                            Layout.fillWidth: true

                            Text {
                                width: parent.width
                                text: modelData[0]
                                color: modelData[1] === 4 ? container.muted : container.ink
                                font.pixelSize: 14
                                font.weight: modelData[1] === 1 ? Font.Medium : Font.Normal
                            }

                            Text {
                                width: parent.width
                                visible: text !== ""
                                text: modelData[2]
                                wrapMode: Text.WordWrap
                                color: container.muted
                                font.pixelSize: 12
                            }
                        }
                    }
                }

                SectionHeader { text: qsTr("Calibrate") }

                Hint {
                    text: qsTr("With the motor detected, the rotor free and nothing on the shaft. The rotor turns back " +
                               "and forth a little. Each calibration uses up to the motor current limit, and tries again " +
                               "at lower current when it fails.")
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: panel.availableWidth > 420 ? 3 : 1
                    columnSpacing: 8
                    rowSpacing: 0
                    uniformCellWidths: true

                    Repeater {
                        model: [container.opFlux, container.opSat, container.opLcHfi]

                        Button {
                            Layout.fillWidth: true
                            text: container.calNames[modelData]
                            enabled: !container.busy
                            onClicked: start(modelData)
                        }
                    }
                }

                Hint {
                    text: qsTr("Flux Observer measures the resistance, the dead time and how Lq saturates, in about 2 s. " +
                               "Saturation Model measures how Lq and Ld fall with the current on three rays, in about 3 s. " +
                               "LC-HFI finds the magnet pole and how load turns the saliency, in about 15 s.")
                    color: container.muted
                    font.pointSize: 10
                }

                SectionHeader {
                    text: op > 0 ? calNames[op] : qsTr("Result")
                    visible: resultRows.length > 0
                }

                RowLayout {
                    Layout.fillWidth: true
                    visible: resultRows.length > 0

                    Item { Layout.fillWidth: true }

                    Repeater {
                        model: [qsTr("Measured"), qsTr("Configured")]

                        Text {
                            Layout.preferredWidth: 90
                            horizontalAlignment: Text.AlignRight
                            text: modelData
                            color: container.muted
                            font.pixelSize: 12
                        }
                    }
                }

                Repeater {
                    model: resultRows

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            Layout.fillWidth: true
                            text: modelData[0]
                            wrapMode: Text.WordWrap
                            color: container.normal
                            font.pixelSize: 13
                        }

                        Text {
                            Layout.preferredWidth: 90
                            horizontalAlignment: Text.AlignRight
                            text: modelData[1] === "" ? "–" : modelData[1]
                            color: container.ink
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }

                        Text {
                            Layout.preferredWidth: 90
                            horizontalAlignment: Text.AlignRight
                            text: modelData[2]
                            color: container.muted
                            font.pixelSize: 13
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: resultNote
                    wrapMode: Text.WordWrap
                    color: container.muted
                    font.pixelSize: 12
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 8

                    Button {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        text: qsTr("Apply")
                        highlighted: enabled
                        enabled: !container.busy && configChanges.length > 0
                        onClicked: applyDialog.open()
                    }

                    Button {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        text: qsTr("Reload")
                        enabled: !container.busy
                        onClicked: mCommands.getMcconf()
                    }
                }

                Hint {
                    text: qsTr("Apply writes the result to the motor configuration. Reload reads the motor configuration " +
                               "from the controller again.")
                    color: container.muted
                    font.pointSize: 10
                }
            }
        }
    }

    SheetDialog {
        id: applyDialog
        title: qsTr("Write to the motor configuration")
        rejectText: qsTr("Cancel")
        acceptText: qsTr("Write")
        onAccepted: applyConfig(configChanges, false)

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
                                text: shown(modelData, modelData[5])
                                font.strikeout: true
                                color: Utility.getAppHexColor("disabledText")
                            }

                            Text {
                                text: "→"
                                color: Utility.getAppHexColor("disabledText")
                            }

                            Text {
                                text: shown(modelData, modelData[1]) + (modelData[2] ? " " + modelData[2] : "")
                                font.weight: Font.Medium
                                color: Utility.getAppHexColor("accentText")
                            }
                        }
                    }
                }
            }
        }
    }

    SheetDialog {
        id: setupDialog
        fullHeight: true
        title: qsTr("Full Setup")
        acceptText: qsTr("Run setup")
        onAboutToShow: {
            tempRes = NaN
            tempNow = NaN
            tempType = mMcConf.getParamEnum("m_motor_temp_sens_type")
            tempRead.tries = 0
            tempRead.restart()
            sendCode("(temp-info)")
        }
        onAccepted: runSetup()

        ScrollView {
            id: setupScroll
            anchors.fill: parent
            contentWidth: availableWidth
            clip: true

            ColumnLayout {
                width: setupScroll.availableWidth
                spacing: 8

                WarningBanner {
                    Layout.fillWidth: true
                    text: qsTr("The motor spins up for the detection and turns back and forth in the calibrations. " +
                               "Nothing may be on the shaft.")
                }

                Hint {
                    text: qsTr("Detects the resistance, the inductance and the flux linkage as the setup wizard does, " +
                               "which also sets the current limits and the controller gains. Then the Flux Observer and " +
                               "Saturation Model calibrations run, and LC-HFI when chosen. Each result is written before " +
                               "the next step, and a failed calibration is left out.")
                }

                SectionHeader { text: qsTr("Motor") }

                ComboBox {
                    id: motorBox
                    Layout.fillWidth: true
                    model: container.motorTypes.map(m => m[0])
                    currentIndex: 2
                    onActivated: function(index) { lossBox.realValue = container.motorTypes[index][1] }
                }

                LabeledSpinBox {
                    id: lossBox
                    Layout.fillWidth: true
                    label: qsTr("Max power loss")
                    decimals: 0
                    realFrom: 1
                    realTo: 5000
                    realStepSize: 10
                    realValue: 120
                    suffix: " W"
                }

                Hint {
                    text: qsTr("The motor current limit is set to where the resistance of the motor loses this much, " +
                               "within what the controller allows.")
                    color: container.muted
                    font.pointSize: 10
                }

                SectionHeader { text: qsTr("Motor temperature sensor") }

                Hint {
                    text: qsTr("A sensor of another type than the configured one can read the cold motor as hot, " +
                               "which limits the current or stops the setup with a fault. The detection also takes " +
                               "the reading as the base of the temperature compensation.")
                }

                Repeater {
                    model: container.tempNames()

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        // Not checkable, so that a click keeps the binding to the type, which the first reading
                        // sets to the suggestion
                        RadioButton {
                            Layout.fillWidth: true
                            text: modelData + (index === container.tempGuess ? "  · " + qsTr("suggested") : "")
                            checkable: false
                            checked: container.tempType === index
                            onClicked: container.tempType = index
                        }

                        Text {
                            text: container.tempText(index)
                            color: container.tempColor(container.tempReadings[index])
                            font.pixelSize: 14
                            font.weight: index === container.tempType ? Font.Medium : Font.Normal
                        }
                    }
                }

                Hint {
                    text: container.tempHint()
                    color: container.muted
                    font.pointSize: 10
                }

                SectionHeader { text: qsTr("Steps") }

                CheckBox {
                    id: lcHfiBox
                    Layout.fillWidth: true
                    checked: true
                    text: qsTr("LC-HFI, which becomes the sensor mode")
                }
            }
        }
    }

    // The script answers once its event handler runs, and the answer can be lost
    Timer {
        id: tempRead
        interval: 500
        repeat: true
        property int tries: 0
        onTriggered: {
            if (!isNaN(tempNow) || ++tries > 5) {
                stop()
            } else {
                sendCode("(temp-info)")
            }
        }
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

    // Runs the next step of the setup out of the handlers of the messages, as the detection and the writes wait
    // for their answers in an event loop
    Timer {
        id: stepTimer
        interval: 0
        onTriggered: setupCal ? setupCalDone() : setupRun()
    }

    function sendCode(str) {
        mCommands.sendCustomAppData(str + "\0")
    }

    function stopAll() {
        if (setupStep >= 0) {
            setStep(setupStep, 3, qsTr("Stopped"))
            setupStep = -1
            setupCal = false
        }
        if (fetchItem >= 0) {
            status.text = "Stopped fetching the results"
            finish()
        } else if (running) {
            stopping = true
            sendCode("(stop)")
            stopRetry.tries = 0
            stopRetry.start()
        }
    }

    function start(which) {
        stopRetry.stop()
        stopping = false
        lastSeq = 0
        op = which
        res = null
        pts = []
        configChanges = []
        satFit = null
        mtpaFit = null
        resultRows = []
        resultNote = ""
        tryNow = 0
        scaleNow = 1
        running = true
        status.text = "Starting"
        plot.requestPaint()
        tabs.currentIndex = which === opLcHfi ? 3 : 0
        sendCode("(start " + which + " " + mMcConf.getParamDouble("foc_dt_us").toFixed(3) + ")")
    }

    function detailText() {
        var d = []
        if (setupStep >= 0) {
            d.push(qsTr("Full setup, step %1 of %2").arg(setupStep + 1).arg(setupSteps.length))
        }
        if (running && op > 0) {
            d.push(calNames[op])
        }
        if (running && tryNow > 0) {
            d.push(qsTr("try %1 at %2 % of the current").arg(tryNow + 1).arg(Math.round(scaleNow * 100)))
        }
        return d.join(" · ")
    }

    function triesText() {
        if (!res || tryNow === 0) {
            return ""
        }
        var at = Math.round(scaleNow * 100)
        return res.code === 0 ? " " + qsTr("Done on try %1, at %2 % of the motor current limits.").arg(tryNow + 1).arg(at) :
                                " " + qsTr("Failed on %1 tries, the last at %2 % of the motor current limits.").arg(tryNow + 1).arg(at)
    }

    function tempNames() {
        return mMcConf.hasParam("m_motor_temp_sens_type") ? mMcConf.getParamEnumNames("m_motor_temp_sens_type") : []
    }

    // The temperature of sensor type k at resistance r, as the firmware computes it, see update_override_limits in
    // mc_interface.c. Like the firmware it gives -100 for a reading that makes no sense, which never limits the current.
    function tempAt(k, r) {
        var beta = mMcConf.getParamDouble("m_ntc_motor_beta")
        var coeff = mMcConf.getParamDouble("m_ptc_motor_coeff")
        var base = mMcConf.getParamDouble("m_ntcx_ptcx_res")
        var tBase = mMcConf.getParamDouble("m_ntcx_ptcx_temp_base")
        var ntc = function(r0, t0) { return 1 / (Math.log(r / r0) / beta + 1 / (273.15 + t0)) - 273.15 }
        var ptc = function(r0, t0) { return (r - r0) / r0 * 100 / coeff + t0 }
        var t = [
            ntc(10000, 25),
            ptc(1000, 100),
            1.02114874947423e-8 * r * r * r - 6.9967997703501e-5 * r * r + 0.243402040973194 * r - 160.145048329356,
            ntc(100000, 25),
            -7.82531699e-12 * Math.pow(r, 4) + 6.34445902e-8 * r * r * r - 0.00020119157 * r * r + 0.407683016 * r - 161.357536,
            ntc(base, tBase),
            ptc(base, tBase),
            -(Math.sqrt(-0.00232 * r + 17.59246) - 3.908) / 0.00116
        ][k]
        if (t === undefined) {
            return NaN
        }
        return isFinite(t) && t <= 600 && t >= -200 ? t : -100
    }

    // The type that reads closest to 25 °C, as the motor is cold before the setup. The custom types read with
    // parameters that the user sets, so they are left out. When no type reads 5 to 45 °C there is no sensor or one
    // that the firmware does not know, and disabled is suggested.
    function guessTemp(t) {
        var best = -1
        ;[0, 1, 2, 3, 4, 7].forEach(k => {
            if (isFinite(t[k]) && (best < 0 || Math.abs(t[k] - 25) < Math.abs(t[best] - 25))) {
                best = k
            }
        })
        var disabled = tempNames().length - 1
        return best < 0 || isNaN(tempRes) ? -1 : Math.abs(t[best] - 25) <= 20 ? best : disabled
    }

    function tempText(k) {
        var t = tempReadings[k]
        return isNaN(tempRes) ? "" : !isFinite(t) ? qsTr("off") : t === -100 ? qsTr("no reading") : t.toFixed(1) + " °C"
    }

    function tempColor(t) {
        return Utility.getAppHexColor(!(t > -100) ? "disabledText" : t >= mMcConf.getParamDouble("l_temp_motor_end") ? "dangerText" :
                                      t >= mMcConf.getParamDouble("l_temp_motor_start") ? "warningText" : "titleText")
    }

    function tempHint() {
        if (isNaN(tempRes)) {
            return tempRead.running ? qsTr("Reading the sensor") : qsTr("No reading from the script. The setup keeps the selected type.")
        }
        var room = tempReadings.filter((t, k) => k !== 5 && k !== 6 && t >= 5 && t <= 45).length
        return qsTr("Sensor resistance %1 Ω. The suggested type reads closest to 25 °C, as the motor should be cold.")
                .arg(isFinite(tempRes) ? tempRes.toFixed(0) : "∞") +
                (room > 1 ? " " + qsTr("%1 types read a room temperature, so pick the one of the motor.").arg(room) : "") +
                " " + qsTr("The motor current is limited from %1 °C and stops at %2 °C.")
                .arg(mMcConf.getParamDouble("l_temp_motor_start").toFixed(0)).arg(mMcConf.getParamDouble("l_temp_motor_end").toFixed(0))
    }

    function setStep(k, state, note) {
        var s = setupSteps.slice()
        s[k] = [s[k][0], state, note]
        setupSteps = s
    }

    function runSetup() {
        setupArgs = {temp: tempType, loss: lossBox.realValue, erpm: motorTypes[motorBox.currentIndex].slice(2)}
        setupSteps = [[qsTr("Temperature sensor"), 0, ""], [qsTr("Motor detection"), 0, ""], [calNames[opFlux], 0, ""],
                      [calNames[opSat], 0, ""], [calNames[opLcHfi], lcHfiBox.checked ? 0 : 4, ""]]
        setupStep = 0
        setupCal = false
        stepTimer.start()
    }

    function setupEnd(text) {
        setupStep = -1
        setupCal = false
        status.text = text
    }

    function setupRun() {
        var k = setupStep
        if (k < 0) {
            return
        }
        if (k >= setupSteps.length) {
            var failed = setupSteps.filter(s => s[1] === 3).map(s => s[0])
            setupEnd(failed.length ? qsTr("Setup done without %1").arg(failed.join(", ")) : qsTr("Setup done"))
            return
        }
        if (setupSteps[k][1] === 4) {
            setupStep++
            stepTimer.start()
            return
        }
        setStep(k, 1, "")
        if (k === 0) {
            setupTemp()
        } else if (k === 1) {
            if (!setupDetect()) {
                return
            }
        } else {
            setupCal = true
            start([opFlux, opSat, opLcHfi][k - 2])
            return
        }
        if (setupStep === k) {
            setupStep++
            stepTimer.start()
        }
    }

    // Starts from the configuration on the controller, as the calibrations read it there
    function setupTemp() {
        status.text = qsTr("Setting the temperature sensor")
        mCommands.getMcconf()
        Utility.waitSignal(mMcConf, "2updated()", 4000)
        var t = setupArgs.temp
        mMcConf.updateParamEnum("m_motor_temp_sens_type", t, null)
        mCommands.setMcconfAck(true)
        // The firmware filters the temperature, and the detection takes it as the base of the compensation
        for (var n = 0; n < 20 && setupStep === 0; n++) {
            tempNow = NaN
            sendCode("(temp-info)")
            Utility.sleepWithEventLoop(250)
            if (!isFinite(tempAt(t, tempRes)) || Math.abs(tempNow - tempAt(t, tempRes)) < 1) {
                break
            }
        }
        if (setupStep === 0) {
            setStep(0, 2, tempNames()[t] + (isFinite(tempNow) && isFinite(tempAt(t, tempRes)) ? ", " + tempNow.toFixed(1) + " °C" : ""))
        }
    }

    function setupDetect() {
        var r = ""
        for (var t = 1; t <= 3 && setupStep === 1; t++) {
            status.text = qsTr("Detecting the motor") + (t > 1 ? ", " + qsTr("try %1").arg(t) : "")
            r = Utility.detectAllFoc(VescIf, false, setupArgs.loss, mMcConf.getParamDouble("l_in_current_min"),
                                     mMcConf.getParamDouble("l_in_current_max"), setupArgs.erpm[0], setupArgs.erpm[1])
            if (r.startsWith("Success!")) {
                break
            }
        }
        if (setupStep !== 1) {
            return false
        }
        if (!r.startsWith("Success!")) {
            setStep(1, 3, r.replace("Detection failed. Reason:\n", ""))
            setupEnd(qsTr("Setup stopped: the motor detection failed"))
            return false
        }
        var get = n => mMcConf.getParamDouble(n)
        setStep(1, 2, qsTr("R %1 mΩ, L %2 µH, λ %3 mWb, %4 A").arg((get("foc_motor_r") * 1e3).toFixed(2))
                .arg((get("foc_motor_l") * 1e6).toFixed(2)).arg((get("foc_motor_flux_linkage") * 1e3).toFixed(3))
                .arg(get("l_current_max").toFixed(0)))
        return true
    }

    // The calibration of the step ended. A failed one is left out, as the motor runs without it, unless the next
    // ones would end the same.
    function setupCalDone() {
        setupCal = false
        var k = setupStep
        if (k < 0) {
            return
        }
        var at = tryNow > 0 ? ", " + qsTr("at %1 % of the current").arg(Math.round(scaleNow * 100)) : ""
        if (res && res.code === 0 && configChanges.length > 0) {
            var n = configChanges.length
            applyConfig(configChanges, true)
            setStep(k, 2, qsTr("Wrote %1 parameters").arg(n) + at)
        } else {
            setStep(k, 3, (res ? res.code === 0 ? qsTr("The result is out of range") : codes[res.code] : status.text) + at)
        }
        if (!res || finalCodes.indexOf(res.code) >= 0) {
            setupEnd(qsTr("Setup stopped at %1").arg(setupSteps[k][0]))
            return
        }
        setupStep++
        setupRun()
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

    // The saturation model of the firmware, see foc_sat_update. f holds Lq0, Ld0, the knee current Ik and the
    // inverses of the saturation currents, which are 0 when off.
    function lqAt(f, id, iq) {
        return f.lq0 / Math.max(1 + kneeCurrent(f.ik, iq) * f.iqInv + id * (f.ixInv + id * f.ixxInv2), 0.5)
    }

    function kneeCurrent(ik, iq) {
        return ik > 0 ? Math.sqrt(iq * iq + ik * ik) - ik : Math.abs(iq)
    }

    function ldAt(f, id) {
        return f.ld0 / Math.max(1 + id * f.idInv, 0.5)
    }

    // The drop of psi-d with iq, as the cross terms of Lq change with id
    function crossD(f, psiQ, iq, id) {
        return -psiQ * (psiQ + f.lq0 * iq) * (f.ixInv + 2 * id * f.ixxInv2) / (4 * f.lq0)
    }

    // [psi-d, psi-q], with psi-d the change from the magnet flux
    function modelAt(f, id, iq) {
        var psiQ = lqAt(f, id, iq) * iq
        return [ldAt(f, id) * id + crossD(f, psiQ, iq, id), psiQ]
    }

    /*
     * The incremental inductances of the model at id and iq, the change of the flux with the current, as
     * foc_sat_update computes them for MTPA. ldq is d psi-q / d id. Where a denominator is limited the
     * inductance is constant.
     */
    function incModelAt(f, id, iq) {
        var u = kneeCurrent(f.ik, iq) + f.ik
        // The id terms of dq are id * xId, and their change with id is cross
        var xId = f.ixInv + id * f.ixxInv2, cross = xId + id * f.ixxInv2
        var dq = 1 + (u - f.ik) * f.iqInv + id * xId
        var dd = 1 + id * f.idInv
        var lq = f.lq0 / Math.max(dq, 0.5), ld = f.ld0 / Math.max(dd, 0.5)
        var qLin = dq > 0.5
        var knee = f.ik > 0 ? f.ik * (u - f.ik) * f.iqInv / u : 0
        var dlq = qLin ? -lq * cross / dq : 0
        var psiQ = lq * iq
        return {lqq: qLin ? lq * (1 + id * xId - knee) / dq : lq, ldq: iq * dlq,
                ldd: (dd > 0.5 ? ld / dd : ld) - iq * iq * (2 * lq + f.lq0) * cross / (4 * f.lq0) * dlq -
                     2 * f.ixxInv2 * psiQ * (psiQ + f.lq0 * iq) / (4 * f.lq0)}
    }

    /*
     * The d current of the maximum torque at current i, as mcpwm_foc.c solves
     * (Lq - Ldd) * iq^2 + (Ld - Lqq) * id^2 + 2 * Ldq * id * iq + (lambda - psi_x) * id = 0 with a = Lq - Ldd,
     * b = Lqq - Ld and lambda the flux linkage - psi_x + 2 * Ldq * iq, limited to 0.9 of the current as there.
     */
    function mtpaFormula(lambda, a, b, i) {
        var rootSum = lambda + Math.sqrt(Math.max(lambda * lambda + 4 * (a + b) * a * i * i, 0))
        var id = rootSum > 1e-9 ? -2 * a * i * i / rootSum : 0
        return Math.max(-0.9 * i, Math.min(0.9 * i, id))
    }

    /*
     * The d current where the firmware MTPA settles at current i with model f and flux linkage lambda: it
     * solves mtpaFormula every control cycle with the inductances of the model at the measured currents. That
     * is iterated to here, halfway each step, as at high current the formula can overshoot. The current rises
     * over the first steps, as at full current from id = 0 the formula can have no solution on a strongly
     * saturated motor. As Standstill Saturation does it, where it matches the maximum of the torque of the model.
     */
    function mtpaId(f, lambda, i) {
        var id = 0
        for (var k = 0; k < 100; k++) {
            var ik = i * Math.min((k + 1) / 20, 1)
            var iq = Math.sqrt(Math.max(ik * ik - id * id, 0))
            var lq = lqAt(f, id, iq), inc = incModelAt(f, id, iq)
            var l = lambda + crossD(f, lq * iq, iq, id) + 2 * inc.ldq * iq
            var next = 0.5 * (id + mtpaFormula(l, lq - inc.ldd, inc.lqq - ldAt(f, id), ik))
            var done = k >= 19 && Math.abs(next - id) < 1e-4 * i
            id = next
            if (done) {
                break
            }
        }
        return id
    }

    // The torque of model f at id and iq over 1.5 times the pole pairs
    function modelTorque(f, lambda, id, iq) {
        var m = modelAt(f, id, iq)
        return (lambda + m[0]) * iq - m[1] * id
    }

    /*
     * What MTPA gains with model f: the torque where the firmware MTPA settles over that of the same current on
     * the q axis, at currents up to the peak of the q axis and the 45° ray. The largest gain, with its current
     * and the angle of the current from the q axis in degrees. Only negative id counts, as the rays measured no
     * positive id. Where Lq has saturated below Ld the model puts MTPA at positive id, with a gain that it
     * extrapolates.
     */
    function mtpaGain(f) {
        var lambda = mMcConf.getParamDouble("foc_motor_flux_linkage")
        var top = Math.min(res.peaks[0], res.peaks[1])
        var best = {gain: 0, i: 0, angle: 0}
        for (var n = 2; lambda > 0 && n <= 20; n++) {
            var i = top * n / 20
            var id = mtpaId(f, lambda, i)
            var t0 = modelTorque(f, lambda, 0, i)
            var gain = id < 0 && t0 > 0 ? modelTorque(f, lambda, id, Math.sqrt(i * i - id * id)) / t0 - 1 : 0
            if (gain > best.gain) {
                best = {gain: gain, i: i, angle: Math.asin(-id / i) * 180 / Math.PI}
            }
        }
        return best
    }

    function mtpaOn() {
        return mtpaFit !== null && mtpaFit.gain >= mtpaGainMin && mMcConf.hasParam("foc_mtpa_mode")
    }

    function mtpaName(mode) {
        return mMcConf.getParamEnumNames("foc_mtpa_mode")[mode] || String(mode)
    }

    function mtpaText(g) {
        var pct = function(x) { return (x * 100).toFixed(1) + " %" }
        if (mtpaOn()) {
            return "MTPA with the measured model gives up to " + pct(g.gain) + " more torque than the same current on the q axis, at " +
                    g.i.toFixed(0) + " A and " + g.angle.toFixed(1) + "° towards negative id, so " +
                    (mMcConf.getParamEnum("foc_mtpa_mode") !== 0 ? "it stays on." : "Apply turns it on.")
        }
        return "MTPA with the measured model gives " + (pct(g.gain) !== pct(0) ? "up to " + pct(g.gain) : "no") + " more torque at negative id" +
                " than the same current on the q axis, below the " + pct(mtpaGainMin) + " at which Apply turns it on, so it stays as it is."
    }

    function satBits() {
        return mMcConf.hasParam("foc_sat_comp_mode") ? mMcConf.getParamInt("foc_sat_comp_mode") : 0
    }

    function satNames(bits) {
        return mMcConf.getParamEnumNames("foc_sat_comp_mode").filter(function(n, k) { return bits & (1 << k) }).join(", ") || "Nothing"
    }

    function configSat() {
        var l = pulseL()
        var get = function(n) { return mMcConf.hasParam(n) ? mMcConf.getParamDouble(n) : 0 }
        var inv = function(n) { return Math.abs(get(n)) > 0.01 ? 1 / get(n) : 0 }
        return {lq0: l.lq, ld0: l.ld, iqInv: inv("foc_sat_iq"), idInv: inv("foc_sat_id"), ixInv: inv("foc_sat_ix"),
                ixxInv2: Math.pow(inv("foc_sat_ixx"), 2), ik: Math.max(get("foc_sat_ik"), 0)}
    }

    // A saturation current from its inverse, 0 for off. The configuration holds up to 3000 A, and a q axis
    // saturation current below zero would raise Lq with the current.
    function satAmps(inv, positive) {
        return Math.abs(inv) > 1 / 3000 && (!positive || inv > 0) ? Math.round(10 / inv) / 10 : 0
    }

    function satParams(f) {
        var iq = satAmps(f.iqInv, true)
        return {iq: iq, ik: iq > 0 ? Math.round(10 * Math.min(f.ik, 3000)) / 10 : 0, id: satAmps(f.idInv, false),
                ix: satAmps(f.ixInv, false), ixx: satAmps(Math.sqrt(f.ixxInv2), true)}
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
            a.push(new Array(n).fill(0))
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
     * Fits the saturation model to the points, as Standstill Saturation does without the floor, with the
     * negative polarity mirrored to positive iq. Then 1 / Lq is linear in 1 / Lq0 and in 1 / Lq0 times 1 / Iq,
     * 1 / Ix and 1 / Ixx^2 for a knee current Ik, which is searched for. Lq0 and Ld0 are measured, as with those
     * of the motor detection, from short pulses at low current, the model missed the flux by 8 % on a QS128. The
     * cross terms also set the drop of psi-d with iq, so they are fitted to that as well, as psi-q alone leaves
     * them far from psi-d where its change with id is small. On the d axis 1 / Ld is linear in 1 / Ld0 and
     * 1 / Ld0 times 1 / Id. The weights turn the residuals into those of the flux. The lowest currents are left
     * out, as the flux over the current is noisy there.
     */
    function fitSat() {
        var l = pulseL()
        var f = {lq0: l.lq, ld0: l.ld, iqInv: 0, idInv: 0, ixInv: 0, ixxInv2: 0, ik: 0}
        var s = 0, dMax = 0
        pts.forEach(function(p) {
            s = Math.max(s, Math.hypot(p[1], p[2]))
            dMax = Math.max(dMax, -p[1])
        })
        var all = pts.filter(function(p) { return Math.hypot(p[1], p[2]) > 0.1 * s }).map(function(p) {
            var sgn = p[2] < 0 ? -1 : 1
            return {id: p[1], iq: sgn * p[2], psiD: p[3], psiQ: sgn * p[4]}
        })
        var qPts = all.filter(function(p) { return p.iq > 0.1 * s && p.psiQ > 0 })
        if (!(f.lq0 > 0 && f.ld0 > 0) || qPts.length < 3 || !(dMax > 0.1 * s)) {
            return null
        }
        var fitQ = function(ik) {
            var rows = []
            qPts.forEach(function(p) {
                // The cross terms of psi-d are in 1 / Lq0 as well, with Lq0 of the last pass
                var u = p.id / s, c = p.psiQ * (p.psiQ + f.lq0 * p.iq) / (4 * s)
                rows.push({x: [1, kneeCurrent(ik, p.iq) / s, u, u * u], y: p.iq / p.psiQ,
                              w: Math.pow(p.psiQ * p.psiQ / p.iq, 2)},
                          {x: [0, 0, -c, -2 * u * c], y: p.psiD - ldAt(f, p.id) * p.id, w: 1})
            })
            var cq = wls(rows)
            // The configuration holds Ixx with Lq falling with id^2
            if (cq && cq[3] < 0) {
                rows.forEach(function(r) { r.x.pop() })
                cq = wls(rows)
            }
            // Below 0.9 Iq the change of psi-q with iq stays clear of zero at high current
            if (!cq || !(cq[0] > 0) || ik * cq[1] / (cq[0] * s) >= 0.9) {
                return null
            }
            var cost = 0
            rows.forEach(function(r) {
                var e = r.y
                r.x.forEach(function(x, j) { e -= x * cq[j] })
                cost += r.w * e * e
            })
            return {cost: cost, ik: ik, lq0: 1 / cq[0], iqInv: cq[1] / (cq[0] * s), ixInv: cq[2] / (cq[0] * s),
                ixxInv2: cq.length > 3 ? cq[3] / (cq[0] * s * s) : 0}
        }
        // Negative id only, where MTPA, field weakening and the observer run
        var fitD = function() {
            var rows = []
            all.forEach(function(p) {
                var r = p.psiD - crossD(f, p.psiQ, p.iq, p.id)
                if (p.id < -0.1 * dMax && r * p.id > 0) {
                    rows.push({x: [1, p.id / s], y: p.id / r, w: Math.pow(r * r / p.id, 2)})
                }
            })
            var cd = rows.length > 2 ? wls(rows) : null
            // Motors where only positive id saturates leave Id off, as on the negative side it would raise Ld
            if (cd && cd[1] < 0) {
                rows.forEach(function(r) { r.x.pop() })
                cd = wls(rows)
            }
            if (cd && cd[0] > 0) {
                f.ld0 = 1 / cd[0]
                f.idInv = cd.length > 1 ? cd[1] / (cd[0] * s) : 0
            }
        }
        // The fit to psi-q takes psi-d at Ld, so Ld is fitted first, without the cross terms that the
        // d axis does not have, and both run again with the terms of the pass before
        fitD()
        for (var pass = 0; pass < 3; pass++) {
            // Ik in steps of 1 % of the largest current up to 1.5 times it, then of 0.1 % around the best
            var best = null
            var better = function(ik) {
                var r = fitQ(ik)
                if (r && (!best || r.cost < best.cost)) {
                    best = r
                }
            }
            for (var k = 0; k <= 150; k++) {
                better(0.01 * s * k)
            }
            if (!best) {
                return null
            }
            var ik0 = best.ik
            for (k = -9; ik0 > 0 && k <= 9; k++) {
                better(ik0 + 0.001 * s * k)
            }
            f.lq0 = best.lq0
            f.iqInv = best.iqInv
            f.ixInv = best.ixInv
            f.ixxInv2 = best.ixxInv2
            f.ik = best.iqInv > 0 ? best.ik : 0

            fitD()
        }
        return f
    }

    // The largest flux error of model f at the points, against the largest flux change
    function satError(f) {
        var err = 0, ref = 0
        pts.forEach(function(p) {
            var m = modelAt(f, p[1], p[2])
            err = Math.max(err, Math.hypot(m[0] - p[3], m[1] - p[4]))
            ref = Math.max(ref, Math.hypot(p[3], p[4]))
        })
        return ref > 0 ? err / ref : NaN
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
        if (op === opSat) {
            if (!satFit || !mMcConf.hasParam("foc_sat_iq")) {
                return []
            }
            var sp = satParams(satFit)
            var now = function(n) { return mMcConf.getParamDouble(n) }
            var l = 0.5 * (satFit.lq0 + satFit.ld0)
            // Keep the time constant L / Kp of the current controller, as the motor detection sets it
            var list = [
                ["foc_motor_l", l, "µH", 2, false, now("foc_motor_l")],
                ["foc_motor_ld_lq_diff", satFit.lq0 - satFit.ld0, "µH", 2, false, now("foc_motor_ld_lq_diff")],
                ["foc_current_kp", now("foc_current_kp") * l / now("foc_motor_l"), "", 4, false, now("foc_current_kp")],
                ["foc_sat_iq", sp.iq, "A", 1, false, now("foc_sat_iq")],
                ["foc_sat_ik", sp.ik, "A", 1, false, now("foc_sat_ik")],
                ["foc_sat_id", sp.id, "A", 1, false, now("foc_sat_id")],
                ["foc_sat_ix", sp.ix, "A", 1, false, now("foc_sat_ix")],
                ["foc_sat_ixx", sp.ixx, "A", 1, false, now("foc_sat_ixx")],
                ["foc_sat_comp_mode", satBits() | satCompModel, "", 0, true, satBits()]
            ]
            // MTPA then runs with the model
            if (mtpaOn()) {
                list.push(["foc_mtpa_mode", mtpaIqMeasured, "", 0, true, mMcConf.getParamEnum("foc_mtpa_mode")])
            }
            return list
        }
        if (op === opFlux) {
            var r = mMcConf.getParamDouble("foc_motor_r")
            var rm = fluxR()
            if (!(res.percent >= 35 && res.percent <= 255 && res.drop >= 0 && res.drop <= 0.95 && res.deadUs > 0 &&
                  res.deadUs < 2 && rm > 0 && rm <= 1000 && rm > 0.125 * r && rm < 1.25 * r)) {
                return []
            }
            // Keep the current loop bandwidth Ki / R
            var ki = mMcConf.getParamDouble("foc_current_ki") * rm / r
            return [
                ["foc_motor_r", rm, "mΩ", 2, false, r],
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
        return p[0] === "foc_motor_r" ? (v * 1e3).toFixed(2) : p[2] === "µH" ? (v * 1e6).toFixed(p[3]) :
                p[0] === "foc_sat_comp_mode" ? satNames(v) : p[0] === "foc_mtpa_mode" ? mtpaName(v) : Number(v).toFixed(p[3])
    }


    // With wait it returns once the controller has the configuration, so that the next calibration starts from it
    function applyConfig(changes, wait) {
        changes.forEach(function(p) {
            if (p[0] === "foc_lc_hfi_invert") {
                mMcConf.updateParamBool(p[0], p[1] !== 0, null)
            } else if (p[0] === "foc_sat_comp_mode") {
                mMcConf.updateParamInt(p[0], p[1], null)
            } else if (p[4]) {
                mMcConf.updateParamEnum(p[0], p[1], null)
            } else {
                mMcConf.updateParamDouble(p[0], p[1], null)
            }
        })
        if (wait) {
            mCommands.setMcconfAck(true)
        } else {
            mCommands.setMcconf(true)
        }
        status.text = "Wrote " + changes.length + " parameters to the motor configuration"
        updateTable()
    }

    function row(name, measured, configured) {
        return [name, measured, configured]
    }

    // Which limit or idle check ended the calibration, see WHY_ in code.c
    // The observer takes the voltage at the phases where the firmware uses its phase filters
    function phaseFilters() {
        return mMcConf.getParamBool("foc_phase_filter_enable") && mMcConf.getParamDouble("foc_phase_filter_max_erpm") > 0
    }

    // The resistance that goes with the voltage that the observer takes
    function fluxR() {
        return res.rPhases > 0 && phaseFilters() ? res.rPhases : res.r
    }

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
            " The rotor did not come to rest within 0.75 s after a sequence: " + a + " ERPM at the end, up to " + b + " ERPM.",
            " The rotor turned " + a + "° during a ray, where up to " + b + "° is corrected. Lock the rotor or lower the motor current.",
            " The rotor turned " + a + "° during a ray beyond what the current turned it, where up to " + b + "° is allowed," +
                " as by cogging. Lock the rotor."
        ][r.why] || ""
    }

    function updateTable() {
        satFit = op === opSat && res && res.code === 0 ? fitSat() : null
        mtpaFit = satFit ? mtpaGain(satFit) : null
        configChanges = changesFrom()
        plot.requestPaint()
        resultRows = []
        resultNote = ""
        if (!res) {
            return
        }
        var rows = []
        var s = ""
        if (op === opSat) {
            var sp = satFit ? satParams(satFit) : null
            var amps = function(v) { return v == null ? "" : v === 0 ? "Off" : v.toFixed(1) }
            var cfg = function(n) { return mMcConf.hasParam(n) ? amps(mMcConf.getParamDouble(n)) : "" }
            var l = pulseL()
            var uh = function(v) { return v == null ? "" : (v * 1e6).toFixed(1) }
            rows.push(row("Lq0 (µH)", uh(satFit && satFit.lq0), uh(l.lq)))
            rows.push(row("Ld0 (µH)", uh(satFit && satFit.ld0), uh(l.ld)))
            rows.push(row("Iq (A)", amps(sp && sp.iq), cfg("foc_sat_iq")))
            rows.push(row("Knee Ik (A)", amps(sp && sp.ik), cfg("foc_sat_ik")))
            rows.push(row("Id (A)", amps(sp && sp.id), cfg("foc_sat_id")))
            rows.push(row("Ix (A)", amps(sp && sp.ix), cfg("foc_sat_ix")))
            rows.push(row("Ixx (A)", amps(sp && sp.ixx), cfg("foc_sat_ixx")))
            rows.push(row("Used for", sp ? satNames(satBits() | satCompModel) : "", satNames(satBits())))
            var mtpaKnown = mMcConf.hasParam("foc_mtpa_mode")
            if (mtpaKnown) {
                rows.push(row("MTPA", mtpaOn() ? "On" : "", mMcConf.getParamEnum("foc_mtpa_mode") !== 0 ? "On" : "Off"))
            }
            var pct = function(x) { return (x * 100).toFixed(1) + " %" }
            if (res.code === 0) {
                s += "Peak currents " + res.peaks.map(function(x) { return x.toFixed(0) }).join(", ") + " A and ramps of " +
                        res.ramps.map(function(x) { return x.toFixed(1) }).join(", ") + " ms on the q axis, the 45° ray and the d axis." +
                        " The rotor turned up to " + res.motion.toFixed(1) + "° during a ray, which is corrected." +
                        " Largest flux error at the points: " + (satFit ? pct(satError(satFit)) + " with the measured model, " : "") +
                        pct(satError(configSat())) + " with the configured one." +
                        (satFit ? "" : " The points did not fit the model.") +
                        (mtpaFit && mtpaKnown ? " " + mtpaText(mtpaFit) : "")
            }
            s += limitText(res)
        } else if (op === opFlux) {
            var cf = configFlux()
            var ok = res.code === 0
            rows.push(row("Resistance (mΩ)", ok ? (fluxR() * 1e3).toFixed(2) : "", (mMcConf.getParamDouble("foc_motor_r") * 1e3).toFixed(2)))
            rows.push(row("Dead time (µs)", ok ? res.deadUs.toFixed(3) : "", mMcConf.getParamDouble("foc_dt_us").toFixed(3)))
            rows.push(row("Lq at low current (%)", ok ? res.percent.toFixed(0) : "", mMcConf.getParamDouble("foc_flux_lq").toFixed(0)))
            rows.push(row("Lq drop", ok ? res.drop.toFixed(3) : "", mMcConf.getParamDouble("foc_flux_drop").toFixed(3)))
            rows.push(row("Observer", ok ? "Saturated flux" : "", mMcConf.getParamEnum("foc_observer_type") === observerFlux ? "Saturated flux" : "Other"))
            s = "Swing current " + res.current.toFixed(1) + " A, peak " + res.peak.toFixed(1) + " A" +
                    (res.measured ? "" : ", without the q axis ramps: the response was small, so the values are estimates") +
                    ". Lq secant " + (res.secLow * 1e6).toFixed(1) + " µH at 30 % and " + (res.secHigh * 1e6).toFixed(1) +
                    " µH at 70 % of the current, pulse Lq " + (res.lq * 1e6).toFixed(1) + " µH." +
                    (ok && res.rPhases > 0 ? " Resistance " + (res.rPhases * 1e3).toFixed(2) + " mΩ from the voltage at the phases and " +
                        (res.r * 1e3).toFixed(2) + " mΩ with the bridge, " + (phaseFilters() ? "the first as the observer takes the" +
                        " voltage at the phases below " + mMcConf.getParamDouble("foc_phase_filter_max_erpm").toFixed(0) + " ERPM." :
                        "the second as the phase filters are off.") : "") + limitText(res)
        } else {
            var c = configLcHfi()
            var good = res.code === 0
            var f = function(v, d) { return good ? Number(v).toFixed(d) : "" }
            rows.push(row("Pole inverted", good ? (res.invert ? "Yes" : "No") : "", c.invert ? "Yes" : "No"))
            rows.push(row("d current bias (%)", f(res.bias, 0), c.bias.toFixed(0)))
            rows.push(row("Least d current (%)", f(res.floor, 0), c.floor.toFixed(0)))
            rows.push(row("Scan current (A)", f(res.current, 1), c.current.toFixed(1)))
            rows.push(row("Load current (A)", f(res.load, 1), c.load.toFixed(1)))
            rows.push(row("Cross response, linear (%)", f(res.cross0, 2), c.cross0.toFixed(2)))
            rows.push(row("Cross response, square (%)", f(res.cross1, 2), c.cross1.toFixed(2)))
            rows.push(row("Slots (%)", f(res.slot, 2), c.slot.toFixed(2)))
            rows.push(row("Sensor mode", good ? "LC-HFI" : "", mMcConf.getParamEnum("foc_sensor_mode") === sensorModeLcHfi ? "LC-HFI" : "Other"))
            s = "Saliency " + (res.saliency * 100).toFixed(1) + " %, SNR " + res.snr.toFixed(1) +
                    ", pole at " + res.angle.toFixed(0) + "°, peak current " + res.peak.toFixed(1) + " A" +
                    (good ? ", measured at " + res.places + " rotor angles" : "") + "." + limitText(res)
        }
        resultRows = rows
        resultNote = (s + triesText()).trim()
    }

    // Flux Q, Lq and Flux D of the saturation model: the points of each ray, and the measured and the configured
    // model along the rays. The q axis plots leave out the d axis, where iq is zero.
    function satPlot(tab) {
        var series = []
        var sinA = [0, Math.SQRT1_2, 1]
        var mine = op === opSat && res && res.code === 0
        var tops = mine ? res.peaks : sinA.map(function() { return mMcConf.getParamDouble("l_current_max") })
        var rays = tab < 2 ? [0, 1] : [0, 1, 2]
        var xy = function(id, iq, psiD, psiQ) {
            return tab === 0 ? [iq, psiQ * 1e3] : tab === 1 ? [iq, psiQ / iq * 1e6] : [Math.hypot(id, iq), psiD * 1e3]
        }
        if (mine) {
            rays.forEach(function(j) {
                var meas = pts.filter(function(p) { return p[0] === j && (tab !== 1 || Math.abs(p[2]) > 0.1 * tops[j]) })
                series.push({name: rayNames[j], color: plotColors[[0, 3, 4][j]], dots: true,
                             pts: meas.map(function(p) { return xy(p[1], p[2], p[3], p[4]) })})
            })
        }
        var curve = function(f, name, color, dash) {
            rays.forEach(function(j, n) {
                var out = []
                for (var k = tab === 2 ? 0 : -40; k <= 40; k++) {
                    var i = tops[j] * k / 40
                    var id = -Math.abs(i) * sinA[j], iq = i * Math.sqrt(1 - sinA[j] * sinA[j])
                    var m = modelAt(f, id, iq)
                    out.push(xy(id, iq, m[0], m[1]))
                }
                series.push({name: n === 0 ? name : "", pts: out, color: color, line: true, dash: dash})
            })
        }
        if (satFit) {
            curve(satFit, "Model, measured", plotColors[1], false)
        }
        curve(configSat(), "Model, configured", plotColors[2], true)
        return {series: series, xLabel: tab === 2 ? "Current along the ray (A)" : "Iq (A)",
                yLabel: ["ψq (mWb)", "Lq secant (µH)", "ψd change (mWb)"][tab], fromZero: tab !== 1,
                note: tab === 2 ? "The change of ψd from the magnet flux, of the saturation model" : "Lq of the saturation model, at the angles of the rays"}
    }

    // Plot data of a tab: Flux Q, Lq, Flux D, Cross Response, Saliency
    function plotData(tab) {
        var series = []
        var note = ""
        if (tab === 2 || (tab < 2 && op === opSat)) {
            return satPlot(tab)
        }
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
                out.push(tab === 3 ? [x * top, x * (c0 + c1 * Math.abs(x))] : [x * top, NaN])
            }
            return out
        }
        if (op === opLcHfi && pts.length > 0 && res) {
            var p2 = []
            pts.forEach(function(p) {
                var i = p[0] * res.load * res.span
                if (tab === 3) {
                    p2.push([i, p[1] * 100], [-i, -p[1] * 100])
                } else {
                    p2.push([i, p[2] * 100], [-i, p[2] * 100])
                }
            })
            series.push({name: "Measured", pts: p2, color: plotColors[0], dots: true})
            if (tab === 4) {
                series.push({name: "At rest", pts: [[0, res.saliency * 100]], color: plotColors[3], dots: true})
            }
        }
        if (tab === 3) {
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
        return {series: series, xLabel: "Iq (A)", yLabel: tab === 3 ? "Cross response (%)" : "Saliency (%)", note: note, fromZero: true}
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
            ctx.fillText(running ? qsTr("Waiting for data") : qsTr("Run a calibration to see its plots"), w / 2, h / 2)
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
        ctx.fillStyle = card
        ctx.strokeStyle = cardEdge
        ctx.lineWidth = 1
        ctx.fillRect(w - r - 198, t + 2, 196, named.length * 16 + 6)
        ctx.strokeRect(w - r - 197.5, t + 2.5, 195, named.length * 16 + 5)
        ctx.lineWidth = 2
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
            ctx.fillStyle = ink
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
        if (setupCal) {
            stepTimer.start()
        }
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

            if (str.startsWith("temp ")) {
                // The suggestion is selected when the first reading comes in
                var first = isNaN(tempRes)
                tempRes = v[0]
                tempNow = v[1]
                if (first && setupDialog.visible && tempGuess >= 0) {
                    tempType = tempGuess
                }
            } else if (str.startsWith("run ")) {
                tryNow = v[1] || 0
                scaleNow = v[2] || 1
                status.text = op === opFlux ? (fluxStages[v[0]] || "Measuring") :
                        op === opSat ? "Measuring along the " + rayNames[v[0]] : "LC-HFI sequence " + (v[0] + 1)
            } else if (str === "busy") {
                status.text = "A calibration is already running"
                running = false
                if (setupCal) {
                    setStep(setupStep, 3, status.text)
                    setupEnd(qsTr("Setup stopped at %1").arg(setupSteps[setupStep][0]))
                }
            } else if (str.startsWith("end ")) {
                var code = v[1]
                tryNow = v[3] || 0
                scaleNow = v[4] || 1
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
                        why: v[16], whyA: v[17], whyB: v[18], whyC: v[19], rPhases: v[20]}
                } else if (v.length >= 15 && v[0] === opSat) {
                    res = {code: v[1], current: v[2], align: v[3], k: v[4], motion: v[5], peaks: v.slice(6, 9),
                        ramps: v.slice(9, 12), ld: v[12], lq: v[13], bus: v[14], why: v[15], whyA: v[16], whyB: v[17], whyC: v[18]}
                } else if (v.length >= 19 && v[0] === opLcHfi) {
                    res = {code: v[1], invert: v[2] !== 0, bias: v[3], floor: v[4], load: v[5], current: v[6], cross0: v[7],
                        cross1: v[8], slot: v[9], angle: v[10], peak: v[11], snr: v[12], saliency: v[13], span: v[14],
                        places: v[15], ld: v[16], lq: v[17], bus: v[18], why: v[19], whyA: v[20], whyB: v[21],
                        whyC: v[22]}
                }
                var why = res ? limitText(res) : ""
                if (why) {
                    status.text += "." + why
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
