# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# geo - the GML geometry subset.
# Spliced into geo.j via include - not a standalone module.

/** The namespace a GML 3.2 document declares. */
export def const GML_NAMESPACE as string init "http://www.opengis.net/gml/3.2";

/**
 * The `srsName` {@link writeGml} writes: WGS 84, latitude first.
 *
 * The short `EPSG:4326` that most tools write is read longitude first; see
 * {@link readGml}.
 */
export def const GML_CRS as string init "urn:ogc:def:crs:EPSG::4326";

/**
 * The reference system in force for an element: its own attributes, or the
 * nearest enclosing element's.
 *
 * @field name {string} the `srsName`, or `""`
 * @field dimension {string} the `srsDimension` as written, or `""`
 */
def struct GmlSrs {
    name as string,
    dimension as string
};

/**
 * Read the geometries out of a GML document.
 *
 * A subset: GML (ISO 19136) is a framework that application schemas build
 * formats from, so this reads the geometry vocabulary that WFS responses and
 * embedded GML share:
 *
 *   `Point`, `LineString`, `LinearRing`, `Curve`, `Polygon`
 *   `MultiPoint`, `MultiCurve`, `MultiGeometry`, `MultiSurface`
 *   `pos`, `posList` and the deprecated `coordinates` (with its `cs`, `ts`
 *   and `decimal` separators)
 *
 * Geometries are found at any depth (to `MAX_NESTING`), so an unknown
 * application schema still reads. A feature's `name` or `gml:name` names the
 * geometries inside it. A `Polygon` yields one track per ring, interior rings
 * included.
 *
 * Only WGS 84 degrees are read: a geometry whose `srsName` is not a name of
 * EPSG 4326, EPSG 4979 or CRS84 raises. Axis order: `pos` and `posList` are
 * latitude first when the `srsName` is absent or the `urn:` or
 * `opengis.net/def/crs/` name of an EPSG code, and longitude first for CRS84
 * and the short `EPSG:4326`. The `srsName` nearest the geometry applies, as
 * does the nearest `srsDimension` (2 or 3): a `pos` must have that many
 * numbers, or 2 or 3 when none is stated, and a `posList` is divided by it, or
 * by 2. `coordinates` is always read `lon,lat`.
 *
 * @param text {string} the document
 * @return {Document} the geometries it held
 * @throws {Error} when the text holds no XML element, a coordinate does not parse
 *   or is out of range, a geometry's `srsName` is another reference system, a
 *   `pos` or a list does not divide into positions, or a `coordinates` element
 *   names the same separator twice or one that is not a single character other
 *   than a digit or a sign; kind `"limit"` when
 *   the nesting passes `MAX_NESTING`
 * @example
 *   def doc as geo.Document init geo.readGml(fs.readString("features.gml"));
 */
export func readGml(text as string) as Document {
    return readGmlBytes(encoding.encode("utf-8", $text));
}

/**
 * Read a GML document from its bytes.
 *
 * What {@link open} calls, so a file is scanned as read rather than decoded
 * to a string first.
 *
 * @param src {bytes} the document, as UTF-8
 * @return {Document} the geometries it held
 * @throws {Error} when the bytes are not XML, or a coordinate does not parse
 */
func readGmlBytes(src as bytes) {
    def root as Node init rootNode($src);
    def out as Document init document();
    def rootCrs as GmlSrs init inheritedCrs($src, $root, GmlSrs{name: "", dimension: ""});
    # A bare <gml:Point> or <gml:LineString> is a whole GML document, and is
    # what a WFS hands back for a single geometry - so the root is a candidate
    # geometry, not just a container to look inside.
    if (isGmlGeometry(localName($root.name))) {
        return mergeDocument($out, gmlGeometry($src, $root, "", $rootCrs, 0));
    }
    def top as list of Node init childNodes($src, $root.openEnd, $root.innerEnd);
    $out.name = childText($src, $top, "name");
    return collectGml($out, $src, $top, "", $rootCrs, 0);
}

/**
 * Walk a GML document, collecting every geometry at any depth.
 *
 * Contributions are appended into local lists and the document is assembled
 * once, rather than merged per node. Merging per node copies the accumulated
 * lists every time, which is quadratic in the number of features: 2,000
 * `featureMember`s took 14 seconds that way, and a 20,000-feature WFS response
 * would have taken a quarter of an hour.
 *
 * @param into {Document} the document to fill in
 * @param src {bytes} the whole document
 * @param nodes {list of Node} the children to walk
 * @param name {string} the name inherited from the enclosing feature
 * @param crs {GmlSrs} the reference system inherited from an enclosing element
 * @param depth {int} how many elements deep this call is
 * @return {Document} a fresh document; the argument is not changed
 * @throws {Error} when a coordinate does not parse, or the nesting is too deep
 */
func collectGml(
    into as Document,
    src as bytes,
    nodes as list of Node,
    name as string,
    crs as GmlSrs,
    depth as int) {
    checkDepth($depth, "GML elements");
    def waypoints as list of Point init $into.waypoints;
    def routes as list of Route init $into.routes;
    def tracks as list of Track init $into.tracks;
    for (def node in $nodes) {
        def got as Document init gmlNode($src, $node, $name, $crs, $depth);
        for (def p in $got.waypoints) {
            $waypoints[] = $p;
        }
        for (def r in $got.routes) {
            $routes[] = $r;
        }
        for (def t in $got.tracks) {
            $tracks[] = $t;
        }
    }
    def out as Document init $into;
    $out.waypoints = $waypoints;
    $out.routes = $routes;
    $out.tracks = $tracks;
    return $out;
}

/**
 * What one element of a GML document contributes.
 *
 * A geometry contributes itself; anything else with content is descended into,
 * carrying its own `name` and `srsName` inwards.
 *
 * @param src {bytes} the whole document
 * @param node {Node} the element
 * @param name {string} the name inherited from the enclosing feature
 * @param crs {GmlSrs} the reference system inherited from an enclosing element
 * @param depth {int} how many elements deep this call is
 * @return {Document} only what this element and its children contributed
 * @throws {Error} when a coordinate does not parse, or the nesting is too deep
 */
func gmlNode(src as bytes, node as Node, name as string, crs as GmlSrs, depth as int) {
    def kind as string init localName($node.name);
    def here as GmlSrs init inheritedCrs($src, $node, $crs);
    if (isGmlGeometry($kind)) {
        return gmlGeometry($src, $node, $name, $here, $depth);
    }
    if ($node.openEnd >= $node.innerEnd) {
        return document();
    }
    def inner as list of Node init childNodes($src, $node.openEnd, $node.innerEnd);
    def label as string init featureName($src, $inner, $name);
    return collectGml(document(), $src, $inner, $label, $here, $depth + 1);
}

/**
 * The reference system in force for an element.
 *
 * @param src {bytes} the whole document
 * @param node {Node} the element
 * @param inherited {GmlSrs} what the enclosing element declared
 * @return {GmlSrs} this element's `srsName` and `srsDimension`, each
 *   inherited when absent
 */
func inheritedCrs(src as bytes, node as Node, inherited as GmlSrs) {
    def out as GmlSrs init $inherited;
    def name as string init nodeAttr($src, $node, "srsName");
    if ($name != "") {
        $out.name = $name;
    }
    def dimension as string init nodeAttr($src, $node, "srsDimension");
    if ($dimension != "") {
        $out.dimension = $dimension;
    }
    return $out;
}

/**
 * The name a feature element gives what is inside it.
 *
 * @param src {bytes} the whole document
 * @param inner {list of Node} the feature's children
 * @param inherited {string} the name from further out
 * @return {string} this feature's `name`, or the inherited one
 */
func featureName(src as bytes, inner as list of Node, inherited as string) {
    def found as string init childText($src, $inner, "name");
    if ($found != "") {
        return $found;
    }
    return $inherited;
}

/**
 * Whether a local name is a GML geometry this deck reads.
 *
 * @param name {string} the element's local name
 * @return {bool} whether it is one of the geometries in the subset
 */
func isGmlGeometry(name as string) {
    if ($name == "Point" or $name == "LineString" or $name == "LinearRing") {
        return true;
    }
    if ($name == "Curve" or $name == "Polygon" or $name == "MultiPoint") {
        return true;
    }
    return $name == "MultiCurve" or $name == "MultiGeometry" or $name == "MultiSurface";
}

/**
 * Read one GML geometry.
 *
 * @param src {bytes} the whole document
 * @param node {Node} the geometry element
 * @param name {string} what to call what comes out of it
 * @param crs {GmlSrs} the reference system in force
 * @param depth {int} how many elements deep this call is
 * @return {Document} a document holding only what this geometry contributed
 * @throws {Error} when a coordinate does not parse, or the nesting is too deep
 */
func gmlGeometry(src as bytes, node as Node, name as string, crs as GmlSrs, depth as int) {
    def kind as string init localName($node.name);
    def out as Document init document();
    if (isGmlMulti($kind)) {
        def inner as list of Node init childNodes($src, $node.openEnd, $node.innerEnd);
        return collectGml($out, $src, $inner, $name, $crs, $depth + 1);
    }
    def points as list of Point init gmlPositions($src, $node, $crs, $depth);
    if (len($points) == 0) {
        return $out;
    }
    if ($kind == "Point") {
        def p as Point init $points[0];
        $p.name = $name;
        $out.waypoints = [$p];
        return $out;
    }
    $out.tracks = [track($name, $points)];
    return $out;
}

/**
 * Whether a local name is a GML aggregate rather than a single geometry.
 *
 * @param name {string} the element's local name
 * @return {bool} whether its children are themselves geometries
 */
func isGmlMulti(name as string) {
    return $name == "MultiPoint" or $name == "MultiCurve" or $name == "MultiGeometry" or
        $name == "MultiSurface" or $name == "Polygon";
}

/**
 * Every position inside a geometry element, at any depth.
 *
 * GML wraps its coordinate lists in a different intermediate element for each
 * geometry - `exterior` / `LinearRing` for a polygon, `segments` /
 * `LineStringSegment` for a curve - so the coordinate carriers are gathered by
 * descending rather than by knowing each shape's schema.
 *
 * @param src {bytes} the whole document
 * @param node {Node} the geometry element
 * @param crs {GmlSrs} the reference system in force
 * @param depth {int} how many elements deep this call is
 * @return {list of Point} the positions, in document order
 * @throws {Error} when a coordinate does not parse, or the nesting is too deep
 */
func gmlPositions(src as bytes, node as Node, crs as GmlSrs, depth as int) {
    checkDepth($depth, "GML elements");
    def out as list of Point init [];
    def fields as list of Node init childNodes($src, $node.openEnd, $node.innerEnd);
    for (def field in $fields) {
        def kind as string init localName($field.name);
        def here as GmlSrs init inheritedCrs($src, $field, $crs);
        def found as list of Point init positionsOf($src, $field, $kind, $here, $depth);
        for (def p in $found) {
            $out[] = $p;
        }
    }
    return $out;
}

/**
 * The positions one child of a geometry carries.
 *
 * @param src {bytes} the whole document
 * @param field {Node} the child element
 * @param kind {string} the child's local name
 * @param crs {GmlSrs} the reference system in force
 * @param depth {int} how many elements deep this call is
 * @return {list of Point} what it carried, or nothing
 * @throws {Error} when a coordinate does not parse, or the nesting is too deep
 */
func positionsOf(src as bytes, field as Node, kind as string, crs as GmlSrs, depth as int) {
    if ($kind == "pos") {
        return parseGmlPos(nodeText($src, $field), $crs);
    }
    if ($kind == "posList") {
        return parseGmlTuples(nodeText($src, $field), gmlDimension($crs.dimension), $crs.name);
    }
    if ($kind == "coordinates") {
        # always longitude first, but only in a system this deck reads
        gmlLatitudeFirst($crs.name);
        return gmlCoordinates($src, $field);
    }
    if ($field.openEnd < $field.innerEnd) {
        return gmlPositions($src, $field, $crs, $depth + 1);
    }
    return [];
}

/**
 * The positions of a GML 2 `<coordinates>` element, always `lon,lat[,ele]`.
 *
 * Its attributes name the separators: `ts` between tuples (default
 * whitespace), `cs` between the numbers of a tuple (default `,`) and `decimal`
 * for the decimal point (default `.`). A separator that is whitespace matches
 * any run of whitespace, as the default `ts` does.
 *
 * @param src {bytes} the whole document
 * @param node {Node} the `coordinates` element
 * @return {list of Point} the positions, in order
 * @throws {Error} when a separator is not one allowed or two are the same character, a
 *   tuple has not two or three numbers, or one does not parse or is out of range
 */
func gmlCoordinates(src as bytes, node as Node) {
    def text as string init nodeText($src, $node);
    def ts as string init gmlSeparator($src, $node, "ts", " ");
    def cs as string init gmlSeparator($src, $node, "cs", ",");
    def point2 as string init gmlSeparator($src, $node, "decimal", ".");
    if ($ts == " " and $cs == "," and $point2 == ".") {
        return parseCoordinates($text);
    }
    if ($ts == $cs or $ts == $point2 or $cs == $point2) {
        fail("GML coordinates separators ts " + quoted($ts) + ", cs " + quoted($cs) +
            " and decimal " + quoted($point2) + " are not all different");
    }
    def out as list of Point init [];
    for (def tuple in splitOn($text, $ts)) {
        def numbers as list of string init whitespaceFields($tuple);
        if ($cs != " ") {
            # an empty member is an error, not one to skip
            $numbers = strings.split($tuple, $cs);
        }
        if ($point2 != ".") {
            def plain as list of string init [];
            for (def n in $numbers) {
                $plain[] = strings.replace($n, $point2, ".");
            }
            $numbers = $plain;
        }
        $out[] = tuplePoint($numbers, $tuple);
    }
    return $out;
}

/**
 * One separator attribute of a GML `<coordinates>` element.
 *
 * @param src {bytes} the whole document
 * @param node {Node} the `coordinates` element
 * @param attr {string} `ts`, `cs` or `decimal`
 * @param fallback {string} the separator when the attribute is absent or empty
 * @return {string} the separator; any whitespace comes back as `" "`
 * @throws {Error} when it is longer than one character, a digit or a sign
 */
func gmlSeparator(src as bytes, node as Node, attr as string, fallback as string) {
    def stated as string init nodeAttr($src, $node, $attr);
    if ($stated == "") {
        return $fallback;
    }
    if (len(whitespaceFields($stated)) == 0) {
        return " ";
    }
    if (len($stated) != 1 or strings.contains("0123456789+-", $stated)) {
        fail("GML coordinates separator " + $attr + " " + quoted($stated) +
            " is not one character other than a digit or a sign");
    }
    return $stated;
}

/**
 * Split text into the non-empty pieces between separators.
 *
 * @param text {string} the text to split
 * @param sep {string} the separator; `" "` means any run of XML whitespace
 * @return {list of string} the pieces, trimmed of XML whitespace, empty ones dropped
 */
func splitOn(text as string, sep as string) {
    if ($sep == " ") {
        return whitespaceFields($text);
    }
    def out as list of string init [];
    for (def piece in strings.split($text, $sep)) {
        def trimmed as string init regex.replace(XML_SPACE_ENDS, $piece, "");
        if ($trimmed != "") {
            $out[] = $trimmed;
        }
    }
    return $out;
}

/**
 * How many numbers one position of a `posList` takes.
 *
 * `srsDimension` states it, on the `posList` or an element around it; without
 * one, two is the only safe assumption, because a flat list of numbers cannot
 * be split any other way.
 *
 * @param stated {string} the `srsDimension` in force, or `""`
 * @return {int} 2 or 3
 * @throws {Error} when `srsDimension` is neither
 */
func gmlDimension(stated as string) {
    if ($stated == "") {
        return 2;
    }
    # Compared as a float before any rounding: 1e300 does not fit an int, and
    # rounding first accepted 2.4 as 2.
    def dimension as float init number($stated, "srsDimension");
    if ($dimension != 2.0 and $dimension != 3.0) {
        fail("srsDimension " + quoted($stated) + " is not 2 or 3");
    }
    return math.round($dimension);
}

/**
 * Parse a GML `<pos>`: one position.
 *
 * @param text {string} the element's content
 * @param crs {GmlSrs} the reference system in force
 * @return {list of Point} the position, alone in a list
 * @throws {Error} when it has not as many numbers as `srsDimension` says, or without one
 *   not 2 or 3, or a number does not parse
 */
func parseGmlPos(text as string, crs as GmlSrs) {
    def count as int init len(whitespaceFields($text));
    if ($count < 2 or $count > 3) {
        fail("a GML position has two or three numbers, not " + convert.toString($count));
    }
    if ($crs.dimension != "" and gmlDimension($crs.dimension) != $count) {
        fail("a GML position of " + convert.toString($count) + " numbers does not match" +
            " srsDimension " + quoted($crs.dimension));
    }
    return parseGmlTuples($text, $count, $crs.name);
}

/**
 * Parse a whitespace-separated run of GML coordinate numbers.
 *
 * @param text {string} the element's content
 * @param stride {int} how many numbers one position takes, 2 or 3
 * @param crs {string} the `srsName` in force
 * @return {list of Point} the positions, in order
 * @throws {Error} when the count is not a whole number of positions, one does not parse, or
 *   `crs` is not a name of WGS 84
 */
func parseGmlTuples(text as string, stride as int, crs as string) {
    def fields as list of string init whitespaceFields($text);
    if (len($fields) % $stride != 0) {
        fail("a GML coordinate list of " + convert.toString(len($fields)) +
            " numbers does not divide into positions of " + convert.toString($stride));
    }
    def latFirst as bool init gmlLatitudeFirst($crs);
    def out as list of Point init [];
    for (def i as int init 0; $i + $stride <= len($fields); $i = $i + $stride) {
        $out[] = gmlPoint($fields, $i, $stride, $latFirst);
    }
    return $out;
}

/**
 * One position out of a run of GML numbers.
 *
 * @param fields {list of string} every number in the list
 * @param at {int} where this position starts
 * @param stride {int} how many numbers one position takes
 * @param latFirst {bool} whether the CRS puts latitude first
 * @return {Point} the position
 * @throws {Error} when a number does not parse, or a coordinate is out of range
 */
func gmlPoint(fields as list of string, at as int, stride as int, latFirst as bool) {
    def first as float init number($fields[$at], "a GML coordinate");
    def second as float init number($fields[$at + 1], "a GML coordinate");
    def lat as float init $first;
    def lon as float init $second;
    if (not $latFirst) {
        $lat = $second;
        $lon = $first;
    }
    checkCoord($lat, $lon);
    def out as Point init point($lat, $lon);
    if ($stride > 2) {
        $out = withElevation($out, number($fields[$at + 2], "a GML elevation"));
    }
    return $out;
}

/**
 * The OGC names read with latitude first, in lower case: WGS 84 (EPSG 4326,
 * three-dimensional 4979) and ETRS89 (EPSG 4258, three-dimensional 4937) as a
 * URN or an `opengis.net/def/crs/` URL.
 */
def const DEGREES_LATITUDE_FIRST as string init '^(?:urn:(?:x-)?ogc:def:crs:epsg:(?:[0-9.]*:)?|' +
    'https?://(?:www\.)?opengis\.net/def/crs/epsg/[0-9.]+/)(?:4326|4979|4258|4937)$';

/**
 * The names read with longitude first, in lower case: CRS84 (`h` with a
 * height) in each spelling, and `EPSG:4326`, `4979`, `4258` or `4937` in the
 * short form or as a GML 2 URL.
 */
def const DEGREES_LONGITUDE_FIRST as string init '^(?:' +
    'urn:(?:x-)?ogc:def:crs:(?:ogc|crs):(?:[0-9.]*:)?(?:crs:?)?84h?|' +
    'https?://(?:www\.)?opengis\.net/def/crs/ogc/[0-9.]+/crs84h?|(?:ogc:)?crs:?84h?|' +
    '(?:epsg:|https?://(?:www\.)?opengis\.net/gml/srs/epsg\.xml#)(?:4326|4979|4258|4937))$';

/**
 * Whether a CRS name puts latitude before longitude.
 *
 * The URN form of EPSG:4326 is latitude first, as is its
 * `http://www.opengis.net/def/crs/EPSG/0/4326` spelling and the GML default
 * when nothing is stated. The short `EPSG:4326` form is what tools write when they
 * mean longitude first, and `CRS:84` says so outright.
 *
 * @param crs {string} the `srsName`, or `""`
 * @return {bool} whether latitude comes first
 * @throws {Error} when the name is not one of WGS 84 or ETRS89 in
 *   degrees
 */
func gmlLatitudeFirst(crs as string) {
    def name as string init strings.lower(regex.replace(XML_SPACE_ENDS, $crs, ""));
    if ($name == "") {
        return true;
    }
    if (regex.matches(DEGREES_LATITUDE_FIRST, $name)) {
        return true;
    }
    if (not regex.matches(DEGREES_LONGITUDE_FIRST, $name)) {
        fail("srsName " + quoted($crs) + " is not WGS 84 or ETRS89 (EPSG 4326, 4979, 4258, 4937" +
            " or CRS84)");
    }
    return false;
}

/**
 * Write a document as a GML 3.2 feature collection.
 *
 * One `featureMember` per waypoint, route and track segment, holding a
 * `gml:Point` or a `gml:LineString` with a `gml:posList`, in {@link GML_CRS}
 * (latitude first). Positions are two-dimensional, so elevations are dropped,
 * as are descriptions, symbols and times; a path of fewer than two points is
 * skipped. Not schema-valid against any application schema, since GML has no
 * generic one.
 *
 * @param doc {Document} what to write
 * @return {string} a GML 3.2 feature collection
 * @example
 *   fs.writeString("out.gml", geo.writeGml($doc));
 */
export func writeGml(doc as Document) as string {
    def parts as list of string init [];
    $parts[] = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n";
    $parts[] = "<gml:FeatureCollection xmlns:gml=\"" + GML_NAMESPACE + "\">\n";
    $parts[] = element("gml:name", $doc.name, 1);
    for (def wpt in $doc.waypoints) {
        $parts[] = gmlMember($wpt.name, gmlPointElement($wpt, 3));
    }
    for (def rte in $doc.routes) {
        $parts[] = gmlLineMember($rte.name, $rte.points);
    }
    for (def trk in $doc.tracks) {
        for (def seg in $trk.segments) {
            $parts[] = gmlLineMember($trk.name, $seg.points);
        }
    }
    $parts[] = "</gml:FeatureCollection>\n";
    return strings.join($parts, "");
}

/**
 * Write one `gml:featureMember`.
 *
 * @param name {string} what to call the feature
 * @param geometry {string} the geometry element, already rendered
 * @return {string} the member
 */
func gmlMember(name as string, geometry as string) {
    def parts as list of string init [indent(1) + "<gml:featureMember>\n"];
    $parts[] = indent(2) + "<gml:Feature>\n";
    $parts[] = element("gml:name", $name, 3);
    $parts[] = $geometry;
    $parts[] = indent(2) + "</gml:Feature>\n";
    $parts[] = indent(1) + "</gml:featureMember>\n";
    return strings.join($parts, "");
}

/**
 * Write one `gml:featureMember` holding a `LineString`, or nothing.
 *
 * @param name {string} what to call the feature
 * @param points {list of Point} the path, in order
 * @return {string} the member, or `""` when there is no line to draw
 */
func gmlLineMember(name as string, points as list of Point) {
    if (len($points) < 2) {
        return "";
    }
    return gmlMember($name, gmlLineElement($points, 3));
}

/**
 * Write one `gml:Point`.
 *
 * @param p {Point} the position
 * @param depth {int} how far to indent it
 * @return {string} the element
 */
func gmlPointElement(p as Point, depth as int) {
    def parts as list of string init [];
    $parts[] = indent($depth) + "<gml:Point srsName=\"" + GML_CRS + "\">\n";
    $parts[] = element("gml:pos", gmlTuple($p), $depth + 1);
    $parts[] = indent($depth) + "</gml:Point>\n";
    return strings.join($parts, "");
}

/**
 * Write one `gml:LineString`.
 *
 * @param points {list of Point} the path, in order
 * @param depth {int} how far to indent it
 * @return {string} the element
 */
func gmlLineElement(points as list of Point, depth as int) {
    def tuples as list of string init [];
    for (def p in $points) {
        $tuples[] = gmlTuple($p);
    }
    def head as string init indent($depth) + "<gml:LineString srsName=\"" + GML_CRS + "\">\n";
    def list2 as string init indent($depth + 1) + "<gml:posList srsDimension=\"2\">" +
        strings.join($tuples, " ") + "</gml:posList>\n";
    return $head + $list2 + indent($depth) + "</gml:LineString>\n";
}

/**
 * One point as a GML coordinate pair.
 *
 * Latitude first, matching {@link GML_CRS}.
 *
 * @param p {Point} the point
 * @return {string} `lat lon`
 */
func gmlTuple(p as Point) {
    return decimal($p.lat, COORD_PLACES) + " " + decimal($p.lon, COORD_PLACES);
}
