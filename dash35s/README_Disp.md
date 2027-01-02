# Dash35S

VESC Dash35S UI

## Package Page

The page of this package in VESC Tool has all settings of the display, sets what a short, long and double press of each button does, and uploads and deletes maps.

## Maps

Maps are .NVA files, made from an OpenStreetMap extract with the script in map_builder next to this package in the vesc_pkg repository. Map data © OpenStreetMap contributors, ODbL.

The code that reads and draws them is in this package. It needs a firmware where native libraries can read files. Maps for the Dash 35S v2 package do not work in this one, and the other way around.

## Changelog

**Version 0.3 (2027-01-02)**

* The package has the code that draws the map, as it is no longer in the firmware. Maps look the same, and those that were made before still work.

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
