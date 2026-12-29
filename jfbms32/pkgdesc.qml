import QtQuick 2.15

Item {
    property string pkgName: "JFBMS32"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "jfbms32.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "jfbms32.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // This function should return true when this package is compatible
    // with the connected vesc-based device
    function isCompatible (fwRxParams) {
        var hwName = fwRxParams.hw.toLowerCase();

        // vesc, vesc bms or custom module
        // Note that JFBMS32 is a custom module
        var hwType = fwRxParams.hwTypeStr().toLowerCase();		

        //console.log("HW Name: " + hwName)
        //console.log("HW Type: " + hwType)

        // The classic VESC BMS does not support packages at all
        if (hwType == "vesc bms") {
            return false
        }
        
        // JFBMS32 is a custom module
        if (hwType != "custom module") {
            return false
        }

        var res = false
        if (hwName == "jfbms32v1" || hwName == "jfbms32v2") {
            res = true
        }

        return res
    }
}
