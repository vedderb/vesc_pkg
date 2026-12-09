import QtQuick 2.15

Item {
    property string pkgName: "SWD Programmer Express"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "swd_prog_express.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "swd_prog_express.vescpkg"

    // The native libs are built for the ESP32 chips of the VESC Express.
    function isCompatible (fwRxParams) {
        return fwRxParams.hwTypeStr().toLowerCase() == "custom module"
    }
}
