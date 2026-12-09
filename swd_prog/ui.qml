import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.3
import QtQuick.Dialogs
import Qt.labs.settings 1.0

import Vedder.vesc.commands 1.0
import Vedder.vesc.fwhelper 1.0
import Vedder.vesc.utility 1.0

Item {
    id: root
    anchors.fill: parent

    property string tabTitle: "SWD Prog"

    property Commands mCommands: VescIf.commands()
    property bool landscape: width > height
    property bool busy: false
    property bool cancelReq: false
    property int target: 0
    property int flashOffset: 0
    property var pending: null
    property color textColor: Utility.getAppHexColor("lightText")

    // The Express lib takes GPIO numbers, as it has no VESC_PIN names.
    readonly property bool express: VescIf.getLastFwRxParams().hwTypeStr() !== "VESC"

    // Same order as VESC_PIN in vesc_c_if.h, as the index is sent.
    readonly property var pinNames: express ? Array.from({length: 55}, (v, i) => "GPIO " + i) : ["COMM_RX", "COMM_TX", "SWDIO", "SWCLK", "HALL1", "HALL2", "HALL3",
        "ADC1", "ADC2", "HALL4", "HALL5", "HALL6", "PPM", "HW_1", "HW_2", "NRF_SWDIO", "NRF_SWCLK"]
    readonly property int pinNrfSwdio: 15

    readonly property int cmdConnect: 0
    readonly property int cmdEraseFlash: 1
    readonly property int cmdWriteFlash: 2
    readonly property int cmdReboot: 3
    readonly property int cmdDisconnect: 5
    readonly property int cmdSetPins: 6
    readonly property int cmdMemRead: 7
    readonly property int cmdMemWrite: 8
    readonly property int cmdEraseUicr: 9
    readonly property int cmdTerminal: 10
    readonly property int cmdSetDelay: 11
    readonly property int cmdPrint: 0x80

    readonly property int chunkSize: 256
    readonly property int uicrBase: 0x10001000

    FwHelper { id: fwHelper }

    ListModel { id: fwModel }
    ListModel { id: uicrModel }

    Component.onCompleted: {
        loadPins()
        var add = function(name, ofs) { uicrModel.append({"name": name, "ofs": ofs, "val": "0xFFFFFFFF"}) }
        for (var i = 0;i < 15;i++) add("NRFFW[" + i + "]", 0x14 + i * 4)
        for (i = 0;i < 12;i++) add("NRFHW[" + i + "]", 0x50 + i * 4)
        for (i = 0;i < 32;i++) add("CUSTOMER[" + i + "]", 0x80 + i * 4)
        add("PSELRESET[0]", 0x200); add("PSELRESET[1]", 0x204)
        add("APPROTECT", 0x208); add("NFCPINS", 0x20C); add("DEBUGCTRL", 0x210)
        add("REGOUT0", 0x304)
    }

    // Release the pins when the UI closes, so that this VESC can be programmed over SWD again.
    Component.onDestruction: {
        if (target > 0) {
            mCommands.sendCustomAppData(new Uint8Array([cmdDisconnect]).buffer)
        }
    }

    function u32(v) {
        return [(v >>> 24) & 255, (v >>> 16) & 255, (v >>> 8) & 255, v & 255]
    }

    function hex(v) {
        return "0x" + ("0000000" + (v >>> 0).toString(16).toUpperCase()).slice(-8)
    }

    function send(cmd, bytes, cb, timeoutMs) {
        var b = new Uint8Array(1 + bytes.length)
        b[0] = cmd
        b.set(bytes, 1)
        pending = {"cmd": cmd, "cb": cb}
        timeoutTimer.interval = timeoutMs || 3000
        timeoutTimer.restart()
        mCommands.sendCustomAppData(b.buffer)
    }

    function finish(cb, res, data) {
        pending = null
        timeoutTimer.stop()
        if (cb) cb(res, data)
    }

    Timer {
        id: timeoutTimer
        repeat: false
        onTriggered: if (pending) finish(pending.cb, -10, null)
    }

    Connections {
        target: mCommands

        function onCustomAppDataReceived(data) {
            var b = new Uint8Array(data)
            if (b[0] === cmdPrint) {
                // apply() reads a typed array view as zeros in QML, so it is copied first.
                termOut.text += String.fromCharCode.apply(null, Array.from(b.subarray(1)))
                termOut.cursorPosition = termOut.length
                return
            }

            if (pending && b.length >= 3 && b[0] === pending.cmd) {
                finish(pending.cb, (b[1] << 24 | b[2] << 16) >> 16, b.subarray(3))
            }
        }
    }

    function fail(title, msg) {
        busy = false
        statusText.text = msg
        VescIf.emitMessageDialog(title, msg, false, false)
    }

    function setTarget(res) {
        var stm = 0x08000000
        var names = {1: "STM32F40x", 2: "NRF51822 128K/16K", 3: "NRF51822 256K/16K", 4: "NRF51822 256K/32K",
            5: "NRF52832 256K/32K", 6: "NRF52832 256K/64K", 7: "NRF52832 512K/64K", 8: "NRF52840 1M/256K",
            9: "STM32F30x", 10: "STM32L47x", 11: "STM32G43", 12: "STM32G47", 13: "STM32G49"}

        target = res > 0 ? res : 0
        flashOffset = (res === 1 || res >= 9) ? stm : 0
        targetText.text = target ? names[res] : "Not connected"
        fwModel.clear()

        var fw = function(name, path, bl, blAddr) {
            fwModel.append({"name": name, "path": path, "bl": bl || "", "blAddr": blAddr || 0})
        }
        var o = "://res/other_fw/"
        var blBms = "://res/bootloaders_bms/generic.bin"

        if (res === 1) {
            // The target is an ESC, whatever this device is, such as an Express.
            var params = VescIf.getLastFwRxParams()
            params.hwType = 0
            var hws = fwHelper.getHardwares(params, "")
            for (var name in hws) {
                fw(name, hws[name] + "/VESC_default.bin", "://res/bootloaders/generic.bin", 0xE0000)
            }
        } else if (res === 2 || res === 3) {
            fw("BLE - Xtal: 16M RX: 1 TX: 2 LED: 3", o + "nrf51_vesc_ble_16k_16m_rx1_tx2_led3.bin")
            fw("BLE - Xtal: 16M RX: 11 TX: 9 LED: 3", o + "nrf51_vesc_ble_16k_16m_rx11_tx9_led3.bin")
        } else if (res === 4) {
            fw("BLE - Xtal: 16M RX: 11 TX: 9 LED: 3", o + "nrf51_vesc_ble_32k_16m_rx11_tx9_led3.bin")
            fw("BLE TRAMPA - Xtal: 32M RX: 2 TX: 1 LED: 3", o + "nrf51_vesc_ble_32k_32m_rx2_tx1_led3.bin")
            fw("BLE VESC Builtin - Xtal: 32M RX: 1 TX: 2 LED: 3", o + "nrf51_vesc_ble_32k_32m_rx1_tx2_led3.bin")
            fw("Remote Trampa MT - Xtal: 32M", o + "nrf51_remote_mt_32k_32m.bin")
        } else if (res >= 5 && res <= 7) {
            fw("BLE TRAMPA - RX: 7 TX: 6 LED: 8", o + "nrf52832_vesc_ble_rx7_tx6_led8.bin")
            fw("BLE VESC Builtin - RX: 6 TX: 7 LED: 8", o + "nrf52832_vesc_ble_rx6_tx7_led8.bin")
        } else if (res === 8) {
            fw("BLE Sparkfun Mini - RX: 11 TX: 8 LED: 7", o + "nrf52840_vesc_ble_rx11_tx8_led7.bin")
            fw("VESC HD Builtin - RX: 26 TX: 25 LED: 27", o + "nrf52840_vesc_ble_rx26_tx25_led27.bin")
            fw("Wand Remote", o + "nrf52840_stick_remote.bin")
            fw("Wand Remote Magnetic Throttle", o + "nrf52840_wand_mag.bin")
            fw("Stormcore Builtin - RX: 31 TX: 30 LED: 5", o + "nrf52840_stormcore_ble_rx31_tx30_led5.bin")
        } else if (res === 10) {
            var b = "://res/firmwares_bms/"
            fw("Trampa 12s7p BMS", b + "12s7p/vesc_default.bin", blBms, 0x3E000)
            fw("Trampa 18s Light BMS", b + "18s_light/vesc_default.bin", blBms, 0x3E000)
            fw("Trampa 18s Light LMP BMS", b + "18s_light_lmp/vesc_default.bin", blBms, 0x3E000)
            fw("Trampa 18s Light MK2 BMS", b + "18s_light_mk2/vesc_default.bin", blBms, 0x3E000)
            fw("Power Switch 120V", o + "vesc_power_switch_120.bin", blBms, 0x3E000)
        } else if (res === 11) {
            fw("STR-DCDC", "://res/firmwares_custom_module/str-dcdc/vesc_default.bin",
               "://res/bootloaders_custom_module/stm32g431/stm32g431.bin", 0x1E000)
        }

        fwList.currentIndex = -1
    }

    property var termHistory: []
    property int termHistoryPos: 0

    function runTerminal(line) {
        if (termHistory[termHistory.length - 1] !== line) termHistory.push(line)
        termHistoryPos = termHistory.length
        termOut.text += "> " + line + "\n"
        busy = true
        send(cmdTerminal, Array.from(line, function(c) { return c.charCodeAt(0) & 255 }), function(res) {
            busy = false
            if (res === -10) termOut.text += "Timed out\n"
            // The commands can attach and detach targets.
            else if (res >= 0 && res !== target) setTarget(res)
        }, 30000)
    }

    // Delay loops per clock edge. Slower clocks work with longer wires.
    readonly property var speedNames: ["Normal", "Slow", "Slower", "Very slow"]
    readonly property var speedDelays: [0, 8, 40, 200]

    function sendSpeed(cb) {
        var d = speedDelays[speedBox.currentIndex]
        send(cmdSetDelay, [d >> 8, d & 255], cb)
    }

    // The pins and speed of the last connection, per device, as {uuid: [dio, clk, speed]}.
    Settings {
        id: prefs
        category: "swd_prog"
        property string pins: "{}"
    }

    readonly property string uuid: Utility.uuid2Str(VescIf.getLastFwRxParams().uuid, false)

    function loadPins() {
        var p = JSON.parse(prefs.pins)[uuid]
        if (p) {
            dioBox.currentIndex = p[0]
            clkBox.currentIndex = p[1]
            speedBox.currentIndex = p[2] || 0
        }
    }

    function savePins() {
        var all = JSON.parse(prefs.pins)
        all[uuid] = [dioBox.currentIndex, clkBox.currentIndex, speedBox.currentIndex]
        prefs.pins = JSON.stringify(all)
    }

    function connectTarget(dio, clk) {
        busy = true
        statusText.text = "Connecting..."
        sendSpeed(function() { send(cmdSetPins, [dio, clk], function(res) {
            if (res !== 1) {
                setTarget(0)
                fail("Connect", "The pins " + pinNames[dio] + " and " + pinNames[clk] +
                     " are not available on this hardware.")
                return
            }

            send(cmdConnect, [], function(res) {
                setTarget(res)
                if (res > 0) savePins()
                busy = false
                statusText.text = ""
                if (res === -2) fail("Connect", "Could not recognize target.")
                else if (res < 0) fail("Connect", "Could not connect to target (" + res + ").")
            }, 5000)
        }) })
    }

    function simpleCmd(cmd, name, timeoutMs, onOk) {
        busy = true
        statusText.text = name + "..."
        send(cmd, [], function(res) {
            busy = false
            statusText.text = res === 1 ? name + " done" : ""
            if (res !== 1) fail(name, name + " failed (" + res + ").")
            else if (onOk) onOk()
        }, timeoutMs)
    }

    // Images are {data: ArrayBuffer, addr}, written after one mass erase.
    function upload(images) {
        for (var i = 0;i < images.length;i++) {
            if (images[i].data.byteLength === 0) {
                fail("Upload", "Could not read the firmware file.")
                return
            }
        }

        var total = images.reduce(function(s, im) { return s + im.data.byteLength }, 0)
        var done = 0
        var img = 0
        var ofs = 0

        var next = function() {
            if (cancelReq) {
                fail("Upload", "Upload cancelled.")
                return
            }

            if (ofs >= images[img].data.byteLength) {
                img++
                ofs = 0
            }

            if (img >= images.length) {
                statusText.text = "Rebooting target..."
                send(cmdReboot, [], function(res) {
                    busy = false
                    progress.value = 1
                    statusText.text = res === 1 ? "Upload done" : "Reboot failed (" + res + ")"
                })
                return
            }

            var len = Math.min(chunkSize, images[img].data.byteLength - ofs)
            var chunk = new Uint8Array(images[img].data, ofs, len)
            writeChunk(images[img].addr + ofs, chunk, 0, function() {
                ofs += len
                done += len
                progress.value = done / total
                statusText.text = "Uploading " + (progress.value * 100).toFixed(1) + " %"
                next()
            })
        }

        busy = true
        cancelReq = false
        progress.value = 0
        statusText.text = "Erasing flash..."
        send(cmdEraseFlash, [], function(res) {
            if (res !== 1) {
                fail("Upload", "Erasing flash failed (" + res + ").")
                return
            }
            next()
        }, 20000)
    }

    function writeChunk(addr, chunk, tries, onOk) {
        var b = new Uint8Array(4 + chunk.length)
        b.set(u32(addr), 0)
        b.set(chunk, 4)

        send(cmdWriteFlash, b, function(res) {
            if (res === -10 && tries < 2) {
                writeChunk(addr, chunk, tries + 1, onOk)
                return
            }

            if (res !== 1) {
                fail("Upload", res === -10 ? "Timed out." : "Write failed (" + res + ").")
                return
            }

            if (!verifyBox.checked) {
                onOk()
                return
            }

            send(cmdMemRead, u32(addr).concat([chunk.length >> 8, chunk.length & 255]), function(res, data) {
                if (res !== 1 || data.length !== chunk.length || data.some(function(v, i) { return v !== chunk[i] })) {
                    fail("Upload", "Verification failed at " + hex(addr) + ".")
                    return
                }
                onOk()
            })
        })
    }

    function uploadSelected() {
        var fw = fwModel.get(fwList.currentIndex)
        var images = [{"data": Utility.readAllFromFile(fw.path), "addr": flashOffset}]
        if (fw.bl !== "") {
            images.push({"data": Utility.readAllFromFile(fw.bl), "addr": flashOffset + fw.blAddr})
        }
        upload(images)
    }

    function localPath(url) {
        var p = decodeURIComponent(url.toString())
        if (/^file:\/\/\/[A-Za-z]:/.test(p)) return p.substring(8)
        if (p.startsWith("file://")) return p.substring(7)
        return p
    }

    // UICR registers in the address ranges that are read and written as one block each.
    // DEBUGCTRL and REGOUT0 only exist on the nRF52840.
    function uicrBlocks() {
        var blocks = []
        for (var i = 0;i < uicrModel.count;i++) {
            var ofs = uicrModel.get(i).ofs
            var last = blocks[blocks.length - 1]
            if (ofs >= 0x210 && target !== 8) continue
            if (last && last.ofs + last.n * 4 === ofs && ofs < 0x210) last.n++
            else blocks.push({"ofs": ofs, "n": 1, "row": i})
        }
        return blocks
    }

    function uicrRead() {
        var blocks = uicrBlocks()
        busy = true
        var readBlock = function(k) {
            if (k >= blocks.length) {
                busy = false
                statusText.text = "UICR read"
                return
            }

            var bl = blocks[k]
            send(cmdMemRead, u32(uicrBase + bl.ofs).concat([0, bl.n * 4]), function(res, d) {
                if (res !== 1 || d.length !== bl.n * 4) {
                    fail("Read UICR", "Could not read UICR (" + res + ").")
                    return
                }
                for (var j = 0;j < bl.n;j++) {
                    var v = (d[j * 4] << 24 | d[j * 4 + 1] << 16 | d[j * 4 + 2] << 8 | d[j * 4 + 3]) >>> 0
                    uicrModel.setProperty(bl.row + j, "val", hex(v))
                }
                readBlock(k + 1)
            })
        }
        readBlock(0)
    }

    function uicrWrite() {
        var blocks = uicrBlocks()
        for (var i = 0;i < uicrModel.count;i++) {
            var v = Number(uicrModel.get(i).val)
            if (isNaN(v) || v < 0 || v > 0xFFFFFFFF) {
                fail("Write UICR", "Unable to parse the value of " + uicrModel.get(i).name + ".")
                return
            }
        }

        busy = true
        var writeBlock = function(k) {
            if (k >= blocks.length) {
                busy = false
                statusText.text = "UICR written"
                return
            }

            var bl = blocks[k]
            var b = u32(uicrBase + bl.ofs)
            for (var j = 0;j < bl.n;j++) b = b.concat(u32(Number(uicrModel.get(bl.row + j).val)))
            send(cmdMemWrite, b, function(res) {
                if (res !== 1) {
                    fail("Write UICR", "Unable to write UICR registers (" + res + ").")
                    return
                }
                writeBlock(k + 1)
            })
        }
        writeBlock(0)
    }

    GridLayout {
        anchors.fill: parent
        anchors.margins: 10
        columns: landscape ? 2 : 1
        columnSpacing: 10
        rowSpacing: 5

        // Scrolls in landscape on phones, where the height is too small for all controls.
        Flickable {
            Layout.fillWidth: !landscape
            Layout.preferredWidth: landscape ? Math.min(root.width * 0.45, 450) : -1
            Layout.fillHeight: landscape
            Layout.preferredHeight: controls.implicitHeight
            contentHeight: controls.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            ColumnLayout {
                id: controls
                width: parent.width
                spacing: 2

                GridLayout {
                    Layout.fillWidth: true
                    columns: controls.width > 400 ? 4 : 2

                    Text { text: "SWDIO"; color: textColor }
                    ComboBox {
                        id: dioBox
                        Layout.fillWidth: true
                        model: pinNames
                        currentIndex: 2
                    }

                    Text { text: "SWCLK"; color: textColor }
                    ComboBox {
                        id: clkBox
                        Layout.fillWidth: true
                        model: pinNames
                        currentIndex: 3
                    }

                    Text { text: "Speed"; color: textColor }
                    ComboBox {
                        id: speedBox
                        Layout.fillWidth: true
                        model: speedNames
                        enabled: !busy
                        onActivated: sendSpeed(function(res) {
                            if (res === 1) savePins()
                            statusText.text = res === 1 ? "Speed: " + speedNames[currentIndex] : "Could not set the speed"
                        })
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 3
                    rowSpacing: -5
                    enabled: !busy

                    Button {
                        Layout.fillWidth: true
                        text: "Connect"
                        onClicked: connectTarget(dioBox.currentIndex, clkBox.currentIndex)
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Built-in nRF"
                        visible: !express
                        onClicked: {
                            dioBox.currentIndex = pinNrfSwdio
                            clkBox.currentIndex = pinNrfSwdio + 1
                            connectTarget(pinNrfSwdio, pinNrfSwdio + 1)
                        }
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Disconnect"
                        onClicked: simpleCmd(cmdDisconnect, "Disconnect", 5000, function() { setTarget(0) })
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Reset"
                        enabled: target > 0
                        onClicked: simpleCmd(cmdReboot, "Reset", 3000)
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Erase Flash"
                        enabled: target > 0
                        onClicked: simpleCmd(cmdEraseFlash, "Erase flash", 20000)
                    }

                    CheckBox {
                        id: verifyBox
                        Layout.fillWidth: true
                        text: "Verify"
                        checked: true
                    }
                }

                Text {
                    id: targetText
                    Layout.fillWidth: true
                    color: textColor
                    font.bold: true
                    text: "Not connected"
                }

                RowLayout {
                    Layout.fillWidth: true

                    ProgressBar {
                        id: progress
                        Layout.fillWidth: true
                    }

                    Button {
                        text: "Cancel"
                        enabled: busy
                        onClicked: cancelReq = true
                    }
                }

                Text {
                    id: statusText
                    Layout.fillWidth: true
                    color: textColor
                    wrapMode: Text.Wrap
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true

            TabBar {
                id: tabBar
                Layout.fillWidth: true
                TabButton { text: "Firmware" }
                TabButton { text: "File" }
                TabButton { text: "UICR" }
                TabButton { text: "Terminal" }
            }

            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: tabBar.currentIndex

                ColumnLayout {
                    Text {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.Wrap
                        color: textColor
                        visible: fwModel.count === 0
                        text: target > 0 ? "No firmwares for this target" : "Connect to a target to see its firmwares"
                    }

                    TextField {
                        id: fwFilter
                        Layout.fillWidth: true
                        visible: fwModel.count > 1
                        placeholderText: "Filter"
                        inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                        onTextChanged: fwList.currentIndex = -1
                    }

                    ListView {
                        id: fwList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: fwModel.count > 0
                        clip: true
                        model: fwModel
                        ScrollBar.vertical: ScrollBar {}

                        // Rows are hidden instead of removed, so that the index into fwModel stays valid.
                        delegate: ItemDelegate {
                            width: ListView.view.width
                            visible: name.toLowerCase().indexOf(fwFilter.text.trim().toLowerCase()) >= 0
                            height: visible ? implicitHeight : 0
                            text: name
                            highlighted: ListView.isCurrentItem
                            onClicked: fwList.currentIndex = index
                        }
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Upload"
                        enabled: !busy && fwList.currentIndex >= 0
                        onClicked: uploadSelected()
                    }
                }

                ColumnLayout {
                    TextField {
                        id: customPath
                        Layout.fillWidth: true
                        placeholderText: "Firmware file (.bin or .hex)"
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Choose File..."
                        onClicked: {
                            if (Utility.requestFilePermission()) {
                                fileDialog.open()
                            } else {
                                VescIf.emitMessageDialog("File Permissions",
                                                         "Unable to request file system permission.", false, false)
                            }
                        }
                    }

                    Button {
                        Layout.fillWidth: true
                        text: "Upload"
                        enabled: !busy && target > 0 && customPath.text !== ""
                        onClicked: {
                            if (!customPath.text.toLowerCase().endsWith(".hex")) {
                                upload([{"data": Utility.readAllFromFile(customPath.text), "addr": flashOffset}])
                                return
                            }

                            // HEX files have absolute addresses.
                            var images = Utility.parseHexFile(customPath.text)
                            if (images.length === 0) fail("Upload", "Could not read the HEX file.")
                            else upload(images)
                        }
                    }

                    Item { Layout.fillHeight: true }

                    FileDialog {
                        id: fileDialog
                        title: "Choose a firmware file"
                        nameFilters: ["Firmware files (*.bin *.hex)", "All files (*)"]
                        onAccepted: customPath.text = localPath(selectedFile)
                    }
                }

                ColumnLayout {
                    RowLayout {
                        Layout.fillWidth: true
                        enabled: !busy && target > 0

                        Button { Layout.fillWidth: true; text: "Read"; onClicked: uicrRead() }
                        Button { Layout.fillWidth: true; text: "Write"; onClicked: uicrWrite() }
                        Button {
                            Layout.fillWidth: true
                            text: "Erase"
                            onClicked: simpleCmd(cmdEraseUicr, "Erase UICR", 5000)
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: uicrModel
                        ScrollBar.vertical: ScrollBar {}

                        delegate: RowLayout {
                            width: ListView.view.width

                            Text {
                                Layout.preferredWidth: 110
                                color: textColor
                                text: name
                            }

                            TextField {
                                Layout.fillWidth: true
                                font.family: "DejaVu Sans Mono"
                                text: val
                                onEditingFinished: uicrModel.setProperty(index, "val", text)
                            }
                        }
                    }
                }

                ColumnLayout {
                    ScrollView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        TextArea {
                            id: termOut
                            readOnly: true
                            wrapMode: Text.Wrap
                            font.family: "DejaVu Sans Mono"
                            placeholderText: "Type help for the commands"
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true

                        TextField {
                            id: termIn
                            Layout.fillWidth: true
                            font.family: "DejaVu Sans Mono"
                            placeholderText: "Command"
                            inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText
                            onAccepted: if (runBtn.enabled) runBtn.clicked()
                            Keys.onUpPressed: {
                                if (termHistoryPos > 0) text = termHistory[--termHistoryPos]
                            }
                            Keys.onDownPressed: {
                                if (termHistoryPos < termHistory.length) termHistoryPos++
                                text = termHistoryPos < termHistory.length ? termHistory[termHistoryPos] : ""
                            }
                        }

                        Button {
                            id: runBtn
                            text: "Run"
                            enabled: !busy && termIn.text.trim() !== ""
                            onClicked: {
                                runTerminal(termIn.text.trim())
                                termIn.clear()
                            }
                        }

                        Button {
                            text: "Clear"
                            onClicked: termOut.clear()
                        }
                    }
                }
            }
        }
    }
}