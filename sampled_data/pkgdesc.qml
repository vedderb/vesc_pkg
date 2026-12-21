import QtQuick 2.15

Item {
    property string pkgName: "Sampled Data"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "main.lisp"
    property string pkgQml: ""
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "sampled_data.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // Motor controllers. The lib reports firmware that still takes the samples itself.
    function isCompatible (fwRxParams) {
        return fwRxParams.hwTypeStr().toLowerCase() == "vesc" && fwRxParams.major >= 8
    }
}
