<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# @deckyard/geo

Reads GPX, KML, KMZ, GeoJSON and the GML geometry subset into one
[`Document`](reference/cheatsheet.md) and writes any of them back out. On top
of the model: great-circle distances and bearings, track statistics,
simplification, point-in-polygon tests, geohashes and map tiles.

This deck is part of [Deckyard](https://github.com/deckyard), community decks for [Jennifer](https://jennifer-lang.dev/).

```jennifer
use io;
import "@deckyard/geo/" as geo;

def doc as geo.Document init geo.open("hike.gpx");
io.printf("%s\n", geo.describe($doc));
io.printf("%f|prec=1 km\n", geo.trackDistance($doc.tracks[0]) / 1000.0);

geo.save($doc, "hike.kml");
```

The trailing slash in the import resolves to the entry module. A conversion
is one call:

```jennifer
geo.convertFile("hike.gpx", "hike.geojson");
```

GPX loses least in a conversion: it is the only one of the five that keeps
routes apart from tracks and has a place for a per-point timestamp.
[Formats](guide/formats.md) has the full table.

## Guides

| Page | Covers |
|---|---|
| [The model](guide/model.md) | points, paths, documents |
| [Formats](guide/formats.md) | reading, writing, converting, what survives |
| [GPX](guide/gpx.md) | GPX 1.0 and 1.1 |
| [KML and KMZ](guide/kml.md) | placemarks, folders, geometries, the zip |
| [GeoJSON](guide/geojson.md) | features, collections, geometries |
| [GML geometry](guide/gml.md) | the subset, and axis order |
| [Measuring](guide/measuring.md) | distance, bearing, statistics, simplification |
| [Addressing](guide/addressing.md) | geohashes and map tiles |
| [Errors](guide/errors.md) | the error kinds, and what a reader raises on or works around |

Runnable programs:
[`examples/`](https://github.com/deckyard/deck-geo/tree/main/examples).

## Trademarks

Google Earth™ and Google Maps™ are trademarks of Google LLC. Bing™ is a
trademark of Microsoft Corporation. OpenStreetMap™ is a trademark of the
OpenStreetMap Foundation. Garmin™ is a trademark of Garmin Ltd. or its
subsidiaries. Other product and company names may be trademarks of their
respective owners. They are used only to identify the products whose formats
and tile schemes this deck works with. This deck is an independent project,
not affiliated with, sponsored or endorsed by any of them.
