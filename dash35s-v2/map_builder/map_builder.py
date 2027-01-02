"""Pack roads, water and street names from a Geofabrik OSM extract into one NVA file."""

import argparse
import math
import sqlite3
import struct
import tempfile
import unicodedata
import zlib
from contextlib import closing
from pathlib import Path

import osmium
import shapely
from shapely.geometry import LineString, Polygon

CELL = 16384
QUANTUM = 4
MAX_MAP_BYTES = 512_000_000
MAX_CELL_BYTES = 8 * 1024 * 1024
HEADER = struct.Struct("<4sII")
ENTRY = struct.Struct("<iiIIII")
# The numbers of road_kind_t in lispif_nav_extensions.c. Higher ones are drawn on top.
TRACK, FOOTPATH, STAIRS, SMALL, LARGE, MOTORWAY, CYCLEWAY = range(7)
LARGE_ROADS = {"trunk", "primary", "secondary", "tertiary"}
PAVED = {"paved", "asphalt", "concrete", "paving_stones", "sett", "cobblestone", "compacted", "fine_gravel"}
NO_LAKE = {"wastewater", "basin", "pool", "swimming_pool", "fountain"}
CLOSED = {"abandoned", "construction", "disused", "planned", "proposed", "razed"}
NOT_A_WAY = {"corridor", "platform", "rest_area", "services"}

def project(lon, lat):
    lat = max(-85.05112878, min(85.05112878, lat))
    return (
        6378137 * math.radians(lon),
        6378137 * math.asinh(math.tan(math.radians(lat))),
    )


def varint(data, value):
    value = (value << 1) ^ (value >> 31)
    while value >= 128:
        data.append((value & 127) | 128)
        value >>= 7
    data.append(value)


def encode_points(data, points, x, y):
    varint(data, len(points))
    last_x, last_y = x * (CELL // QUANTUM), y * (CELL // QUANTUM)
    for px, py in points:
        varint(data, px - last_x)
        varint(data, py - last_y)
        last_x, last_y = px, py


def in_font(ch):
    return " " <= ch <= "~" or "À" <= ch <= "ſ"


def street_name(name):
    # Letters that are not in the font of the map lose their accents, or are left out
    text = ""
    for ch in unicodedata.normalize("NFC", name):
        text += ch if in_font(ch) else unicodedata.normalize("NFKD", ch)
    data = "".join(ch for ch in text if in_font(ch)).strip().encode()
    return data[:28].decode(errors="ignore").strip().encode() # Not in the middle of a letter


def road_kind(highway, tags):
    bicycle = tags.get("bicycle")
    if highway == "motorway" or tags.get("motorroad") == "yes":
        return MOTORWAY
    if highway == "steps":
        return STAIRS
    shared = bicycle == "designated" and highway in {"footway", "pedestrian", "path", "track", "bridleway"}
    if highway == "cycleway" or shared or (highway == "footway" and bicycle == "yes"):
        return CYCLEWAY
    if highway in {"footway", "pedestrian"} or (highway == "path" and tags.get("surface") in PAVED):
        return FOOTPATH
    if highway in {"path", "track", "bridleway"}:
        return TRACK
    return LARGE if highway in LARGE_ROADS else SMALL


class Reader(osmium.SimpleHandler):
    def __init__(self, database, tolerance, min_water):
        super().__init__()
        self.database = database
        self.tolerance = tolerance
        self.min_water = min_water
        self.roads = []
        self.labels = []
        self.water = []

    def way(self, way):
        if "highway" not in way.tags:
            return
        highway = way.tags["highway"].removesuffix("_link")
        if highway in CLOSED or highway in NOT_A_WAY or way.tags.get("area") == "yes":
            return
        # Pavements and crossings end up on top of the street. The ones for bicycles connect the cycle paths.
        bicycles = way.tags.get("bicycle") in {"yes", "designated"}
        if highway in {"footway", "path"} and way.tags.get(highway) in {"sidewalk", "crossing"} and not bicycles:
            return
        nodes = [project(n.lon, n.lat) for n in way.nodes if n.location.valid()]
        if len(nodes) < 2 or len(nodes) != len(way.nodes):
            return
        kind = road_kind(highway, way.tags)
        road = LineString(nodes)
        points = []
        for x, y in road.simplify(self.tolerance, preserve_topology=False).coords:
            point = round(x / QUANTUM), round(y / QUANTUM)
            if not points or points[-1] != point:
                points.append(point)
        for start in range(0, len(points) - 1, 127):
            self.add_road(points[start : start + 128], kind)
        self.add_label(road, street_name(way.tags.get("name", "")), kind)
        if len(self.roads) >= 8192:
            self.flush()

    def area(self, area):
        tags = area.tags
        if tags.get("natural") != "water" and tags.get("waterway") != "riverbank" and tags.get("landuse") != "reservoir":
            return
        if tags.get("water") in NO_LAKE or tags.get("intermittent") == "yes":
            return
        for outer in area.outer_rings():
            shape = Polygon([project(n.lon, n.lat) for n in outer],
                            [[project(n.lon, n.lat) for n in inner] for inner in area.inner_rings(outer)])
            # Projected metres are longer than real ones far from the equator
            scale = math.cos(math.radians(outer[0].lat))
            # A river consists of many pieces, and a small one that is missing would be a gap in it
            river = tags.get("waterway") == "riverbank" or tags.get("water") in {"river", "canal"}
            if shape.area * scale * scale >= self.min_water or (river and self.min_water < math.inf):
                self.add_water(shape)

    def add_water(self, shape):
        shape = shapely.make_valid(shape.simplify(self.tolerance))
        left, bottom, right, top = shape.bounds
        for x in range(int(left // CELL), int(right // CELL) + 1):
            for y in range(int(bottom // CELL), int(top // CELL) + 1):
                part = shapely.clip_by_rect(shape, x * CELL, y * CELL, (x + 1) * CELL, (y + 1) * CELL)
                if not part.is_empty:
                    self.water.append((x, y, shapely.to_wkb(part)))

    def add_road(self, points, kind):
        xs, ys = zip(*points)
        step = CELL // QUANTUM
        for x in range(min(xs) // step, max(xs) // step + 1):
            for y in range(min(ys) // step, max(ys) // step + 1):
                data = bytearray([kind])
                encode_points(data, points, x, y)
                self.roads.append((x, y, kind, data))

    def add_label(self, road, name, kind):
        if not name or road.length < 80:
            return
        point = road.interpolate(0.5, normalized=True)
        x, y = int(point.x // CELL), int(point.y // CELL)
        self.labels.append((
            x, y, name, int(point.x - x * CELL), int(point.y - y * CELL),
            14 if kind in {LARGE, MOTORWAY} else 15, road.length,
        ))

    def flush(self):
        self.database.executemany("INSERT INTO roads VALUES (?, ?, ?, ?)", self.roads)
        self.database.executemany("INSERT INTO water VALUES (?, ?, ?)", self.water)
        self.database.executemany(
            """
            INSERT INTO labels VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (x, y, name) DO UPDATE SET
                dx=excluded.dx, dy=excluded.dy, zoom=excluded.zoom, length=excluded.length
            WHERE excluded.length > labels.length
            """,
            self.labels,
        )
        self.roads.clear()
        self.labels.clear()
        self.water.clear()


def read_source(database, source, tolerance, min_water, folder):
    database.executescript("""
        CREATE TABLE roads (x INTEGER, y INTEGER, kind INTEGER, data BLOB);
        CREATE TABLE water (x INTEGER, y INTEGER, shape BLOB);
        CREATE TABLE labels (
            x INTEGER, y INTEGER, name BLOB, dx INTEGER, dy INTEGER,
            zoom INTEGER, length REAL, PRIMARY KEY (x, y, name)
        ) WITHOUT ROWID;
    """)
    reader = Reader(database, tolerance, min_water)
    with database:
        # The positions of all points of a country need several GB, so they are in a file and not in memory
        reader.apply_file(str(source), locations=True, idx=f"sparse_file_array,{folder / 'points'}",
                          filters=[osmium.filter.KeyFilter("highway", "natural", "waterway", "landuse")])
        reader.flush()
        database.execute("CREATE INDEX road_cells ON roads(x, y)")
        database.execute("CREATE INDEX water_cells ON water(x, y)")


def encode_water(shapes, x, y):
    """The outlines of the lakes and islands in a cell, and how many there are."""
    # Shapes that overlap would become land where they do
    water = shapely.union_all([shapely.from_wkb(shape) for shape in shapes])
    data = bytearray()
    count = 0
    for part in shapely.get_parts(water):
        if part.geom_type != "Polygon":
            continue # Clipping can leave lines and points at the border of the cell
        for ring in [part.exterior, *part.interiors]:
            points = []
            for px, py in ring.coords[:-1]:
                point = round(px / QUANTUM), round(py / QUANTUM)
                if not points or points[-1] != point:
                    points.append(point)
            if len(points) >= 3:
                encode_points(data, points, x, y)
                count += 1
    return data, count


def pack_cell(database, x, y):
    roads = database.execute("SELECT data FROM roads WHERE x=? AND y=? ORDER BY kind", (x, y)).fetchall()
    geometry = b"".join(data for (data,) in roads)
    shapes = database.execute("SELECT shape FROM water WHERE x=? AND y=?", (x, y)).fetchall()
    water, rings = encode_water([shape for (shape,) in shapes], x, y)
    labels = database.execute(
        "SELECT dx, dy, zoom, name FROM labels WHERE x=? AND y=? "
        "ORDER BY zoom, length DESC, name LIMIT 4096",
        (x, y),
    ).fetchall()
    data = bytearray(struct.pack("<IIIII", len(roads), len(geometry), len(labels), rings, len(water)))
    data.extend(water)
    data.extend(geometry)
    for dx, dy, zoom, name in labels:
        data.extend(struct.pack("<HHBB", dx, dy, zoom, len(name)))
        data.extend(name)
    if len(data) > MAX_CELL_BYTES:
        raise ValueError(f"Cell {x}, {y} exceeds 8 MiB")
    encoder = zlib.compressobj(6, wbits=-15)
    packed = encoder.compress(data) + encoder.flush()
    if len(packed) > MAX_CELL_BYTES:
        raise ValueError(f"Compressed cell {x}, {y} exceeds 8 MiB")
    return packed, len(data), zlib.crc32(data)


def write_map(database, output):
    cells = database.execute(
        "SELECT x, y FROM roads UNION SELECT x, y FROM labels UNION SELECT x, y FROM water ORDER BY x, y"
    ).fetchall()
    if not 0 < len(cells) <= 200_000:
        raise ValueError("Map must contain 1 to 200,000 cells")

    directory = bytearray()
    with output.open("wb") as stream:
        stream.seek(HEADER.size + len(cells) * ENTRY.size)
        for x, y in cells:
            packed, raw_size, checksum = pack_cell(database, x, y)
            offset = stream.tell()
            if offset + len(packed) > MAX_MAP_BYTES:
                raise ValueError("Map exceeds 512 MB. Increase --simplify or use a smaller extract.")
            stream.write(packed)
            directory.extend(ENTRY.pack(x, y, offset, len(packed), raw_size, checksum))
        stream.seek(0)
        stream.write(HEADER.pack(b"NVA\2", len(cells), zlib.crc32(directory)))
        stream.write(directory)
    return len(cells)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="OpenStreetMap .osm.pbf extract")
    parser.add_argument("output", type=Path, help="Output .NVA file")
    parser.add_argument("--simplify", type=float, default=12, help="Tolerance in projected metres")
    parser.add_argument("--min-water", type=float, default=5000, help="Smallest lake in square metres")
    parser.add_argument("--no-water", action="store_true", help="Leave out lakes and rivers")
    args = parser.parse_args()
    if not math.isfinite(args.simplify) or args.simplify < 0:
        parser.error("--simplify must be a finite non-negative number")
    if args.source.resolve() == args.output.resolve():
        parser.error("The input and output must be different files")
    if args.output.suffix.lower() != ".nva":
        parser.error("The output filename must end in .NVA")
    args.output.parent.mkdir(parents=True, exist_ok=True)

    try:
        with tempfile.TemporaryDirectory(dir=args.output.parent) as folder:
            temporary = Path(folder)
            archive = temporary / "map.nva"
            with closing(sqlite3.connect(temporary / "roads.db")) as database:
                print(f"Reading {args.source.name}", flush=True)
                read_source(database, args.source, args.simplify, math.inf if args.no_water else args.min_water, temporary)
                print("Packing the cells", flush=True)
                count = write_map(database, archive)
            archive.replace(args.output)
    except (OSError, RuntimeError, ValueError, sqlite3.Error) as exc:
        parser.exit(1, f"{exc}\n")
    print(f"{args.output}: {count:,} cells, {args.output.stat().st_size:,} bytes")


if __name__ == "__main__":
    main()
