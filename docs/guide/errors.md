<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# Errors

Every failure is an `Error` with `kind` `"geo"` (`ERROR_KIND`), except a
reached cap - nesting past `MAX_NESTING`, a KMZ past its caps, `resample`
past `MAX_RESAMPLE_POINTS`, more than 100 different prefixes on the points of
one GPX element, a file past the 256 MiB of `fs.readBytes`, text past the caps of `json.decode` or
`xml.decode` (passed on unchanged) - which is kind `"limit"`.

```jennifer
try {
    def doc as geo.Document init geo.open("not-a-track.gpx");
} catch (e) {
    io.printf("%s\n", $e.message);
}
```

A reader raises on: a root element of another format, a coordinate that is
not a number or lies outside -90..90 / -180..180, a GML coordinate list that
does not divide into whole positions, JSON that is not GeoJSON, a KMZ with no
KML inside or one past `MAX_KMZ_ENTRY_BYTES` / `MAX_KMZ_TOTAL_BYTES`, an
extension that names no format, and nesting deeper than `MAX_NESTING` (100).

Damage a reader can work around is not an error. A file cut short yields the
points written before the cut, a GPX point left unclosed mid-file is dropped
without hiding the points after it, an unknown entity is left as written, and
markup the model does not cover is ignored. `tools/fuzz.j` checks this line on
every commit with about 1,800 seeded inputs (truncated, byte-bent and
type-swapped fixtures): each either reads into points that are all on the
Earth, and survives a write and re-read in all four text formats, or raises
`kind` `"geo"` (or `"limit"` for a cap).

Nothing beyond the five predefined XML entities and numeric character
references is expanded, and no external entity is fetched. A KMZ entry that
inflates past `MAX_KMZ_ENTRY_BYTES` (16 MiB), or an archive past
`MAX_KMZ_TOTAL_BYTES` (64 MiB) in all, is refused rather than unpacked: see
[KML and KMZ](kml.md).
