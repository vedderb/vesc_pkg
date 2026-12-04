import QtQuick 2.15

Item {
    property string pkgName: "CU Core ESC"
    property string pkgDescriptionMd: "README-gen.md"
    property string pkgLisp: "main.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "cu_esc_base.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // The entry point selects a version-specific runtime before loading helpers.
    function isCompatible (fwRxParams) {
        var hwType = fwRxParams.hwTypeStr().toLowerCase();
        return hwType == "vesc" && (fwRxParams.major == 6 || fwRxParams.major == 7) && fwRxParams.minor == 0
    }
}
