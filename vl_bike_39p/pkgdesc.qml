import QtQuick 2.15

Item {
    property string pkgName: "VL Bike 39P"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "code.lbm"
    property string pkgQml: "ui.qml"
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "vl_bike_39p.vescpkg"
    property string icon: "icon.svg"
    property string iconLight: "icon_light.svg"

    // The motor controllers with the 39-pin connector
    function isCompatible (fwRxParams) {
        var hwName = fwRxParams.hw.toLowerCase();
        var hwType = fwRxParams.hwTypeStr().toLowerCase();
        return hwType == "vesc" && (hwName.startsWith("maxim") || hwName.startsWith("pronto"));
    }
}
