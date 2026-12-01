"""Rebuild App/TripPlaces.sqlite from the GeoNames cities1000.zip public download.

Usage: python3 build-gazetteer.py /path/to/cities1000.zip /new/path/TripPlaces.sqlite
Source https://download.geonames.org/export/dump/cities1000.zip
GeoNames, CC BY 4.0, https://creativecommons.org/licenses/by/4.0/
Only public place names, regional codes, timezone names and coordinates are included.
"""

import io
import math
import sqlite3
import sys
import zipfile
from pathlib import Path

source, destination = map(Path, sys.argv[1:])
with destination.open("xb"):
    pass
with sqlite3.connect(destination) as database, zipfile.ZipFile(source) as archive:
    database.execute("CREATE TABLE place (cell INTEGER, id INTEGER, lat INTEGER, lon INTEGER, name TEXT, country TEXT, zone TEXT, PRIMARY KEY (cell,id)) WITHOUT ROWID")
    with io.TextIOWrapper(archive.open("cities1000.txt"), encoding="utf-8") as cities:
        for line in cities:
            fields = line.rstrip("\n").split("\t")
            if fields[6] != "P":
                continue
            lat, lon = map(float, fields[4:6])
            cell = (math.floor(lat) + 90) * 360 + (math.floor(lon) + 180) % 360
            database.execute("INSERT INTO place VALUES (?,?,?,?,?,?,?)", (
                cell, int(fields[0]), round(lat * 100000), round(lon * 100000), fields[1], fields[8], fields[17]
            ))
