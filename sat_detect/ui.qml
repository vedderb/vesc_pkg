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
    // The saturation model fitted to the points, see startSatFit, and what MTPA gains with it, see mtpaGain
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

    // The heating of the winding at the motor current limit in K/s. From a large motor that takes 450 A in practice
    // and that the heating test measured at 0.321 K/s at 154.9 A.
    readonly property real heatRate: 2.7
    // The power loss of the detection before the heating test, which any motor takes
    readonly property real heatLoss: 20
    // [current, rise] of the heating test as it runs, and its result, see heat-run in the script
    property var heatNow: []
    property var heatRes: null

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

    // The battery types of the firmware with their cell voltages, the input voltage and the limits of the input
    // current of the hardware from temp-info, and the configured start of the cutoff
    readonly property var batteryTypes: [
        [qsTr("Li-ion"), 3.0, 4.2],
        [qsTr("LiFePO4"), 2.6, 3.6],
        [qsTr("Lead acid"), 2.1, 2.36]
    ]
    readonly property int batteryLead: 2
    property real inputV: NaN
    property var inputLimits: [-5000, 5000]
    property real cutStart: 0

    // The steps of the full setup as [name, state, note], with state 0 waiting, 1 running, 2 done, 3 failed and 4
    // left out, and the step that runs, -1 when none does
    property var setupSteps: []
    property int setupStep: -1
    readonly property int stepTemp: 0
    readonly property int stepFirst: 1
    readonly property int stepHeat: 2
    readonly property int stepDetect: 3
    readonly property int stepFlux: 4
    readonly property int stepSat: 5
    readonly property int stepLcHfi: 6
    readonly property int stepBattery: 7
    property var setupArgs: null
    // The step waits for its calibration, which finish ends
    property bool setupCal: false
    readonly property bool busy: running || setupStep >= 0 || satJob !== null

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

                // The fit of the saturation model takes a while, and runs again only with Fit again, after the flux
                // linkage or the inductances in the motor configuration changed
                RowLayout {
                    Layout.fillWidth: true
                    visible: satJob !== null || (op === opSat && res !== null && res.code === 0 && !running)
                    spacing: 8

                    ProgressBar {
                        Layout.fillWidth: true
                        visible: satJob !== null
                        from: 0
                        to: 1
                        value: satProgress
                    }

                    Item {
                        Layout.fillWidth: true
                        visible: satJob === null
                    }

                    Button {
                        text: qsTr("Fit again")
                        flat: true
                        enabled: !container.busy
                        onClicked: {
                            startSatFit()
                            updateTable()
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
        acceptEnabled: cellsCheck.checked
        onAboutToShow: {
            tempRes = NaN
            tempNow = NaN
            inputV = NaN
            cutStart = mMcConf.getParamDouble("l_battery_cut_start")
            tempType = mMcConf.getParamEnum("m_motor_temp_sens_type")
            batteryBox.currentIndex = mMcConf.getParamEnum("si_battery_type")
            cellsBox.realValue = mMcConf.getParamInt("si_battery_cells")
            inMaxBox.realValue = mMcConf.getParamDouble("l_in_current_max")
            inMinBox.realValue = mMcConf.getParamDouble("l_in_current_min")
            cellsCheck.checked = false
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
                               "which also sets the current limits and the controller gains. A heating test before that " +
                               "finds the current that the motor takes. Then the Flux Observer and Saturation Model " +
                               "calibrations run, and LC-HFI when chosen. Each result is written before the next step, " +
                               "and a failed calibration is left out.")
                }

                SectionHeader { text: qsTr("Motor") }

                Hint {
                    text: qsTr("The motor should be cold. The heating test turns a current for up to 2 minutes and warms the " +
                               "winding by a few degrees. The motor current limit that it sets is for bursts of about half " +
                               "a minute, so the motor needs a temperature limit.")
                }

                CheckBox {
                    id: lossCheck
                    Layout.fillWidth: true
                    text: qsTr("Set the power loss by hand, without the heating test")
                }

                ComboBox {
                    id: motorBox
                    visible: lossCheck.checked
                    Layout.fillWidth: true
                    model: container.motorTypes.map(m => m[0])
                    currentIndex: 2
                    onActivated: function(index) { lossBox.realValue = container.motorTypes[index][1] }
                }

                LabeledSpinBox {
                    id: lossBox
                    visible: lossCheck.checked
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
                    visible: lossCheck.checked
                    text: qsTr("The motor current limit is set to where the resistance of the motor loses this much, " +
                               "within what the controller allows.")
                    color: container.muted
                    font.pointSize: 10
                }

                SectionHeader { text: qsTr("Battery") }

                ComboBox {
                    id: batteryBox
                    Layout.fillWidth: true
                    model: container.batteryTypes.map(b => b[0])
                    onActivated: cellsBox.realValue = container.guessCells()
                    onCurrentIndexChanged: cellsCheck.checked = false
                }

                LabeledSpinBox {
                    id: cellsBox
                    Layout.fillWidth: true
                    label: qsTr("Cells in series")
                    decimals: 0
                    realFrom: 1
                    realTo: 255
                    onRealValueChanged: cellsCheck.checked = false
                }

                Hint {
                    text: container.cellsHint()
                    color: container.muted
                    font.pointSize: 10
                }

                Hint {
                    visible: container.inputV < container.cutStart
                    text: qsTr("The input voltage is below the configured battery cutoff of %1 V, which limits the " +
                               "current of the setup. Use a charged battery, a higher supply voltage or a lower cutoff.")
                            .arg(container.cutStart.toFixed(1))
                    color: Utility.getAppHexColor("warningText")
                }

                // Too many damaged batteries come from a number of cells that nobody looked at
                CheckBox {
                    id: cellsCheck
                    Layout.fillWidth: true
                    text: qsTr("The battery has %1 cells in series").arg(cellsBox.realValue)
                }

                // The detection takes 0 A as the default of the firmware, so 0 is left out
                LabeledSpinBox {
                    id: inMaxBox
                    Layout.fillWidth: true
                    label: qsTr("Battery current max")
                    decimals: 1
                    realFrom: 0.1
                    realTo: container.inputLimits[1]
                    realStepSize: 5
                    suffix: " A"
                }

                LabeledSpinBox {
                    id: inMinBox
                    Layout.fillWidth: true
                    label: qsTr("Battery current regen")
                    decimals: 1
                    realFrom: container.inputLimits[0]
                    realTo: -0.1
                    realStepSize: 5
                    suffix: " A"
                }

                Hint {
                    text: qsTr("The currents that the battery and its BMS allow, divided by the number of motor controllers.")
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
        onTriggered: setupStep === stepHeat && heatRes ? setupHeatDone() : setupCal ? setupCalDone() : setupRun()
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
        satTimer.stop()
        satJob = null
        satBase = null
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
        if (setupStep === stepHeat && heatNow.length === 2) {
            d.push(heatNow[0] > 0 ? qsTr("%1 A, %2 K warmer").arg(heatNow[0].toFixed(1)).arg(heatNow[1].toFixed(1)) :
                                    qsTr("cooling, %1 K left").arg(heatNow[1].toFixed(1)))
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
        var disabled = 8 // Not the last one, as newer firmware has types after it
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

    // The configured number when the input voltage fits it, else the guess of the setup wizard of VESC Tool
    function guessCells() {
        var type = batteryBox.currentIndex, vMin = batteryTypes[type][1], vMax = batteryTypes[type][2]
        var cells = mMcConf.getParamInt("si_battery_cells")
        if (isNaN(inputV) || (inputV >= cells * vMin && inputV <= cells * vMax)) {
            return cells
        }
        return type === 0 && inputV > 39 && inputV < 51 ? 12 : Math.max(1, Math.ceil(inputV / vMax))
    }

    function cellsHint() {
        if (isNaN(inputV)) {
            return tempRead.running ? qsTr("Reading the input voltage") : qsTr("No input voltage from the script.")
        }
        var b = batteryTypes[batteryBox.currentIndex], lo = Math.ceil(inputV / b[2]), hi = Math.floor(inputV / b[1])
        return qsTr("The input has %1 V, which is %2 V per cell.").arg(inputV.toFixed(1)).arg((inputV / cellsBox.realValue).toFixed(2)) +
                (lo <= hi ? " " + qsTr("A battery with that voltage has %1 cells.").arg(lo === hi ? lo : lo + qsTr(" to ") + hi) : "")
    }

    function setStep(k, state, note) {
        var s = setupSteps.slice()
        s[k] = [s[k][0], state, note]
        setupSteps = s
    }

    function runSetup() {
        var hand = lossCheck.checked
        // The heating test finds the loss and the first detection the ERPM, when they are not set by hand
        setupArgs = {temp: tempType, loss: lossBox.realValue, erpm: motorTypes[motorBox.currentIndex].slice(2),
                     battery: batteryBox.currentIndex, cells: Math.round(cellsBox.realValue), inMin: inMinBox.realValue,
                     inMax: inMaxBox.realValue}
        setupSteps = [[qsTr("Temperature sensor"), 0, ""], [qsTr("Detection at %1 W").arg(heatLoss), hand ? 4 : 0, ""],
                      [qsTr("Heating test"), hand ? 4 : 0, ""], [qsTr("Motor detection"), 0, ""],
                      [calNames[opFlux], 0, ""], [calNames[opSat], 0, ""], [calNames[opLcHfi], lcHfiBox.checked ? 0 : 4, ""],
                      [qsTr("Battery"), 0, ""]]
        setupStep = 0
        setupCal = false
        heatRes = null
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
        if (k === stepTemp) {
            setupTemp()
        } else if (k === stepFirst || k === stepDetect) {
            if (!setupDetect(k)) {
                return
            }
        } else if (k === stepHeat) {
            startHeat()
            return
        } else if (k === stepBattery) {
            setupBattery()
        } else {
            setupCal = true
            start([opFlux, opSat, opLcHfi][k - stepFlux])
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
        for (var n = 0; n < 20 && setupStep === stepTemp; n++) {
            tempNow = NaN
            sendCode("(temp-info)")
            Utility.sleepWithEventLoop(250)
            if (!isFinite(tempAt(t, tempRes)) || Math.abs(tempNow - tempAt(t, tempRes)) < 1) {
                break
            }
        }
        if (setupStep === stepTemp) {
            setStep(stepTemp, 2, tempNames()[t] + (isFinite(tempNow) && isFinite(tempAt(t, tempRes)) ? ", " + tempNow.toFixed(1) + " °C" : ""))
        }
    }

    // Step k is the detection before the heating test or the one that sets the limits
    function setupDetect(k) {
        var first = k === stepFirst
        var r = ""
        for (var t = 1; t <= 3 && setupStep === k; t++) {
            status.text = qsTr("Detecting the motor") + (t > 1 ? ", " + qsTr("try %1").arg(t) : "")
            r = Utility.detectAllFoc(VescIf, false, first ? heatLoss : setupArgs.loss, setupArgs.inMin, setupArgs.inMax,
                                     setupArgs.erpm[0], setupArgs.erpm[1])
            if (r.startsWith("Success!")) {
                break
            }
        }
        if (setupStep !== k) {
            return false
        }
        if (!r.startsWith("Success!")) {
            setStep(k, 3, r.replace("Detection failed. Reason:\n", ""))
            setupEnd(qsTr("Setup stopped: the motor detection failed"))
            return false
        }
        var get = n => mMcConf.getParamDouble(n)
        // The detection leaves the start as it was, and the next write would then show that the firmware truncated it
        mMcConf.updateParamDouble("foc_sl_erpm_start", Math.min(get("foc_sl_erpm_start"), 0.9 * get("foc_sl_erpm")), null)
        if (first) {
            // The ERPM where the back-EMF is 0.42 and 2.4 V, within those of the motor types. These voltages are
            // about what the motor types have on typical motors.
            var erpm = 60 / (2 * Math.PI * get("foc_motor_flux_linkage"))
            setupArgs.erpm = [clip(0.42 * erpm, 300, 1400), clip(2.4 * erpm, 2000, 4000)]
        }
        setStep(k, 2, qsTr("R %1 mΩ, L %2 µH, λ %3 mWb, %4 A").arg((get("foc_motor_r") * 1e3).toFixed(2))
                .arg((get("foc_motor_l") * 1e6).toFixed(2)).arg((get("foc_motor_flux_linkage") * 1e3).toFixed(3))
                .arg(get("l_current_max").toFixed(0)))
        return true
    }

    function startHeat() {
        lastSeq = 0
        stopping = false
        op = 0
        heatNow = []
        running = true
        status.text = qsTr("Heating the winding")
        sendCode("(start-heat)")
    }

    // Sets the loss of the next detection so that the winding heats at heatRate with the motor current limit. The
    // hardware can limit it to less.
    function setupHeatDone() {
        if (setupStep !== stepHeat) {
            return
        }
        var h = heatRes
        var full = h ? h.current * Math.sqrt(heatRate / h.rate) : 0
        if (!h || h.code !== 0 || !(h.r > 0) || (!h.clear && full < h.most)) {
            setStep(stepHeat, 3, !h ? status.text : h.code !== 0 ? codes[h.code] :
                    qsTr("The resistance did not rise clearly up to %1 A").arg(h.current.toFixed(0)))
            setupEnd(qsTr("Setup stopped at the heating test. The power loss can be set by hand."))
            return
        }
        var limit = Math.min(full, h.most)
        setupArgs.loss = 1.5 * limit * limit * h.r
        var note = (h.clear ? qsTr("%1 K/s at %2 A") : qsTr("Less than %1 K/s at %2 A")).arg(h.rate.toFixed(3)).arg(h.current.toFixed(0)) +
                ", " + qsTr("limit %1 A and %2 W").arg(limit.toFixed(0)).arg(setupArgs.loss.toFixed(0)) +
                (full > h.most ? ", " + qsTr("which is that of the controller") : "") + "."
        var estimate = tempNames().findIndex(n => n.indexOf("Estimate") >= 0)
        var none = !isFinite(tempAt(setupArgs.temp, 1e4))
        if (estimate >= 0 && setupArgs.temp !== estimate && (none || (h.clear && h.sensor < 0.25 * h.rate))) {
            note += " " + (none ? qsTr("Without a temperature sensor nothing limits the heat of the winding.") :
                                  qsTr("The temperature sensor did not follow the winding.")) +
                    " " + qsTr("The sensor type %1 does it from the resistance.").arg(tempNames()[estimate])
        }
        setStep(stepHeat, 2, note)
        setupStep++
        setupRun()
    }

    // Last, as the cutoff would limit the current of the other steps on a bench supply with less voltage than the
    // battery. The detection has written the currents.
    function setupBattery() {
        status.text = qsTr("Setting the battery")
        mMcConf.updateParamEnum("si_battery_type", setupArgs.battery, null)
        mMcConf.updateParamInt("si_battery_cells", setupArgs.cells, null)
        var note = setupArgs.cells + "S " + batteryTypes[setupArgs.battery][0]
        if (setupArgs.battery === batteryLead) {
            // VESC Tool has no cutoff for it
            mCommands.setMcconfAck(true)
            setStep(stepBattery, 2, note + ", " + qsTr("cutoff not changed"))
        } else if (Utility.setBatteryCutCanFromCurrentConfig(VescIf, [], true)) {
            setStep(stepBattery, 2, note + ", " + qsTr("cutoff %1 to %2 V").arg(mMcConf.getParamDouble("l_battery_cut_start").toFixed(1))
                    .arg(mMcConf.getParamDouble("l_battery_cut_end").toFixed(1)))
        } else {
            setStep(stepBattery, 3, qsTr("Could not write the battery cutoff"))
        }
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

    // [psi-d, psi-q] of model f, with psi-d the change from the flux linkage
    function modelAt(f, id, iq) {
        var m = satAt(f, id, iq)
        return [m.psiD, m.psiQ]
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
            var m = satAt(f, id, iq)
            var l = lambda - m.psiX + 2 * m.ldq * iq
            var next = 0.5 * (id + mtpaFormula(l, m.lq - m.ldd, m.lqq - m.ld, ik))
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

    // The saturation model in the configuration, or null when the firmware does not have it
    function configSat() {
        return satConfigModel()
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

    /*
     * Starts the fit of the saturation model to the points, see satFitStart, which satTimer runs a part at a time so
     * that the UI stays responsive. The negative polarity is mirrored to positive iq. Each polarity of each ray is
     * a ray of its own for the slopes of the flux, in the order of the points: the bins of the positive polarity
     * and then those of the negative one. The inductances that the current controllers are tuned for are those
     * of the motor detection in the configuration. The model has its own Lq0 and Ld0, the best fit over all
     * currents, as with those from short pulses at low current it missed the flux by 8 % on a QS128.
     */
    function startSatFit() {
        satTimer.stop()
        satJob = null
        satBase = null
        if (op !== opSat || !res || res.code !== 0) {
            return
        }
        var l = pulseL()
        var angles = [0, 45, 90]
        var all = [], rays = [], ray = null, s = 0, dMax = 0, flux = 0
        pts.forEach(function(p) {
            var sgn = p[2] < 0 ? -1 : 1
            var q = {id: p[1], iq: sgn * p[2], psiD: p[3], psiQ: sgn * p[4]}
            var r = Math.sqrt(q.id * q.id + q.iq * q.iq)
            all.push(q)
            s = Math.max(s, r)
            dMax = Math.max(dMax, -q.id)
            flux = Math.max(flux, Math.sqrt(q.psiD * q.psiD + q.psiQ * q.psiQ))
            if (!ray || ray.j !== p[0] || r < ray.pts[ray.pts.length - 1].r) {
                ray = {j: p[0], angle: angles[p[0]], pts: []}
                rays.push(ray)
            }
            ray.pts.push({r: r, psiD: q.psiD, psiQ: q.psiQ})
        })
        if (!(dMax > 0.1 * s)) {
            return
        }
        var lambda = mMcConf.getParamDouble("foc_motor_flux_linkage")
        // The flux linkage only scales the fit
        satJob = satFitStart(all, rays, lambda > 0 ? lambda : flux, l.lq, l.ld, false)
        if (satJob) {
            satProgress = 0
            satTimer.start()
        }
    }

    // The fit runs a part at a time
    property var satJob: null
    property real satProgress: 0
    // The fitted model, or null
    property var satBase: null

    Timer {
        id: satTimer
        interval: 5
        repeat: true
        onTriggered: {
            if (!satJob) {
                stop()
                return
            }
            var done = satFitStep(satJob, 30)
            satProgress = satJob.progress
            if (done) {
                stop()
                satBase = satJob.result
                satJob = null
                updateTable()
                // The setup writes the result once the fit is done
                if (setupCal) {
                    stepTimer.start()
                }
            }
        }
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
            if (!satFit || !mMcConf.hasParam("foc_sat_lq0")) {
                return []
            }
            // The motor inductance stays at that of the motor detection, at zero current, which the current
            // controllers are tuned for
            var v = satToConfig(satFit)
            var list = satParamNames.map(function(n, k) {
                return [n, v[k], k < 2 ? "µH" : k === 2 ? "%" : "A", k < 2 ? 2 : 1, false, mMcConf.getParamDouble(n)]
            })
            list.push(["foc_sat_comp_mode", satBits() | satCompModel, "", 0, true, satBits()])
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
        // In the saturation model a current of 0 is off and an inductance of 0 that of the motor inductance, and
        // the floor is a part of Lq0
        if (satParamNames.indexOf(p[0]) >= 0 && (v === 0 || p[2] === "%")) {
            return p[2] === "%" ? (v * 100).toFixed(p[3]) : p[2] === "A" ? "Off" : "Motor L"
        }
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
        satFit = op === opSat && res && res.code === 0 ? satBase : null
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
            var v = satFit ? satToConfig(satFit) : null
            var labels = ["Lq0 (µH)", "Ld0 (µH)", "Lq floor (%)", "Iq (A)", "Iqx (A)", "Ix (A)", "Ixx (A)", "Id (A)", "Idd (A)"]
            satParamNames.forEach(function(n, k) {
                var p = [n, 0, k < 2 ? "µH" : k === 2 ? "%" : "A", 1]
                rows.push(row(labels[k], v ? shown(p, v[k]) : "", mMcConf.hasParam(n) ? shown(p, mMcConf.getParamDouble(n)) : ""))
            })
            rows.push(row("Used for", v ? satNames(satBits() | satCompModel) : "", satNames(satBits())))
            var mtpaKnown = mMcConf.hasParam("foc_mtpa_mode")
            if (mtpaKnown) {
                rows.push(row("MTPA", mtpaOn() ? "On" : "", mMcConf.getParamEnum("foc_mtpa_mode") !== 0 ? "On" : "Off"))
            }
            var pct = function(x) { return (x * 100).toFixed(1) + " %" }
            if (res.code === 0) {
                s += "Peak currents " + res.peaks.map(function(x) { return x.toFixed(0) }).join(", ") + " A and ramps of " +
                        res.ramps.map(function(x) { return x.toFixed(1) }).join(", ") + " ms on the q axis, the 45° ray and the d axis." +
                        " The rotor turned up to " + res.motion.toFixed(1) + "° during a ray, which is corrected." +
                        (satJob ? " Fitting the saturation model." : " Largest flux error at the points: " +
                        (satFit ? pct(satError(satFit)) + " with the measured model" : "") +
                        (configSat() ? (satFit ? ", " : "") + pct(satError(configSat())) + " with the configured one" : "") + "." +
                        (satFit ? "" : " The points did not fit the model.")) +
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
        if (configSat()) {
            curve(configSat(), "Model, configured", plotColors[2], true)
        }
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

        // Legend, in the corner where it covers the least of the series, and see-through as all corners can be taken
        var named = series.filter(function(s) { return s.name })
        var lw = 196, lh = named.length * 16 + 6
        var covered = function(c) {
            var n = 0
            series.forEach(function(s) {
                var pts = s.pts.filter(function(p) { return isFinite(p[0]) && isFinite(p[1]) })
                .map(function(p) { return [px(p[0]) - c[0], py(p[1]) - c[1]] })
                pts.forEach(function(p, i) {
                    // Every 5 pixels to the next point, as a line can cross the legend without a point in it
                    var q = s.line && pts[i + 1] || p
                    var dx = q[0] - p[0], dy = q[1] - p[1]
                    var steps = Math.ceil(Math.sqrt(dx * dx + dy * dy) / 5) || 1
                    for (var k = 0; k < steps; k++) {
                        var x = p[0] + dx * k / steps, y = p[1] + dy * k / steps
                        n += x > 0 && x < lw && y > 0 && y < lh ? 1 : 0
                    }
                })
            })
            return n
        }
        var right = w - r - lw - 2, bottom = h - b - lh - 2
        var corners = [[right, t + 2], [l + 2, t + 2], [right, bottom], [l + 2, bottom]]
        var counts = corners.map(covered)
        var corner = corners[counts.indexOf(Math.min.apply(null, counts))]
        var lx = corner[0], ly = corner[1]
        ctx.fillStyle = card
        ctx.strokeStyle = cardEdge
        ctx.lineWidth = 1
        ctx.globalAlpha = 0.6
        ctx.fillRect(lx, ly, lw, lh)
        ctx.globalAlpha = 1
        ctx.strokeRect(lx + 0.5, ly + 0.5, lw - 1, lh - 1)
        ctx.lineWidth = 2
        ly += 12
        named.forEach(function(s) {
            ctx.strokeStyle = s.color
            ctx.fillStyle = s.color
            ctx.beginPath()
            if (s.line) {
                ctx.setLineDash(s.dash ? [6, 4] : [])
                ctx.moveTo(lx + 8, ly - 4)
                ctx.lineTo(lx + 40, ly - 4)
                ctx.stroke()
            } else {
                ctx.arc(lx + 24, ly - 4, 3, 0, 2 * Math.PI)
                ctx.fill()
            }
            ctx.fillStyle = ink
            ctx.fillText(s.name, lx + 46, ly)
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
        startSatFit()
        updateTable()
        // With a fit the setup continues once it is done
        if (setupCal && !satJob) {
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
                if (isNaN(inputV) && setupDialog.visible) {
                    inputV = v[2]
                    inputLimits = v.slice(3, 5)
                    cellsBox.realValue = guessCells()
                }
                if (first && setupDialog.visible && tempGuess >= 0) {
                    tempType = tempGuess
                }
            } else if (str.startsWith("run ")) {
                tryNow = v[1] || 0
                scaleNow = v[2] || 1
                status.text = op === opFlux ? (fluxStages[v[0]] || "Measuring") :
                        op === opSat ? "Measuring along the " + rayNames[v[0]] : "LC-HFI sequence " + (v[0] + 1)
            } else if (str.startsWith("hot ")) {
                heatNow = v
            } else if (str.startsWith("heat ")) {
                heatRes = {code: v[0], most: v[1], clear: v[2] !== 0, rate: v[3], current: v[4], r: v[5], sensor: v[6]}
                stopRetry.stop()
                running = false
                status.text = codes[heatRes.code]
                stepTimer.start()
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
