<!-- SPDX-License-Identifier: LGPL-3.0-only -->
<!-- SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev> -->

# Memory

Why the KML and GML readers scan instead of parsing, and why the GPX reader
decodes first. Jennifer's `xml.decode` builds a tree of the whole document,
all live at once. The scanner keeps memory proportional to the result instead;
a whole-document tree is smaller and faster than the scan on current
interpreters, so GPX decodes first ([GPX: tree first](#gpx-tree-first)). KML
and GML still scan.

## What the deck does instead

`src/topics/scan.j` walks element boundaries over the raw `bytes`:

- `nextChild` yields one direct child at a time. A `<trkseg>` has as many
  children as the track has points, so a list of them would be the largest
  thing in the program. `childNodes` returns a list and is used only where the
  count is known to be small: a document header, a waypoint's fields.
- The hot primitives are native. `binary.indexOf` finds the next `<`;
  `binary.slice` plus one value comparison tests a probe. An interpreted loop
  per byte is many times slower than the native form.
- Element names are matched with their boundaries respected. `<trk` occurs
  inside every one of a track's `<trkpt>`s, so a bare substring search sends
  every GPX track down the nesting-aware slow path; `openTagAt` checks the
  following byte.
- `decodeLeaf` hands each **leaf** - a `<trkpt>`, a `<wpt>` - to
  `xml.decode`. One native parse of a 200-byte element beats an interpreted
  walk of its children by more than an order of magnitude, and the tree alive
  at any moment covers one point rather than the document.

- Close tags are found with one native search for `</name`, plus searches for
  `<name` and `<!` bounded by that close tag. Only a same-name nested element
  or a comment/CDATA section inside the element takes the walk in
  `nestedClose`, which keeps each event kind's next position and searches
  again only once passed, so it is linear in the element. A name probe that
  hits a longer name (`<trk` in `<trkpt`) switches to one native search per
  spelling that can end the name (`exactTagAt`) instead of a step per hit.
  GPX points never contain their own name, so they are read as leaves
  (`leafClose`): the close search stops at the next `<trkpt`, and an unclosed
  point costs no more than a closed one.

The scanner finds boundaries; the interpreter's parser reads fields. Entity
decoding, CDATA and attribute quoting for the structural elements are the
scanner's own (`xmlUnescape`, `nodeText`, `nodeAttr`), covering the same
ground as `xml.decode` with one deliberate difference: an unknown entity is
left standing rather than raising, because a GIS exporter writing `&deg;`
should not make a track log unreadable. `decodeLeaf` keeps the same rule for
leaves: when `xml.decode` rejects one, it retries with every unknown `&...;`
escaped (`escapeUnknownEntities`).

## What it costs

**The scan is slower in wall-clock time than building a tree.** Its memory is
proportional to the result rather than to the file: the points must fit, not a
tree of the document. The per-point cost of the scan is in the interpreted
walk (`readNode`, `endOfOpenTag`) and in `decodeLeaf`'s per-leaf
`xml.decode`.

## The remaining cost is value semantics

A segment's points pass out of `readGpxSegment`, into the `Segment` literal,
into the segments list, into the `Track` and into the document. The
interpreter borrows read-only parameters and hands a returned value on without
a copy, so `jennifer profile --allocs` over a GPX read shows no list copies.
What is left is two copies of one `Point` per point, inside `withElevation`
and `withTime` (`model.j`); they are garbage at once and do not add to the
peak.

Merging per feature copies the whole accumulated list each time, so a reader
that accumulates that way is quadratic in the feature count. The GeoJSON and
GML readers append into local lists and assemble the document once, and
`testReadGeojsonScalesToManyFeatures` reads a collection large enough that a
return to the quadratic form shows up in the suite's runtime.

Two consequences for callers:

- **Read once.** `geo.open` costs what it costs; calling it twice costs
  twice.
- **Work from a flat list.** `trackPoints` once into a local, then measure,
  simplify and write from that, rather than reaching through
  `$doc.tracks[0].segments[0].points` repeatedly. Each of those is a copy.

The input buffer itself is **not** among the copies: passing `bytes` to a
function does not deep-copy it, which is what makes the scanner's shape viable.

## Writing

Every writer renders into a `list of string` and joins once; no tree is
built. `decimal()` formats with `%f|trim=true` rather than a loop per
character, and `writeGpxPoint` calls `element()` only for present fields and
`xmlEscape` only for text with something to escape.

## GPX: tree first

`readGpx` and `readGpxBytes` (so `openGpx`, `open` and `readText` for GPX)
run `xml.decode` on the whole document, a leading byte-order mark stripped.
`readGpxTree` walks the tree into the `Document`. The scanner path,
`readGpxScan`, is unchanged and runs when:

- `xml.decode` raises: malformed or truncated markup, an unknown entity
  (`&deg;`), bytes that are not UTF-8, nesting past 1,000 levels (64 on
  `jennifer-tiny`), or more than 2,097,152 nodes (262,144 on `jennifer-tiny`;
  `MaxDecodedNodes` in `jennifer/internal/limits/nesting_*.go`). Elements,
  attributes and text runs count; a track point with elevation, time and an
  extensions block makes about 12, so `jennifer-tiny` reads files past about 21,000 such points with
  the scanner;
- `treeMatchesScan` finds a well-formed construct the scanner reads
  differently from the tree (below).

Both run before the first point is read. Errors the walk raises (a missing,
unparseable or out-of-range coordinate or elevation) propagate, with the
scanner's `kind` and message, in the scanner's order: waypoints, then routes,
then tracks. Both paths read points through `pointsFrom`.

Why both: `jennifer-tiny` rejects a long track as a decode bomb, and
`xml.decode` is strict where the scanner reads damage (truncation, an
unclosed point mid-file, unknown entities, undeclared prefixes).

`treeMatchesScan` sends a decoded document to the scanner when it holds:

| Construct | What the scanner does differently |
|---|---|
| `<!DOCTYPE` | ends it at the first `>`, inside an internal subset |
| `<!-->`, `<!--->` | finds the comment's `-->` inside its own `<!--` |
| `&#+65;`, `&#x+41;` | leaves the reference standing; `xml.decode` reads the sign |
| a processing instruction inside the root, or a second one | does not skip it in close searches |
| `<![CDATA[` inside a comment | splits field text at it |
| an element 102 levels deep (`DEEP_PATH`) | takes 102 nested elements of one name as unclosed (`nestedClose`) |
| a point holding an element of its written name, or a point name outside a point position | ends the point at the inner open tag (`leafClose`) |
| points of one kind under two written names | nothing; the point check needs one name |
| a header, route or track field with element children, or `<![CDATA[` in its text | keeps the children's text (`textOnly`); splits at the opener (`cdataText`) |
| `xmlns` on a `<rte>`, `<trk>` or `<trkseg>` | decodes points against the root's bindings only |

The point check counts open tags of the written name in the text
(`strings.count`, six name endings) against the points the tree holds, so an
occurrence in a comment also sends the document to the scanner. `creator` is
read from the bytes with the scanner's `nodeAttr`: `xml.decode` normalises
tabs and newlines in attribute values to spaces and prefers `creator` to
`x:creator`.

Points are read per parent, not per point. `treePoints` runs one native
`xml.findAll` per field (`*:trkpt/*:ele[1]` lists the first `<ele>` of each
point that has one); when every point or none holds each field, the lists
line up and `pointsFrom` reads each point by index. Otherwise each point is
read with `gpxPoint`, a lookup per field. A point starts as a copy of a blank
`Point` (a struct literal costs more) and is filled in place, rather than
through `withElevation` and `withTime`, which copy it. Coordinates that match
`NUMBER_PATTERN` as written are converted in one `try`; anything else goes
through `number()`, which raises the deck's error.

The tree path is several times faster than the scanner and peaks somewhat
higher, since the tree stays live while the points are built.

On `jennifer-tiny`, `decodeFits` estimates the nodes before decoding
(`decodeNodes`: elements are `<` less `</`, `<?`, `<!`; attributes `="` and
`='`; text runs `>` not followed by `<`; the estimate lands within a few nodes
of the decoded count) and sends a document over `TINY_DECODE_NODES` (2^18) to
the scanner, so a document over the cap is not parsed in full before it fails.
A wrong estimate only changes the path.

Of the tree path's time, `xml.decode` and the checks are a small part. The
rest is the interpreter: per point about 25 statements and 15 native calls, a
`Point` copy and append, and the copies that put the point list into a
`Segment`, the segment list into a `Track` and the tracks into the
`Document`.

Parity is tested in `gpx_test.j`: `testReadGpxTreeMatchesScanOnEveryFuzzInput`
rebuilds the GPX inputs of `tools/fuzz.j` and compares both readers on each
one the tree reader takes, and one test per row of the table above asserts
the scanner reads it.

## If this needs to be faster

In rough order of expected return:

1. **Decode the whole document in KML and GML**, as GPX does
   ([GPX: tree first](#gpx-tree-first)), with the scanner as fallback.
2. **A streaming reader.** `readGpx` necessarily materialises a whole
   `Document`. An API handing each point to a callback as it is read would let
   a caller measure a 100 MB track in constant memory. The scanner already
   supports that; the model does not expose it.
3. **Native help.** Most of the remaining wall-clock is interpreter overhead
   per statement, which nothing in the deck can fix.
