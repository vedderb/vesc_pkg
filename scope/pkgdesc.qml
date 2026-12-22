import QtQuick 2.15

Item {
    property string pkgName: "Oscilloscope"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "main.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "scope.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // Motor controllers. The lib reports firmware without the raw phase samples.
    function isCompatible (fwRxParams) {
        return fwRxParams.hwTypeStr().toLowerCase() == "vesc" && fwRxParams.major >= 8
    }
}
