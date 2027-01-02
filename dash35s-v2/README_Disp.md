# Dash35S v2

VESC Dash35S UI with cycle paths, footpaths, tracks, stairs and lakes on the map, and people nearby. It uses the same settings as the Dash 35S package, so they stay when one replaces the other.

## Package Page

The page of this package in VESC Tool has all settings of the display, sets what a short, long and double press of each button does, and uploads and deletes maps.

## Maps

Maps are .NVA files, made from an OpenStreetMap extract with the script in map_builder next to this package in the vesc_pkg repository. Map data © OpenStreetMap contributors, ODbL.

The code that reads and draws them is in this package. It needs a firmware where native libraries can read files. Maps for the Dash 35S package do not work in this one, and the other way around.

## People Nearby

With **Share position** the display sends its position every second with ESP-NOW, and shows others that do the same on the map. It is off until it is turned on, on the Map tab of the package page or under Pages in the settings of the display.

* Everyone in range can receive the position, not only those with a VESC display. It is not encrypted.
* Someone is shown for 10 seconds after the last message. A dot at the edge of the map is somebody outside of it.
* The display has to be on WiFi channel 1. It is, unless it is connected to the WiFi of a router on another channel.
* It needs a GPS position, and nothing is sent without one.

## Changelog

**Version 2.0 (2027-01-02)**

* Different lines on the map for motorways, large roads, small roads, cycle paths, footpaths, tracks and stairs
* Lakes and wide rivers on the map
* Street names in the font of the display, with letters such as å, ä and ö. Maps that were made before need to be made again for those letters.
* The package has the code that draws the map, so that it no longer depends on the version of the firmware
* Share position: people nearby are shown on the map

**Version 0.2 (2026-12-28)**

* Fixed that + and - were swapped, and removed the setting to swap them
* Clicks act at once instead of waiting for a double click
* A single click of + and - zooms the map and steps through the cells
* Fixed a crash when the selected ESC has never sent anything
* The current limits are read from every ESC with the code server, not only with Dash ESC
* Added a package page with all settings, button functions and map upload
* Trip logs can have up to 10 Hz, and can be longer
* Trip logs have the motor current, and the values of all ESCs and the BMS on the CAN-bus as in Log UI
* Fixed that the display showed the pitch in radians, and that trip logs had the wrong unit for it
* The second click of a double click has to come within 0.18 s
* A double press that is set to Nothing does nothing. It went to the previous page when the short press was Next page. The default double press of M is Previous page, and displays that are set up already keep Nothing until it is changed.
* Fixed that the display changed page or opened the settings when pages were turned on or off
* Fixed that GPS could not be selected as the speed source on the package page
* Fewer drive modes than the selected one switches to neutral and not to reverse, and there are at least two
* Fixed that the display stayed in neutral when the battery messages stopped while charging
* Fixed that the header sometimes kept the old background when the theme was changed

**Version 0.1 (2026-12-12)**

* Initial Release
