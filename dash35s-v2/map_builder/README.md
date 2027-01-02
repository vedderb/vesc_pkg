# Map builder

Makes the maps of this package from an OpenStreetMap extract. The code that draws them is in `../map_lib`.

## Build a map

```sh
python3 -m pip install -r requirements.txt
curl -L -o sweden.osm.pbf https://download.geofabrik.de/europe/sweden-latest.osm.pbf
python3 map_builder.py sweden.osm.pbf SWE.NVA
```

Upload `SWE.NVA` on the package page, or copy it to the folder `NAV` of the SD card.
Roads, lakes, wide rivers and street names are in the same file.

| Option | Description |
| --- | --- |
| `--simplify 12` | How much the shapes are simplified, in projected metres. Higher values make the file smaller. |
| `--min-water 5000` | The smallest lake, in square metres |
| `--no-water` | Leave out lakes and rivers |

The sea is not on the map, as OpenStreetMap only has its coastline. A lake that the extract cuts off is left out.
The script needs free space next to the output for the positions of all points, about twice the size of the extract or more for a country. It removes them when it is done, but not when it is killed.

Sweden takes about 6 minutes and is 46 MB.

## File format

All numbers are little endian. `NVA` and the version 2, the number of cells and the CRC32 of the directory come first. The directory has the x and y of each cell, and the offset, compressed size, size and CRC32 of its data. A cell is 16384 projected metres wide and is compressed with deflate:

- The number of roads, their size in bytes, the number of names, the number of outlines and their size in bytes, 32 bits each.
- **Water:** the outlines of lakes and of the islands in them. They do not overlap, and are cut at the border of the cell.
- **Roads**, with the ones that are drawn on top last. The first byte has the kind in bits 0 to 3: track, footpath, stairs, small road, large road, motorway and cycle path. Bits 4 to 7 are free, and roads of unknown kinds are not drawn.
- **Names:** the position in the cell, the lowest zoom, the length in bytes and the text as UTF-8. The font has ASCII and the letters from `À` to `ſ`, see `../font/make_map_font.lbm`.

Outlines and roads have the number of points, and the steps from the corner of the cell to the first point and between the points. They are in units of 4 metres, zigzag encoded with 7 bits in each byte.

A change that `../map_lib` can not read needs a new version number, there and in `map_builder.py` and `ui.qml`. Maps with a 0 are for the Dash 35S package.

© OpenStreetMap contributors. [Open Database License](https://www.openstreetmap.org/copyright).
