# Map builder

Makes the maps of this package from an OpenStreetMap extract. The code that draws them is in `../map_lib`.

## Build a map

```sh
python3 -m pip install -r requirements.txt
curl -L -o poland.osm.pbf https://download.geofabrik.de/europe/poland-latest.osm.pbf
python3 map_builder.py poland.osm.pbf POL.NVA
```

Upload `POL.NVA` on the package page, or copy it to the folder `NAV` of the SD card.
Roads and street names are in the same file.

With `--simplify 12` the shapes are simplified by up to 12 projected metres, which is the default. Higher values make the file smaller.

## File format

All numbers are little endian. `NVA` and a 0, the number of cells and the CRC32 of the directory come first. The directory has the x and y of each cell, and the offset, compressed size, size and CRC32 of its data. A cell is 16384 projected metres wide and is compressed with deflate:

- The number of roads, their size in bytes and the number of names, 32 bits each.
- **Roads:** 1 for a large road and 0 for others, the number of points, and the steps from the corner of the cell to the first point and between the points. They are in units of 4 metres, zigzag encoded with 7 bits in each byte.
- **Names:** the position in the cell, the lowest zoom, the length and the text.

Maps with a 2 after `NVA` are for the Dash 35S v2 package.

© OpenStreetMap contributors. [Open Database License](https://www.openstreetmap.org/copyright).
