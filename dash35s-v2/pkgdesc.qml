import QtQuick 2.15

Item {
    property string pkgName: "Dash 35S v2"
    property string pkgDescriptionMd: "README_Disp-gen.md"
    property string pkgLisp: "main.lisp"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "dash35s-v2.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    function isCompatible (fwRxParams) {
        var hwName = fwRxParams.hw.toLowerCase();
        var fwName = fwRxParams.fwName.toLowerCase();

        var hwType = fwRxParams.hwTypeStr().toLowerCase();		


        if (hwType == "vesc bms") {
            return false
        }
        
        if (hwType != "custom module") {
            return false
        }

        var res = false
        if (hwName == "dash35s") {
            res = true
        }

        return res
    }
}
