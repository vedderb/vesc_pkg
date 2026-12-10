import QtQuick 2.15

Item {
    property string pkgName: "SWD Programmer"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "swd_prog.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "swd_prog.vescpkg"

    // The native lib is built for the STM32F4 of the VESC motor controllers.
    function isCompatible (fwRxParams) {
        return fwRxParams.hwTypeStr().toLowerCase() == "vesc"
    }
}
