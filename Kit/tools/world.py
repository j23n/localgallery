#!/usr/bin/env python3
"""Makes Kit/Sources/GalleryPlaces/WorldData.swift, the outlines of all
countries for the small map that the app draws itself.

They come from Natural Earth (https://www.naturalearthdata.com, public domain),
at 1:50 million:

    curl -O https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_50m_admin_0_countries.geojson
    Kit/tools/world.py ne_50m_admin_0_countries.geojson

Natural Earth draws borders as they are controlled. Here Crimea belongs to
Ukraine, as the United Nations see it.

They're in the code rather than in a file next to it. When an app was built
before, Xcode didn't always copy a new file into it, and the map was all sea.

The data, little-endian, in Base64:
    "WLD1", the number of outlines as UInt32
    for each outline, the number of its points as UInt32, then the points:
    longitude and latitude in 1/100 degree as Int16. The last point isn't the
    first one again. An outline across the date line goes on past 180 degrees.
"""
import base64
import json
import pathlib
import struct
import sys


def outline(ring):
    """In 1/100 degree, about a kilometer, without points that fall together."""
    points = []
    for longitude, latitude in ring:
        point = (round(longitude * 100), round(latitude * 100))
        if not points or points[-1] != point:
            points.append(point)
    if points[0] == points[-1]:
        points.pop()
    # The data is cut at the date line. Of each cut, only the ends are left.
    return [
        point for i, point in enumerate(points)
        if not abs(points[i - 1][0]) == abs(point[0]) == abs(points[(i + 1) % len(points)][0]) == 18000
    ]


def joined(a, b):
    """One outline around two that touch along a line, or None when they don't."""
    shared = set(a) & set(b)
    if len(shared) < 2:
        return None

    def rest(ring):
        """From the end of the shared line around to its start."""
        ends = [i for i, point in enumerate(ring) if point in shared and ring[(i + 1) % len(ring)] not in shared]
        if len(ends) != 1:
            return None
        ring = ring[ends[0]:] + ring[:ends[0]]
        return ring[:next(i for i in range(1, len(ring)) if ring[i] in shared) + 1]

    first, second = rest(a), rest(b)
    if not first or not second or first[-1] != second[0] or first[0] != second[-1]:
        return None
    return first + second[1:-1]


def inside(ring, west, east, south, north):
    return all(west <= x <= east and south <= y <= north for x, y in ring)


countries = {}
for country in json.load(open(sys.argv[1], encoding="utf-8"))["features"]:
    shape = country["geometry"]
    polygons = shape["coordinates"] if shape["type"] == "MultiPolygon" else [shape["coordinates"]]
    rings = [ring for ring in map(outline, (ring for polygon in polygons for ring in polygon)) if len(ring) > 2]
    countries[country["properties"]["ADM0_A3"]] = rings

russia, ukraine = countries["RUS"], countries["UKR"]
crimea = next(ring for ring in russia if inside(ring, 3200, 3700, 4400, 4700))
russia.remove(crimea)
mainland = max(ukraine, key=len)
ukraine[ukraine.index(mainland)] = joined(mainland, crimea)

# Without the cut, there's no border at the date line.
for ring in [ring for ring in russia if inside(ring, -18000, -16900, 6000, 7300)]:
    russia.remove(ring)
    ring = [(x + 36000, y) for x, y in ring]
    other = next((other for other in russia if joined(other, ring)), None)
    if other:
        russia.remove(other)
        ring = joined(other, ring)
    russia.append(ring)

outlines = [ring for rings in countries.values() for ring in rings]
data = b"WLD1" + struct.pack("<I", len(outlines))
for ring in outlines:
    data += struct.pack("<I", len(ring)) + b"".join(struct.pack("<hh", *point) for point in ring)
target = pathlib.Path(__file__).parent.parent / "Sources/GalleryPlaces/WorldData.swift"
target.write_text(f"""// swift-format-ignore-file

/// The outlines of all countries, made by `Kit/tools/world.py` from Natural
/// Earth's data, which is in the public domain. `WorldOutline` reads them.
let worldData = "{base64.b64encode(data).decode()}"
""")
print(f"{len(outlines)} outlines, {sum(map(len, outlines))} points, {len(data)} bytes")
