import QtQuick 2.15

Item {
    property string pkgName: "VL IO 39P"
    property string pkgDescriptionMd: "README.md"
    property string pkgLisp: "code.lbm"
    property string pkgQml: ""
    property bool pkgQmlIsFullscreen: false
    property string pkgOutput: "vl_io_39p.vescpkg"

    // The Express in VESC Maxim, Maxim+ and Pronto
    function isCompatible (fwRxParams) {
        var hwName = fwRxParams.hw.toLowerCase();
        var hwType = fwRxParams.hwTypeStr().toLowerCase();
        return hwType == "custom module" && hwName == "str365 io";
    }
}
