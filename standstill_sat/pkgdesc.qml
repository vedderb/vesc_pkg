import QtQuick 2.15

Item {
    property string pkgName: "Standstill Saturation"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "main.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "standstill_sat.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // FOC motor controllers with the raw currents and the open loop phase update, added in firmware 8.00
    function isCompatible (fwRxParams) {
        return fwRxParams.hwTypeStr().toLowerCase() == "vesc" && fwRxParams.major >= 8
    }
}
