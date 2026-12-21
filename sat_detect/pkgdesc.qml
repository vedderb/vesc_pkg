import QtQuick 2.15

Item {
    property string pkgName: "Saturation Detection"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "main.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "sat_detect.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // FOC motor controllers. The lib reports firmware without the raw drive of the bridge.
    function isCompatible (fwRxParams) {
        return fwRxParams.hwTypeStr().toLowerCase() == "vesc" && fwRxParams.major >= 8
    }
}
