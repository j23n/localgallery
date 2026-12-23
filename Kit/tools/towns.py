#!/usr/bin/env python3
"""Makes Kit/Sources/GalleryPlaces/Towns/towns.bin, the list of towns that
names the places of photos.

The towns come from GeoNames (https://www.geonames.org, CC BY 4.0): all with
at least 1000 people, as the Python package geonamescache has them.

    pip download --no-deps --no-binary :all: geonamescache==3.0.2
    tar xzf geonamescache-3.0.2.tar.gz
    Kit/tools/towns.py geonamescache-3.0.2/geonamescache/data/cities1000.json

The file, little-endian:
    "TWN1", the number of towns as UInt32
    64801 x UInt32   for each cell of 1 degree, the number of its first town,
                     then the number of towns; cells go from the south pole
                     north, and in each row from 180 degrees west to the east
    16 bytes a town  latitude and longitude in 1/100000 degree as Int32,
                     radius in 100 m as UInt16, country as 2 letters,
                     where its name starts as UInt32
    the names        UTF-8, each ended by a zero byte. In a town of at least
                     15000 people, its names in other languages follow the
                     first one, each after a tab: a search finds those too.
"""
import json
import math
import pathlib
import struct
import sys
import unicodedata


def folded(name):
    """As a search compares names."""
    return "".join(c for c in unicodedata.normalize("NFKD", name) if not unicodedata.combining(c)).lower()


def other_names(town):
    """In Latin letters, without codes such as CGN and without names that a
    search finds through one before."""
    known, others = [folded(town["name"])], []
    for name in town["alternatenames"]:
        if len(name) < 3 or name.isupper() or not name[0].isupper() or "LATIN" not in unicodedata.name(name[0], ""):
            continue
        # "Lungsod ng" is "city of" in Cebuano.
        if name.startswith("Lungsod") or "\t" in name or any(folded(name) in other for other in known):
            continue
        known.append(folded(name))
        others.append(name)
    return others


towns = []
for town in json.load(open(sys.argv[1], encoding="utf-8")).values():
    name, country = town["name"], town["countrycode"]
    # Many towns in the United States share a name.
    if country == "US" and town["admin1code"]:
        name += ", " + town["admin1code"]
    latitude, longitude = round(town["latitude"] * 1e5), round(town["longitude"] * 1e5)
    # About the built-up area: cities have some 8000 people on a square kilometer.
    radius = min(65535, round(math.sqrt(town["population"] / 8000 / math.pi) * 10))
    if town["population"] >= 15000:
        name = "\t".join([name, *other_names(town)])
    row, column = min(179, latitude // 100000 + 90), min(359, longitude // 100000 + 180)
    towns.append((row * 360 + column, latitude, longitude, radius, country, name))
towns.sort()

starts, names = [], bytearray()
records = bytearray()
for number, (cell, latitude, longitude, radius, country, name) in enumerate(towns):
    while len(starts) <= cell:
        starts.append(number)
    records += struct.pack("<iiH2sI", latitude, longitude, radius, country.encode("ascii"), len(names))
    names += name.encode("utf-8") + b"\0"
while len(starts) <= 64800:
    starts.append(len(towns))

target = pathlib.Path(__file__).parent.parent / "Sources/GalleryPlaces/Towns/towns.bin"
target.write_bytes(b"TWN1" + struct.pack("<I", len(towns)) + struct.pack("<64801I", *starts) + records + names)
print(f"{len(towns)} towns, {target.stat().st_size} bytes")
