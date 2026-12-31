import QtQuick
// Versioned so that DoubleSpinBox is the one of VESC Tool
import QtQuick.Controls 2.15
import QtQuick.Controls.Material
import QtQuick.Layouts

import Vedder.vesc.commands 1.0
import Vedder.vesc.configparams 1.0
import Vedder.vesc.utility 1.0
import "qrc:/mobile"

Item {
    id: bike
    anchors.fill: parent

    property string tabTitle: "VL Bike"
    property Commands mCommands: VescIf.commands()
    // The CAN ID that this page was loaded from, or -1 without CAN forwarding
    readonly property int device: currentDevice()

    // From the script, see send-status and send-settings
    property var status: null
    property var stored: null
    // Seconds without an answer from the script
    property real silence: 0
    property bool restartAfterSave: false

    readonly property bool expressOk: status !== null && status.age < 1 && status.inputsOk

    // The settings in the order of the script, with the factor from its value to the one shown here
    readonly property var fields: [
        [thrRange.min, 1], [thrRange.max, 1], [brkRange.min, 1], [brkRange.max, 1], [useBrakeBox, 1],
        [glowBox, 100], [freqBox, 1], [expressBox, 1], [leverBox, 1],
        [reverseMode.speed, 1], [reverseMode.current, 100], [reverseMode.brake, 100],
        [neutralMode.brake, 100],
        [mode1.speed, 1], [mode1.current, 100], [mode1.brake, 100],
        [mode2.speed, 1], [mode2.current, 100], [mode2.brake, 100],
        [mode3.speed, 1], [mode3.current, 100], [mode3.brake, 100],
        [logIdBox, 1], [logRateBox, 1], [logAtBootBox, 1], [logGnssBox, 1], [logLocalBox, 1], [logCanBox, 1], [logBmsBox, 1]
    ]
    readonly property int expressIndex: 7
    readonly property var settings: fields.map(f => f[0].checkable ? (f[0].checked ? 1 : 0) : f[0].realValue / f[1])

    readonly property bool settingsChanged: stored !== null && settings.some((v, i) => Math.abs(v - stored[i]) > 1e-4)
    readonly property bool settingsValid: settings[1] - settings[0] > 0.1 && settings[3] - settings[2] > 0.1

    UiMetrics { id: metrics; item: bike }
    ParamEditors { id: editors }

    function currentDevice() {
        return mCommands.getSendCan() ? mCommands.getCanSendId() : -1
    }

    function sendCode(str) {
        // VESC Tool needs a moment to close this page when another CAN device is selected
        if (currentDevice() === device) {
            // The script reads it as a string, which has to end with 0
            mCommands.sendCustomAppData(str + "\0")
        }
    }

    function saveSettings() {
        restartAfterSave = settings[expressIndex] !== stored[expressIndex]
        sendCode("(save-config " + settings.map(v => Number(v.toFixed(3))).join(" ") + ")")
    }

    function readSettings(tokens) {
        var s = tokens.map(Number)
        fields.forEach(function(f, i) {
            if (f[0].checkable) {
                f[0].checked = s[i] === 1
            } else {
                f[0].realValue = s[i] * f[1]
            }
        })
        stored = s
    }

    function startLog() {
        var on = box => box.checked ? "t" : "nil"
        sendCode("(start-log " + [logIdBox.realValue, on(logGnssBox), on(logLocalBox), on(logCanBox),
                                  on(logBmsBox), logRateBox.realValue].join(" ") + ")")
    }

    function readStatus(tokens) {
        var bits = Number(tokens[5])
        var on = i => (bits >> i & 1) === 1
        silence = 0
        status = {
            throttle: Number(tokens[0]), brake: Number(tokens[1]), output: Number(tokens[2]),
            mode: Number(tokens[3]), age: Number(tokens[4]),
            left: on(0), right: on(1), hazard: on(2), highbeam: on(3), braking: on(4), kickstand: on(5),
            light: on(6), cruise: on(7), brakeFromDisplay: on(8), inputsOk: on(9), logging: on(10),
            leverThrottle: on(11), suspended: on(12), motorBad: on(13), limitsKnown: on(14)
        }
    }

    function writeReady() {
        if (!VescIf.isPortConnected()) {
            VescIf.emitStatusMessage(qsTr("Not connected"), false)
        }
        return VescIf.isPortConnected()
    }

    Timer {
        interval: 100
        running: true
        repeat: true
        triggeredOnStart: true

        onTriggered: {
            if (!VescIf.isPortConnected()) {
                return
            }

            sendCode("(send-status)")
            silence += 0.1

            if (silence > 2) {
                status = null
            } else if (stored === null && status !== null) {
                sendCode("(send-settings)")
            }
        }
    }

    Connections {
        target: mCommands

        function onCustomAppDataReceived(data) {
            // The 0 that ends the text would make the last number NaN
            var str = data.toString().replace("\0", "")
            var tokens = str.split(" ")

            if (tokens[0] === "status") {
                readStatus(tokens.slice(1))
            } else if (tokens[0] === "settings") {
                readSettings(tokens.slice(1))
            } else if (tokens[0] === "msg") {
                VescIf.emitMessageDialog("VL Bike", str.substring(4), false, false)
            } else {
                VescIf.emitStatusMessage(str, true)

                if (restartAfterSave) {
                    restartAfterSave = false
                    mCommands.lispSetRunning(true)
                }
            }
        }
    }

    // Content that scrolls, in as many columns as there is room for, with the buttons below it or beside it in
    // landscape on a phone. As the pages for the configurations in VESC Tool.
    component EditPage: GridLayout {
        default property alias content: grid.data
        property alias grid: grid
        property alias buttons: buttonGrid.data

        columns: metrics.phoneLandscape ? 2 : 1

        ScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true

            GridLayout {
                id: grid
                width: scroll.availableWidth
                columns: Math.max(1, Math.floor(width / 380))
                columnSpacing: 14
            }
        }

        GridLayout {
            id: buttonGrid
            visible: children.length > 0
            columns: metrics.phoneLandscape ? 1 : 2
            Layout.fillWidth: !metrics.phoneLandscape
            Layout.alignment: Qt.AlignTop
        }
    }

    component Group: ColumnLayout {
        property alias title: header.text

        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.alignment: Qt.AlignTop
        spacing: 8

        SectionHeader { id: header }
    }

    component Hint: Text {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: Utility.getAppHexColor("normalText")
        font.pointSize: 11
    }

    component PageButton: Button {
        Layout.fillWidth: true
        Layout.preferredWidth: 100
    }

    // For the settings of the script, with one Write for all of them
    component SettingsPage: EditPage {
        buttons: [
            PageButton {
                text: qsTr("Write")
                enabled: bike.status !== null && bike.stored !== null && bike.settingsValid
                highlighted: bike.settingsChanged
                onClicked: bike.saveSettings()
            },
            PageButton {
                text: qsTr("Read")
                onClicked: bike.sendCode("(send-settings)")
            }
        ]
    }

    component PercentBox: LabeledSpinBox {
        Layout.preferredWidth: 1
        suffix: " %"
        decimals: 0
        realTo: 100
        realStepSize: 5
    }

    component ModeGroup: Group {
        property alias speed: speedBox
        property alias current: currentScaleBox
        property alias brake: brakeScaleBox
        property bool onlyBrake: false

        LabeledSpinBox {
            id: speedBox
            Layout.fillWidth: true
            visible: !parent.onlyBrake
            label: qsTr("Highest speed")
            suffix: " km/h"
            decimals: 1
            realFrom: 0.5
            realTo: 250
            realStepSize: 1
        }

        RowLayout {
            id: scales
            spacing: 8

            PercentBox {
                id: currentScaleBox
                visible: !scales.parent.onlyBrake
                label: qsTr("Motor current")
            }

            PercentBox {
                id: brakeScaleBox
                label: qsTr("Brake current")
            }
        }
    }

    // Shows if something is on, not a button
    component StateChip: Chip {
        property bool on: false
        property bool known: bike.status !== null
        topInset: 0
        enabled: false
        tinted: on && known
        opacity: known ? 1 : 0.4
    }

    component SwitchChip: StateChip {
        known: bike.expressOk
    }

    // The voltage on its range, with the two limits below it
    component VoltageRange: ColumnLayout {
        id: range
        property alias title: channel.title
        property alias now: channel.now
        property alias min: minBox
        property alias max: maxBox

        Layout.fillWidth: true
        spacing: 8

        PpmMap.MapChannel {
            id: channel
            unit: "V"
            to: 3.3
            start: minBox.realValue
            end: maxBox.realValue
            output: end > start ? Math.min(Math.max((now - start) / (end - start), 0), 1) : 0
        }

        RowLayout {
            spacing: 8

            LabeledSpinBox {
                id: minBox
                Layout.preferredWidth: 1
                label: qsTr("Released")
                suffix: " V"
                decimals: 2
                realTo: 3.3
                realStepSize: 0.01
            }

            LabeledSpinBox {
                id: maxBox
                Layout.preferredWidth: 1
                label: qsTr("Full")
                suffix: " V"
                decimals: 2
                realTo: 3.3
                realStepSize: 0.01
            }
        }
    }

    // The parameters of a subgroup of the motor or app configuration
    component ConfigPage: EditPage {
        id: configPage
        property ConfigParams params
        property string group
        property string subgroup
        signal write(bool undo)
        signal read()

        Component.onCompleted: {
            params.getParamsFromSubgroup(group, subgroup).forEach(function(p) {
                if (p.startsWith("::sep::")) {
                    var sep = editors.createSeparator(grid, p.substring(7))
                    sep.Layout.columnSpan = Qt.binding(() => configPage.grid.columns)
                } else {
                    var e = editors.createEditor(grid, p, params)
                    if (e !== null) {
                        e.Layout.preferredWidth = 500
                    }
                }
            })
        }

        buttons: [
            WriteButton {
                Layout.fillWidth: true
                Layout.preferredWidth: 100
                params: configPage.params
                writeReady: bike.writeReady
                onWriteRequested: undo => configPage.write(undo)
            },
            PageButton {
                text: qsTr("Read")
                onClicked: configPage.read()
            }
        ]
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        anchors.topMargin: 5
        spacing: 10

        SubgroupBar {
            id: tabs
            Layout.fillWidth: true
            model: [qsTr("Status"), qsTr("Modes"), qsTr("Log"), qsTr("Settings"), qsTr("Controls"), qsTr("Vehicle")]
        }

        WarningBanner {
            Layout.fillWidth: true
            visible: text !== ""
            text: {
                if (bike.silence > 2) {
                    return qsTr("The script does not answer. Install the package again if it does not start.")
                } else if (bike.status === null || bike.stored === null) {
                    return ""
                } else if (bike.status.motorBad) {
                    return qsTr("The motor cannot run with its configuration, so the drive modes are suspended. " +
                                "Detect the motor and then select another drive mode.")
                } else if (bike.status.age >= 1) {
                    return qsTr("Nothing comes from the Express with CAN ID %1. Install the package VL IO 39P on it, " +
                                "which is the CAN device STR365 IO, and check its CAN ID under Settings. Without it the " +
                                "switches and the lights do not work, and there is no throttle until it has " +
                                "answered.").arg(bike.stored[bike.expressIndex])
                } else if (!bike.status.inputsOk) {
                    return qsTr("The Express cannot read the switches.")
                } else if (tabs.currentIndex === 5 && !bike.status.suspended) {
                    return qsTr("The limits of the drive mode are used now, and would become part of the motor " +
                                "configuration. Suspend the drive modes under Modes and press Read before you write it.")
                }
                return ""
            }
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: tabs.currentIndex

            EditPage {
                Group {
                    title: qsTr("Drive")

                    RowLayout {
                        spacing: 6

                        ValueTile {
                            Layout.fillWidth: true
                            title: qsTr("Mode")
                            value: bike.status === null ? "-" :
                                   [qsTr("Reverse"), qsTr("Neutral"), "1", "2", "3"][bike.status.mode] ?? "-"
                        }

                        ValueTile {
                            Layout.fillWidth: true
                            title: qsTr("Throttle - brake")
                            value: bike.status === null ? "-" : Math.round(bike.status.output * 100)
                            unit: "%"
                        }
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        StateChip { text: qsTr("Light"); on: bike.status !== null && bike.status.light }
                        StateChip { text: qsTr("Cruise control"); on: bike.status !== null && bike.status.cruise }
                        StateChip { text: qsTr("Log"); on: bike.status !== null && bike.status.logging }
                    }

                    Hint { text: qsTr("The display sets the mode, the light and cruise control.") }
                }

                Group {
                    title: qsTr("Switches")

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        SwitchChip { text: qsTr("Left"); on: bike.status !== null && bike.status.left }
                        SwitchChip { text: qsTr("Right"); on: bike.status !== null && bike.status.right }
                        SwitchChip { text: qsTr("Hazard"); on: bike.status !== null && bike.status.hazard }
                        SwitchChip { text: qsTr("High beam"); on: bike.status !== null && bike.status.highbeam }
                        SwitchChip { text: qsTr("Brake"); on: bike.status !== null && bike.status.braking }
                        SwitchChip { text: qsTr("Sidestand down"); on: bike.status !== null && bike.status.kickstand }
                    }
                }
            }

            SettingsPage {
                ModeGroup {
                    id: reverseMode
                    title: qsTr("Reverse")
                }

                ModeGroup {
                    id: mode1
                    title: qsTr("Mode 1")
                }

                ModeGroup {
                    id: mode2
                    title: qsTr("Mode 2")
                }

                ModeGroup {
                    id: mode3
                    title: qsTr("Mode 3")
                }

                ModeGroup {
                    id: neutralMode
                    title: qsTr("Neutral")
                    onlyBrake: true
                }

                Group {
                    title: qsTr("Servicing")

                    Hint {
                        text: qsTr("Suspend the drive modes to use the limits of the motor configuration. Do that " +
                                   "before you detect the motor or write its configuration. The displays show SERVICE " +
                                   "meanwhile, and the drive modes are back after the next power cycle.")
                    }

                    Switch {
                        text: qsTr("Suspend drive modes")
                        enabled: bike.status !== null
                        checked: bike.status !== null && bike.status.suspended
                        onToggled: {
                            bike.sendCode("(profile-suspend-set " + (checked ? 1 : 0) + ")")
                            checked = Qt.binding(() => bike.status !== null && bike.status.suspended)
                        }
                    }

                    Hint {
                        text: bike.status !== null && !bike.status.limitsKnown ?
                              qsTr("The limits of the motor configuration are not known, as the script was started " +
                                   "after the power came on. Turn the power off and on, or write the motor " +
                                   "configuration and save them.") :
                              qsTr("Save the limits after you have changed them in the motor configuration.")
                    }

                    Button {
                        Layout.fillWidth: true
                        enabled: bike.status !== null && bike.status.suspended
                        text: qsTr("Save Limits")
                        onClicked: bike.sendCode("(limits-capture)")
                    }
                }
            }

            SettingsPage {
                Group {
                    title: qsTr("Log")

                    Hint {
                        text: bike.status !== null && bike.status.logging ? qsTr("The log is running.") :
                              qsTr("Starts with what is selected here. A button on the display can start and stop " +
                                   "the log too, with the settings that are written.")
                    }

                    Button {
                        readonly property bool logging: bike.status !== null && bike.status.logging
                        Layout.fillWidth: true
                        enabled: bike.status !== null
                        highlighted: !logging
                        text: logging ? qsTr("Stop Logging") : qsTr("Start Logging")
                        onClicked: logging ? bike.sendCode("(close-log)") : bike.startLog()
                    }

                    Switch {
                        id: logAtBootBox
                        text: qsTr("Start when the power comes on")
                    }
                }

                Group {
                    title: qsTr("Values")

                    Switch {
                        id: logLocalBox
                        text: qsTr("This motor controller")
                    }

                    Switch {
                        id: logCanBox
                        text: qsTr("Other motor controllers on the CAN-bus")
                    }

                    Switch {
                        id: logBmsBox
                        text: qsTr("BMS")
                    }

                    Switch {
                        id: logGnssBox
                        text: qsTr("GNSS position")
                    }
                }

                Group {
                    title: qsTr("Logger")

                    RowLayout {
                        spacing: 8

                        LabeledSpinBox {
                            id: logIdBox
                            Layout.preferredWidth: 1
                            label: qsTr("CAN ID")
                            decimals: 0
                            realFrom: -1
                            realTo: 253
                            realStepSize: 1
                        }

                        LabeledSpinBox {
                            id: logRateBox
                            Layout.preferredWidth: 1
                            label: qsTr("Rate")
                            suffix: " Hz"
                            decimals: 0
                            realFrom: 1
                            realTo: 200
                            realStepSize: 1
                        }
                    }

                    Hint {
                        text: qsTr("An Express with an SD-card, such as the one that is built in. " +
                                   "With -1 the log goes to VESC Tool.")
                    }
                }
            }

            SettingsPage {
                Group {
                    title: qsTr("Throttle")

                    VoltageRange {
                        id: thrRange
                        title: bike.status !== null && bike.status.leverThrottle ? qsTr("Lever of the display") : qsTr("ADC1, pin 9")
                        now: bike.status !== null ? bike.status.throttle : 0
                    }
                }

                Group {
                    title: qsTr("Regenerative brake")

                    VoltageRange {
                        id: brkRange
                        title: bike.status !== null && bike.status.brakeFromDisplay ? qsTr("Lever of the display") : qsTr("ADC2, pin 22")
                        now: bike.status !== null ? bike.status.brake : 0
                    }

                    Switch {
                        id: useBrakeBox
                        text: qsTr("Use this brake")
                    }
                }

                Group {
                    title: qsTr("Display")

                    Switch {
                        id: leverBox
                        text: qsTr("Use its lever as the throttle")
                    }

                    Hint { text: qsTr("Otherwise the lever is the brake, on displays that have one.") }
                }

                Group {
                    title: qsTr("Indicators")

                    Hint { text: qsTr("They glow a little while the light is on.") }

                    RowLayout {
                        spacing: 8

                        LabeledSpinBox {
                            id: glowBox
                            Layout.preferredWidth: 1
                            label: qsTr("Brightness of the glow")
                            suffix: " %"
                            decimals: 1
                            realTo: 100
                            realStepSize: 1
                        }

                        LabeledSpinBox {
                            id: freqBox
                            Layout.preferredWidth: 1
                            label: qsTr("PWM frequency")
                            suffix: " Hz"
                            decimals: 0
                            realFrom: 80
                            realTo: 5000
                            realStepSize: 10
                        }
                    }
                }

                Group {
                    title: qsTr("Express")

                    LabeledSpinBox {
                        id: expressBox
                        Layout.fillWidth: true
                        label: qsTr("CAN ID of STR365 IO, which runs VL IO 39P")
                        decimals: 0
                        realTo: 253
                        realStepSize: 1
                    }

                    Hint {
                        visible: bike.stored !== null && expressBox.realValue !== bike.stored[bike.expressIndex]
                        text: qsTr("Writing another CAN ID restarts the script.")
                    }
                }
            }

            ConfigPage {
                params: VescIf.appConfig()
                group: "VESC Remote"
                subgroup: "General"
                onWrite: bike.mCommands.setAppConf()
                onRead: bike.mCommands.getAppConf()
            }

            ConfigPage {
                params: VescIf.mcConfig()
                group: "Additional Info"
                subgroup: "Setup"
                onWrite: undo => bike.mCommands.setMcconf(!undo)
                onRead: bike.mCommands.getMcconf()
            }
        }
    }
}
