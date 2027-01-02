import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs
import QtQuick.Layouts

import Vedder.vesc.utility 1.0
import Vedder.vesc.commands 1.0
import "qrc:/mobile"

Item {
    id: mainItem
    anchors.fill: parent

    property Commands mCommands: VescIf.commands()
    // The CAN ID that this page was loaded from, or -1 without CAN forwarding
    readonly property int device: currentDevice()

    property string mapPath: ""
    property string mapName: ""
    property bool uploading: false
    // What to do when the display has closed its map
    property var mapJob: null
    // The display keeps its map closed while this is set
    property bool holdingMap: false

    // Names of settings and the code that gives the values in use, in the same order. The code is sent to the
    // display and runs there, so that the package has none for this page. An answer has at most 299 characters.
    readonly property var groups: [
        ["ui-theme ui-accent bl-bright bl-dim units-metric temps-metric gnss-enabled gps-speed splash-en focus-ride nearby",
         "color-theme accent-index settings-bl-bright settings-bl-dim settings-units-metric settings-temps-metric " +
         "settings-gnss settings-gps-speed settings-splash settings-focus-ride settings-nearby"],
        ["page-mask extra-mask map-page icon-mask setting-mask drive-modes esc-mode esc-id local-auto local-hz local-keep",
         "settings-page-mask settings-extra-mask settings-map-page settings-icon-mask settings-setting-mask " +
         "drive-mode-num settings-esc-mode settings-esc-id settings-log-auto settings-log-hz settings-log-keep"],
        ["ui-slot-order slot-0 slot-1 slot-2 slot-3 slot-mode-0 slot-mode-1 slot-mode-2 slot-mode-3 " +
         "slot-min-0 slot-min-1 slot-min-2 slot-min-3 slot-max-0 slot-max-1 slot-max-2 slot-max-3",
         "settings-slot-order settings-slots settings-slot-modes settings-slot-mins settings-slot-maxs"],
        ["esc-hot motor-hot batt-hot batt-low whl-active whl-start whl-end whl-kd",
         "settings-esc-hot settings-motor-hot settings-batt-hot settings-batt-low " +
         "(map read-setting '(whl-active whl-start whl-end whl-kd))"],
        ["btn0-short btn1-short btn2-short btn3-short btn0-long btn1-long btn2-long btn3-long " +
         "btn0-double btn1-double btn2-double btn3-double",
         "btn-actions-short btn-actions-long btn-actions-double"]
    ].map(g => ({"names": g[0].split(" "), "code": g[1]}))

    // The settings by name, and the groups that have to be read from the display
    property var values: ({})
    property var toRead: groups.map((g, i) => i)
    property var toWrite: ({})
    // Sent along with a request, so that an answer from before the last change is not used
    property int changes: 0
    readonly property bool ready: groups.every(g => g.names[0] in values)
    readonly property bool celsius: values["temps-metric"] === 1

    readonly property var actionNames: [
        "Nothing", "Next page", "Previous page", "Settings page",
        "Drive mode up", "Drive mode down", "Lights", "Backlight dim",
        "Cruise control", "Toggle logging"
    ]

    readonly property var slotNames: [
        "Speed", "Battery", "Motor Amps", "Batt Amps", "Power", "Voltage",
        "Motor Temp", "ESC Temp", "Pack Temp", "Duty", "Trip", "Odometer",
        "Energy", "Regen", "Amp Hours", "Peak Amps", "Top Speed", "Pitch"
    ]

    function currentDevice() {
        return mCommands.getSendCan() ? mCommands.getCanSendId() : -1
    }

    function send(cmd) {
        // VESC Tool needs a moment to close this page when another CAN device is selected
        if (currentDevice() === device) {
            mCommands.sendCustomAppData(cmd + "\0")
        }
    }

    function change(name, value) {
        values = Object.assign({}, values, {[name]: value})
        toWrite[name] = value
        toRead = groups.map((g, i) => i).filter(i => toRead.includes(i) || groups[i].names.includes(name))
        changes++
        syncTimer.restart()
    }

    function writeChanges() {
        var names = Object.keys(toWrite)
        if (names.length > 0) {
            send("(progn " + names.map(n => "(write-setting '" + n + " " + toWrite[n] + ")").join("") + "(settings-reload))")
            toWrite = {}
        }
    }

    function megabytes(bytes) {
        return (bytes / 1.0e6).toFixed(1) + " MB"
    }

    function localPath(url) {
        var path = url.toString()
        if (!path.startsWith("file:")) {
            return path // Android opens content URIs as they are
        }
        path = decodeURIComponent(path).substring(7)
        return /^\/[A-Za-z]:/.test(path) ? path.substring(1) : path
    }

    function chooseMap(url) {
        mapPath = localPath(url)
        mapName = decodeURIComponent(url.toString()).split(/[\/:]/).pop()
        if (!mapName.toLowerCase().endsWith(".nva")) {
            mapName = "MAP.NVA"
        }
        mapStatus.text = ""
    }

    function listMaps() {
        var files = mCommands.fileBlockList("NAV")
        mapModel.clear()
        for (var i = 0; i < files.length; i++) {
            if (!files[i].isDir && files[i].name.toLowerCase().endsWith(".nva")) {
                mapModel.append({"name": files[i].name, "size": files[i].size})
            }
        }
    }

    function withMapClosed(job) {
        mapStatus.text = "Waiting for the display"
        mapJob = job
        holdTimer.tries = 0
        holdingMap = true
    }

    function releaseMap() {
        mapJob = null
        holdingMap = false
        send("(setq map-hold nil)")
    }

    function removeMap(name) {
        // The display keeps the file of a stopped upload open. Writing it empty closes it, as
        // removing an open file can damage the file system.
        mCommands.fileBlockWrite("NAV/" + name, new ArrayBuffer(0))
        return mCommands.fileBlockRemove("NAV/" + name)
    }

    function uploadMap() {
        var data = Utility.readAllFromFile(mapPath)
        var head = new Uint8Array(data)
        if (head.length < 12 || head[0] !== 0x4E || head[1] !== 0x56 || head[2] !== 0x41) {
            mapStatus.text = "This is not an NVA map"
            return
        }
        if (head[3] !== 2) {
            mapStatus.text = "This map is for another version. Make it with the map_builder of this package."
            return
        }

        withMapClosed(() => writeMap(data))
    }

    function writeMap(data) {
        uploading = true
        mapStatus.text = "Starting"
        mCommands.fileBlockMkdir("NAV")
        var ok = mCommands.fileBlockWrite("NAV/" + mapName, data)
        var canceled = mCommands.fileBlockDidCancel()
        if (!ok) {
            removeMap(mapName)
        }
        releaseMap()
        uploading = false
        mapStatus.text = ok ? mapName + " is on the display" : (canceled ? "Upload canceled" : "Upload failed")
        listMaps()
    }

    Component.onCompleted: listTimer.start()

    // The settings can also be changed on the display
    onVisibleChanged: if (visible) toRead = groups.map((g, i) => i)

    Timer {
        id: listTimer
        interval: 500
        onTriggered: listMaps()
    }

    Timer {
        id: syncTimer
        interval: 250
        running: toRead.length > 0 && !uploading
        repeat: true
        onTriggered: {
            writeChanges()
            send("(send-data (to-str 'dash35s " + changes + " " + toRead[0] + " " + groups[toRead[0]].code + "))")
        }
    }

    Timer {
        id: holdTimer
        property int tries: 0
        interval: mapJob ? 250 : 2000
        running: holdingMap
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (mapJob && ++tries > 20) {
                releaseMap()
                mapStatus.text = "The display does not answer"
                return
            }
            // Leaving the map page does not close the map while a render is running, so close it here too
            send("(progn (setq map-hold (systime)) (send-data (to-str 'dash35s-map (if (or map-opened (and map-lib-ok (not (ext-map-close)))) 1 0))))")
        }
    }

    Connections {
        target: mCommands

        function onCustomAppDataReceived(data) {
            var res = data.toString().replace(/[()\0]/g, "").split(" ")
            if (res[0] === "dash35s-map" && res[1] === "0" && mapJob) {
                // Later, as the job waits for more data from the display
                Qt.callLater(mapJob)
                mapJob = null
            }
            if (res[0] !== "dash35s" || parseInt(res[1]) !== changes) {
                return
            }
            var now = Object.assign({}, values)
            groups[res[2]].names.forEach((n, i) => now[n] = res[i + 3] === "t" ? 1 : (parseFloat(res[i + 3]) || 0))
            values = now
            toRead = toRead.filter(i => i !== parseInt(res[2]))
        }

        function onFileProgress(prog, tot, percentage, bytesPerSec) {
            if (!uploading || tot === 0) {
                return
            }
            mapProgress.value = percentage
            mapStatus.text = megabytes(prog) + " of " + megabytes(tot) + ", " +
                    (bytesPerSec / 1000).toFixed(0) + " kB/s, " +
                    Math.ceil((tot - prog) / bytesPerSec / 60) + " min left"
        }
    }

    ListModel { id: mapModel }

    FileDialog {
        id: mapDialog
        title: "Choose a map"
        nameFilters: ["Maps (*.nva *.NVA)", "All files (*)"]
        onAccepted: chooseMap(selectedFile)
    }

    component Hint: Text {
        Layout.fillWidth: true
        color: Utility.getAppHexColor("normalText")
        font.pointSize: 11
        wrapMode: Text.WordWrap
    }

    component TabPage: ScrollView {
        default property alias content: pageColumn.data
        contentWidth: availableWidth
        clip: true

        ColumnLayout {
            id: pageColumn
            width: Math.min(parent.width, 640)
            x: (parent.width - width) / 2
            spacing: 8
        }
    }

    component Card: Rectangle {
        default property alias content: cardColumn.data
        Layout.fillWidth: true
        implicitHeight: cardColumn.implicitHeight + 8
        radius: 12
        color: Utility.getAppHexColor("cardBackground")
        border.color: Utility.getAppHexColor("raisedBackground")

        ColumnLayout {
            id: cardColumn
            y: 4
            width: parent.width
            spacing: 0
        }
    }

    // A name with an optional hint, and what is put in it on the right
    component Setting: RowLayout {
        property alias text: nameText.text
        property alias hint: hintText.text
        Layout.fillWidth: true
        Layout.minimumHeight: 52
        Layout.leftMargin: 14
        Layout.rightMargin: 12
        spacing: 10

        Column {
            Layout.fillWidth: true
            spacing: 2

            Text {
                id: nameText
                width: parent.width
                color: Utility.getAppHexColor("titleText")
                wrapMode: Text.WordWrap
            }

            Text {
                id: hintText
                width: parent.width
                visible: text !== ""
                color: Utility.getAppHexColor("normalText")
                font.pointSize: 9
                wrapMode: Text.WordWrap
            }
        }
    }

    component SwitchSetting: Setting {
        property string name

        Switch {
            checked: values[name] === 1
            onToggled: change(name, checked ? 1 : 0)
        }
    }

    component BarSetting: Setting {
        property string name
        property var options
        property var optionValues: [0, 1]

        SegmentedBar {
            Layout.preferredWidth: 150
            model: options
            currentIndex: optionValues.indexOf(values[name])
            onActivated: index => change(name, optionValues[index])
        }
    }

    component ListSetting: Setting {
        property string name
        property alias options: listBox.model

        ComboBox {
            id: listBox
            Layout.preferredWidth: 190
            background: InputBackground {}
            currentIndex: values[name] ?? -1
            onActivated: change(name, currentIndex)
        }
    }

    component NumberSetting: Setting {
        property string name
        property alias from: numberBox.realFrom
        property alias to: numberBox.realTo
        property alias step: numberBox.realStepSize
        property alias decimals: numberBox.decimals
        property alias suffix: numberBox.suffix

        DoubleSpinBox {
            id: numberBox
            Layout.preferredWidth: 150
            decimals: 0
            realValue: values[name] ?? 0
            onValueModified: change(name, realValue)
        }
    }

    component TemperatureSetting: Setting {
        property string name

        DoubleSpinBox {
            Layout.preferredWidth: 150
            decimals: 0
            realFrom: celsius ? 0 : 32
            realTo: celsius ? 200 : 392
            suffix: celsius ? " °C" : " °F"
            realValue: celsius ? values[name] ?? 0 : (values[name] ?? 0) * 1.8 + 32
            onValueModified: change(name, celsius ? realValue : (realValue - 32) / 1.8)
        }
    }

    component SliderSetting: ColumnLayout {
        property alias text: sliderRow.text
        property string name
        spacing: 0

        Setting {
            id: sliderRow
            Layout.minimumHeight: 36

            Text {
                text: slider.value.toFixed(0) + " %"
                color: Utility.getAppHexColor("titleText")
                font.weight: Font.Medium
            }
        }

        Slider {
            id: slider
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            Layout.leftMargin: 8
            Layout.rightMargin: 8
            from: 1
            to: 100
            stepSize: 1
            value: values[name] ?? 1
            onMoved: change(name, value)
        }
    }

    // Chips for settings that are on or off, as [text, name, bit in the value]
    component Chips: Flow {
        property alias model: chipRepeater.model
        Layout.fillWidth: true
        Layout.leftMargin: 14
        Layout.rightMargin: 12
        Layout.bottomMargin: 6
        spacing: 6

        Repeater {
            id: chipRepeater

            Chip {
                topInset: 3
                text: modelData[0]
                checked: (values[modelData[1]] & modelData[2]) !== 0
                onClicked: change(modelData[1], values[modelData[1]] ^ modelData[2])
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 10

        SegmentedBar {
            id: tabs
            Layout.fillWidth: true
            Layout.maximumWidth: 640
            Layout.alignment: Qt.AlignHCenter
            model: ["Display", "Ride", "Buttons", "System", "Map"]
            onActivated: index => currentIndex = index
        }

        Hint {
            visible: !ready && tabs.currentIndex < 4
            horizontalAlignment: Text.AlignHCenter
            text: "Reading the settings from the display..."
        }

        StackLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            currentIndex: tabs.currentIndex

            TabPage {
                enabled: ready && !uploading

                SectionHeader { Layout.topMargin: 0; text: "Look" }

                Card {
                    BarSetting { text: "Theme"; name: "ui-theme"; options: ["White", "Black"] }
                    ListSetting { text: "Accent"; name: "ui-accent"; options: ["Blue", "Teal", "Amber", "Violet"] }
                    SwitchSetting { text: "Startup logo"; name: "splash-en" }
                }

                SectionHeader { text: "Backlight" }

                Card {
                    SliderSetting { text: "Brightness"; name: "bl-bright" }
                    SliderSetting { text: "Dim brightness"; name: "bl-dim" }
                }

                SectionHeader { text: "Units" }

                Card {
                    BarSetting { text: "Speed"; name: "units-metric"; options: ["km/h", "mph"]; optionValues: [1, 0] }
                    BarSetting { text: "Temperature"; name: "temps-metric"; options: ["°C", "°F"]; optionValues: [1, 0] }
                }

                SectionHeader { text: "Pages" }

                Card {
                    Setting { text: "Pages to show"; hint: "The map also needs GNSS" }

                    Chips {
                        model: [["Trip", "page-mask", 2], ["Statistics", "page-mask", 4], ["BMS", "page-mask", 8],
                            ["Map", "map-page", 1], ["Energy", "extra-mask", 1], ["Trip logs", "extra-mask", 4],
                            ["Diagnostics", "extra-mask", 8]]
                    }

                    Setting { text: "Status icons" }

                    Chips {
                        model: ["Indicators", "Lights", "Kickstand", "Temperature", "Warning", "Cruise control"]
                            .map((n, i) => [n, "icon-mask", 1 << i])
                    }

                    Setting { text: "Tune page"; hint: "What can be set on it on the display, the first six" }

                    Chips {
                        model: ["Wheelie control", "Start angle", "End angle", "Damping", "Brightness", "Dim brightness",
                            "Battery warning", "ESC warning", "Motor warning", "Speed unit", "Temperature unit"]
                            .map((n, i) => [n, "setting-mask", 1 << i])
                    }
                }
            }

            TabPage {
                enabled: ready && !uploading

                SectionHeader { Layout.topMargin: 0; text: "Ride page" }

                Card {
                    BarSetting { text: "Layout"; name: "focus-ride"; options: ["Full", "Focus"] }
                    NumberSetting { text: "Drive modes"; hint: "R and N count too"; name: "drive-modes"; from: 2; to: 5 }

                    Setting {
                        text: "Speed source"

                        ComboBox {
                            Layout.preferredWidth: 190
                            background: InputBackground {}
                            model: ["ESC", "GPS preferred", "GNSS off"]
                            currentIndex: values["gnss-enabled"] === 0 ? 2 : values["gps-speed"] ?? -1
                            // Not currentIndex, as the first change updates it
                            onActivated: index => {
                                change("gnss-enabled", index === 2 ? 0 : 1)
                                change("gps-speed", index === 1 ? 1 : 0)
                            }
                        }
                    }
                }

                SectionHeader { text: "Values" }

                Hint {
                    text: "A value with colors is yellow above 60 % and red above 85 % of its range."
                }

                Repeater {
                    model: ["Upper left", "Upper right", "Lower left", "Lower right"]

                    Card {
                        readonly property int slot: (values["ui-slot-order"] >> (2 * index)) & 3

                        ListSetting { text: modelData; name: "slot-" + slot; options: slotNames }
                        SwitchSetting { text: "Color by value"; name: "slot-mode-" + slot }

                        NumberSetting {
                            visible: values["slot-mode-" + slot] === 1
                            text: "Range start"
                            name: "slot-min-" + slot
                            from: -1000
                            to: 10000
                            decimals: 1
                        }

                        NumberSetting {
                            visible: values["slot-mode-" + slot] === 1
                            text: "Range end"
                            name: "slot-max-" + slot
                            from: -1000
                            to: 10000
                            decimals: 1
                        }
                    }
                }

                SectionHeader { text: "Warnings" }

                Card {
                    TemperatureSetting { text: "ESC temperature"; name: "esc-hot" }
                    TemperatureSetting { text: "Motor temperature"; name: "motor-hot" }
                    TemperatureSetting { text: "Battery temperature"; name: "batt-hot" }
                    NumberSetting { text: "Low charge"; hint: "Off at 0"; name: "batt-low"; suffix: " %" }
                }

                SectionHeader { text: "Wheelie control" }

                Card {
                    SwitchSetting { text: "Wheelie control"; hint: "When the ESC package has it"; name: "whl-active" }
                    NumberSetting { text: "Start angle"; name: "whl-start"; to: 55; step: 0.5; decimals: 1; suffix: "°" }
                    NumberSetting { text: "End angle"; name: "whl-end"; to: 55; step: 0.5; decimals: 1; suffix: "°" }
                    NumberSetting { text: "Damping"; name: "whl-kd"; to: 0.2; step: 0.001; decimals: 3 }
                }
            }

            TabPage {
                enabled: ready && !uploading

                Hint {
                    text: "+ and - always zoom the map, step through the cells and the trip logs and change values in the settings. " +
                          "A short press waits a moment when the button also has a double press."
                }

                Repeater {
                    model: [["M", 0], ["Minus", 2], ["Plus", 1], ["On/off", 3]]

                    ColumnLayout {
                        spacing: 8

                        SectionHeader { text: modelData[0] }

                        Card {
                            ListSetting { text: "Short"; name: "btn" + modelData[1] + "-short"; options: actionNames }
                            ListSetting { text: "Long"; name: "btn" + modelData[1] + "-long"; options: actionNames }
                            ListSetting { text: "Double"; name: "btn" + modelData[1] + "-double"; options: actionNames }
                        }
                    }
                }
            }

            TabPage {
                enabled: ready && !uploading

                SectionHeader { Layout.topMargin: 0; text: "ESC" }

                Card {
                    ListSetting { text: "Detection"; name: "esc-mode"; options: ["Auto", "Dash ESC", "CAN status"] }
                    NumberSetting { text: "CAN ID"; hint: "Found automatically at 0"; name: "esc-id"; to: 253 }
                }

                SectionHeader { text: "Trip logs" }

                Card {
                    SwitchSetting { text: "Start automatically"; name: "local-auto" }

                    BarSetting {
                        text: "Rate (Hz)"
                        name: "local-hz"
                        options: ["1", "2", "5", "10"]
                        optionValues: [1, 2, 5, 10]
                    }

                    NumberSetting { text: "Trips to keep"; name: "local-keep"; from: 1; to: 32 }
                }

                Button {
                    Layout.fillWidth: true
                    Layout.topMargin: 8
                    text: "Restore Defaults"
                    onClicked: resetDialog.open()
                }
            }

            TabPage {
                SectionHeader { Layout.topMargin: 0; text: "People nearby" }

                Card {
                    enabled: ready && !uploading

                    SwitchSetting {
                        text: "Share position"
                        hint: "Sends the position every second with ESP-NOW, and shows others that do the same on the map. Everyone in range can receive it."
                        name: "nearby"
                    }
                }

                SectionHeader { text: "Maps" }

                Hint {
                    text: "The map page shows .NVA maps from the memory of the display. A map of a country takes a while to upload, WiFi is much faster than BLE."
                }

                SectionHeader { text: "Upload" }

                Card {
                    Setting {
                        text: mapName === "" ? "No map chosen" : mapName

                        Button {
                            text: "Choose..."
                            enabled: !holdingMap
                            onClicked: {
                                if (Utility.requestFilePermission()) {
                                    mapDialog.open()
                                } else {
                                    VescIf.emitMessageDialog("File Permissions", "Unable to request file system permission.", false, false)
                                }
                            }
                        }
                    }

                    ProgressBar {
                        id: mapProgress
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 12
                        visible: uploading
                        to: 100
                    }

                    Hint {
                        id: mapStatus
                        Layout.margins: 8
                        Layout.leftMargin: 14
                        visible: text !== ""
                    }

                    Button {
                        Layout.fillWidth: true
                        Layout.leftMargin: 14
                        Layout.rightMargin: 12
                        text: uploading ? "Cancel" : "Upload"
                        highlighted: !uploading
                        enabled: mapPath !== "" && (uploading || !holdingMap)
                        onClicked: uploading ? mCommands.fileBlockCancel() : uploadMap()
                    }
                }

                SectionHeader { text: "On the display" }

                Card {
                    Setting {
                        visible: mapModel.count === 0
                        text: "No maps"
                    }

                    Repeater {
                        model: mapModel

                        Setting {
                            text: name
                            hint: megabytes(size)

                            Button {
                                text: "Delete"
                                flat: true
                                enabled: !holdingMap
                                onClicked: withMapClosed(() => {
                                    mapStatus.text = removeMap(name) ? "" : "Could not delete " + name
                                    releaseMap()
                                    listMaps()
                                })
                            }
                        }
                    }
                }
            }
        }
    }

    SheetDialog {
        id: resetDialog
        title: "Restore the default settings?"
        acceptText: "Restore"
        onAccepted: {
            send("(progn (restore-settings) (settings-reload))")
            toRead = groups.map((g, i) => i)
        }

        Hint {
            width: parent.width
            text: "This resets everything on this page except for the maps."
        }
    }
}
