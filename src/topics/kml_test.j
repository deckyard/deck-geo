# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# geo - white-box tests for the kml topic.
# Spliced into geo_test.j via include - run with:
#   jennifer test src/geo_test.j

/** A KML 2.2 document with a prefixed root, a folder, a point and a line. */
func kmlFixture() {
    def parts as list of string init [];
    $parts[] = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n";
    $parts[] = "<kml:kml xmlns:kml=\"http://www.opengis.net/kml/2.2\">\n";
    $parts[] = "  <kml:Document><kml:name>Tyrol</kml:name>\n";
    $parts[] = "  <kml:description>Alpine</kml:description>\n";
    $parts[] = "  <kml:Placemark><kml:name>Nordkette</kml:name>\n";
    $parts[] = "    <kml:Point><kml:coordinates>11.3889,47.3122,2334";
    $parts[] = "</kml:coordinates></kml:Point></kml:Placemark>\n";
    $parts[] = "  <kml:Folder><kml:name>Routes</kml:name>\n";
    $parts[] = "    <kml:Placemark><kml:name>Ridge</kml:name>\n";
    $parts[] = "      <kml:LineString><kml:coordinates>\n";
    $parts[] = "        11.3889,47.3122,2334\n        11.3950,47.3140,2410\n";
    $parts[] = "      </kml:coordinates></kml:LineString></kml:Placemark>\n";
    $parts[] = "  </kml:Folder>\n  </kml:Document>\n</kml:kml>\n";
    return strings.join($parts, "");
}

func testReadKmlReadsTheDocumentHeader() {
    def doc as Document init readKml(kmlFixture());
    testing.assertEqual($doc.name, "Tyrol");
    testing.assertEqual($doc.desc, "Alpine");
}

func testReadKmlReadsAPointAsAWaypoint() {
    def doc as Document init readKml(kmlFixture());
    testing.assertEqual(len($doc.waypoints), 1);
    def w as Point init $doc.waypoints[0];
    testing.assertEqual($w.name, "Nordkette");
    # KML writes lon,lat - the opposite of GPX - and this is where that is fixed
    testing.assertEqual($w.lat, 47.3122);
    testing.assertEqual($w.lon, 11.3889);
    testing.assertEqual($w.ele, 2334.0);
    testing.assertTrue($w.hasElevation);
}

func testReadKmlDescendsIntoAFolder() {
    def doc as Document init readKml(kmlFixture());
    testing.assertEqual(len($doc.tracks), 1);
    testing.assertEqual($doc.tracks[0].name, "Ridge");
    testing.assertEqual(len(trackPoints($doc.tracks[0])), 2);
}

func testReadKmlReadsAnUnprefixedDocument() {
    def text as string init "<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document>" +
        "<Placemark><name>P</name><Point><coordinates>11,47</coordinates>" +
        "</Point></Placemark></Document></kml>";
    def doc as Document init readKml($text);
    testing.assertEqual(len($doc.waypoints), 1);
    testing.assertEqual($doc.waypoints[0].lat, 47.0);
}

func testReadKmlReadsAPolygonAsItsOuterRing() {
    def text as string init "<kml><Document><Placemark><name>Fence</name><Polygon>" +
        "<outerBoundaryIs><LinearRing><coordinates>" +
        "0,0 1,0 1,1 0,1 0,0</coordinates></LinearRing></outerBoundaryIs>" +
        "</Polygon></Placemark></Document></kml>";
    def doc as Document init readKml($text);
    testing.assertEqual(len($doc.tracks), 1);
    testing.assertEqual(len(trackPoints($doc.tracks[0])), 5);
}

func testReadKmlDropsTheHolesOfAPolygonWithAnEmptyOuterRing() {
    # the inner ring is a hole, not the shape: an empty outer ring leaves nothing
    def text as string init "<kml><Placemark><name>Hole</name><Polygon>" +
        "<outerBoundaryIs><LinearRing><coordinates></coordinates></LinearRing>" +
        "</outerBoundaryIs><innerBoundaryIs><LinearRing><coordinates>" +
        "0.1,0.1 0.2,0.1 0.2,0.2 0.1,0.1</coordinates></LinearRing>" +
        "</innerBoundaryIs></Polygon></Placemark></kml>";
    def doc as Document init readKml($text);
    testing.assertEqual(len($doc.tracks), 0);
    testing.assertEqual(len($doc.waypoints), 0);
}

func testIsGeometryCoversOnlyShapesWithCoordinates() {
    testing.assertTrue(isGeometry("Point"));
    testing.assertTrue(isGeometry("LineString"));
    testing.assertTrue(isGeometry("LinearRing"));
    testing.assertTrue(isGeometry("Polygon"));
    # gx:Track carries <gx:coord> and <when>, not <coordinates>; it is not read
    testing.assertFalse(isGeometry("Track"));
}

func testReadKmlUnwrapsAMultiGeometry() {
    def text as string init "<kml><Document><Placemark><name>Both</name>" +
        "<MultiGeometry><Point><coordinates>11,47</coordinates></Point>" +
        "<LineString><coordinates>11,47 12,48</coordinates></LineString>" +
        "</MultiGeometry></Placemark></Document></kml>";
    def doc as Document init readKml($text);
    testing.assertEqual(len($doc.waypoints), 1);
    testing.assertEqual(len($doc.tracks), 1);
}

func testReadKmlWithNoDocumentElement() {
    # a Placemark straight under <kml> is legal and turns up in the wild
    def text as string init "<kml><Placemark><Point><coordinates>11,47" +
        "</coordinates></Point></Placemark></kml>";
    def doc as Document init readKml($text);
    testing.assertEqual(len($doc.waypoints), 1);
}

func testReadKmlKeepsTheStyleUrlAsTheSymbol() {
    def text as string init "<kml><Document><Placemark><styleUrl>#pin</styleUrl>" +
        "<Point><coordinates>11,47</coordinates></Point></Placemark></Document></kml>";
    testing.assertEqual(readKml($text).waypoints[0].sym, "#pin");
}

func failOnNonKmlRoot() {
    readKml("<gpx><wpt lat=\"1\" lon=\"1\" /></gpx>");
}

func failOnCoordinatesWithNoComma() {
    def text as string init "<kml><Placemark><Point><coordinates>11 47" +
        "</coordinates></Point></Placemark></kml>";
    readKml($text);
}

func failOnCoordinatesOutsideTheWorld() {
    def text as string init "<kml><Placemark><Point><coordinates>11,91" +
        "</coordinates></Point></Placemark></kml>";
    readKml($text);
}

func failOnOverNestedKml() {
    # 10,000 nested folders is a 170 KB file that would otherwise take half an
    # hour to walk: the cost of descending is quadratic in the depth
    def deep as string init strings.replicate("<Folder>", MAX_NESTING + 2);
    def shut as string init strings.replicate("</Folder>", MAX_NESTING + 2);
    readKml("<kml><Document>" + $deep + $shut + "</Document></kml>");
}

func testReadKmlRefusesPathologicalNesting() {
    testing.assertThrows("failOnOverNestedKml", "limit");
}

func testReadKmlAcceptsNestingUpToTheCeiling() {
    def deep as string init strings.replicate("<Folder>", 20);
    def shut as string init strings.replicate("</Folder>", 20);
    def mark as string init "<Placemark><Point><coordinates>11,47</coordinates>" +
        "</Point></Placemark>";
    def doc as Document init readKml("<kml><Document>" + $deep + $mark + $shut + "</Document>" +
        "</kml>");
    testing.assertEqual(len($doc.waypoints), 1);
}

func testReadKmlRejectsWhatItCannotRead() {
    testing.assertThrows("failOnNonKmlRoot", ERROR_KIND);
    testing.assertThrows("failOnCoordinatesWithNoComma", ERROR_KIND);
    testing.assertThrows("failOnCoordinatesOutsideTheWorld", ERROR_KIND);
}

func testParseCoordinatesHandlesWhitespaceAndElevation() {
    def text as string init "\n  11.3889,47.3122,2334\n  11.3950,47.3140\n";
    def points as list of Point init parseCoordinates($text);
    testing.assertEqual(len($points), 2);
    testing.assertEqual($points[0].ele, 2334.0);
    testing.assertTrue($points[0].hasElevation);
    testing.assertFalse($points[1].hasElevation);
}

func testParseCoordinatesOfNothing() {
    testing.assertEqual(len(parseCoordinates("   \n  ")), 0);
    testing.assertEqual(len(parseCoordinates("")), 0);
}

func testWhitespaceFields() {
    testing.assertEqual(whitespaceFields(" a  b\n\tc "), ["a", "b", "c"]);
    testing.assertEqual(len(whitespaceFields("   ")), 0);
    testing.assertEqual(whitespaceFields("\r\na\r\n\tb"), ["a", "b"]);
    testing.assertEqual(whitespaceFields("ab"), ["ab"]);
    # only XML whitespace separates: a no-break space is part of the field
    testing.assertEqual(whitespaceFields("a\u00a0b c"), ["a\u00a0b", "c"]);
}

func failOnALongTupleWithNoComma() {
    readKml("<kml><Placemark><Point><coordinates>" + strings.replicate("1", 200000) +
        "</coordinates></Point></Placemark></kml>");
}

func testReadKmlRefusesALongBadTupleQuicklyWithAShortMessage() {
    # Building the token a character at a time is quadratic: 200,000 characters
    # take 13 s, and the message would carry all of them. 2 s is 100 times the
    # linear cost; quoted() caps the echo at 48 characters plus its length.
    def started as int init time.unixMilliseconds(time.now());
    def message as string init "";
    try {
        failOnALongTupleWithNoComma();
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        $message = $e.message;
    }
    testing.assertTrue(time.unixMilliseconds(time.now()) - $started < 2000);
    testing.assertContains($message, "has no comma");
    testing.assertContains($message, "(200000 characters)");
    testing.assertTrue(len($message) < 200);
}

func testWriteKmlStructure() {
    def doc as Document init document();
    $doc.name = "Tyrol";
    $doc.waypoints = [named(point(47.3122, 11.3889), "Nordkette")];
    def text as string init writeKml($doc);
    testing.assertTrue(strings.startsWith($text, "<?xml version=\"1.0\""));
    testing.assertContains($text, KML_NAMESPACE);
    testing.assertContains($text, "<Placemark>");
    # longitude first, as KML wants
    testing.assertContains($text, "<coordinates>11.3889,47.3122</coordinates>");
    testing.assertTrue(strings.endsWith($text, "</kml>\n"));
}

func testWriteKmlUsesAMultiGeometryForASegmentedTrack() {
    def t as Track init Track{
        name: "Gapped",
        desc: "",
        kind: "",
        segments: [
            Segment{points: [point(0.0, 0.0), point(0.0, 1.0)]},
            Segment{points: [point(0.0, 5.0), point(0.0, 6.0)]}
        ]
    };
    def doc as Document init document();
    $doc.tracks = [$t];
    def text as string init writeKml($doc);
    testing.assertContains($text, "<MultiGeometry>");
    # the breaks survive rather than being joined into one line
    def back as Document init readKml($text);
    testing.assertEqual(len($back.tracks), 2);
}

func testWriteKmlSkipsAPathWithOnePoint() {
    def doc as Document init document();
    $doc.tracks = [track("One", [point(0.0, 0.0)])];
    def text as string init writeKml($doc);
    testing.assertEqual(strings.indexOf($text, "LineString"), -1);
}

func testWriteKmlWritesARouteAsALine() {
    def doc as Document init document();
    $doc.routes = [route("Plan", [point(0.0, 0.0), point(0.0, 1.0)])];
    testing.assertContains(writeKml($doc), "<LineString>");
}

func testCoordinateText() {
    testing.assertEqual(coordinateText(point(47.3122, 11.3889)), "11.3889,47.3122");
    testing.assertEqual(
        coordinateText(withElevation(point(47.3122, 11.3889), 2334.0)),
        "11.3889,47.3122,2334");
}

func testKmlRoundTripKeepsWhatKmlCanHold() {
    def before as Document init readKml(kmlFixture());
    def after as Document init readKml(writeKml($before));
    testing.assertEqual($after.name, $before.name);
    testing.assertEqual($after.desc, $before.desc);
    testing.assertEqual(len($after.waypoints), len($before.waypoints));
    testing.assertEqual($after.waypoints[0].name, "Nordkette");
    testing.assertEqual($after.waypoints[0].lat, 47.3122);
    testing.assertEqual(len($after.tracks), 1);
    testing.assertEqual($after.tracks[0].name, "Ridge");
}

func testKmzRoundTrip() {
    def before as Document init readKml(kmlFixture());
    def archived as bytes init writeKmz($before);
    def after as Document init readKmz($archived);
    testing.assertEqual($after.name, "Tyrol");
    testing.assertEqual(len($after.waypoints), 1);
    testing.assertEqual(len($after.tracks), 1);
}

func testWriteKmzHoldsOneDocKml() {
    def entries as list of archive.Entry init archive.unpack("zip", writeKmz(document()));
    testing.assertEqual(len($entries), 1);
    testing.assertEqual($entries[0].name, KMZ_ENTRY);
}

func testReadKmzFindsTheKmlPastOtherEntries() {
    def icon as archive.Entry init archive.Entry{
        name: "files/icon.png",
        data: encoding.encode("utf-8", "not really a png"),
        mode: 0o644,
        mtime: 0
    };
    def doc as archive.Entry init archive.Entry{
        name: "doc.kml",
        data: encoding.encode("utf-8", kmlFixture()),
        mode: 0o644,
        mtime: 0
    };
    def blob as bytes init archive.pack("zip", [$icon, $doc]);
    testing.assertEqual(readKmz($blob).name, "Tyrol");
}

func failOnKmzThatIsNotAZip() {
    readKmz(encoding.encode("utf-8", "just text"));
}

func failOnKmzWithNoKml() {
    def only as archive.Entry init archive.Entry{
        name: "readme.txt",
        data: encoding.encode("utf-8", "nothing here"),
        mode: 0o644,
        mtime: 0
    };
    readKmz(archive.pack("zip", [$only]));
}

func testReadKmzRejectsWhatIsNotAKmz() {
    testing.assertThrows("failOnKmzThatIsNotAZip", ERROR_KIND);
    testing.assertThrows("failOnKmzWithNoKml", ERROR_KIND);
}

func failOnKmzPastTheEntryCap() {
    # valid KML padded one byte past the cap: deflates to a few KB, so the
    # archive is small and only its inflated size is refused
    def text as string init kmlFixture();
    $text = $text + strings.replicate(" ", MAX_KMZ_ENTRY_BYTES + 1 - len($text));
    def doc as archive.Entry init archive.Entry{
        name: "doc.kml",
        data: encoding.encode("utf-8", $text),
        mode: 0o644,
        mtime: 0
    };
    readKmz(archive.pack("zip", [$doc]));
}

func testReadKmzRefusesAnEntryPastTheCap() {
    def message as string init "";
    try {
        failOnKmzPastTheEntryCap();
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
        $message = $e.message;
    }
    testing.assertTrue(strings.contains($message, "MAX_KMZ_ENTRY_BYTES"));
    testing.assertFalse(strings.contains($message, "MAX_KMZ_TOTAL_BYTES"));
}

func failOnKmzPastTheTotalCap() {
    # five entries, each under MAX_KMZ_ENTRY_BYTES, that together pass
    # MAX_KMZ_TOTAL_BYTES: 5 * (16 MiB - 1) > 64 MiB
    def entries as list of archive.Entry init [];
    $entries[] = archive.Entry{
        name: "doc.kml",
        data: encoding.encode("utf-8", kmlFixture()),
        mode: 0o644,
        mtime: 0
    };
    def padding as bytes init binary.make(MAX_KMZ_ENTRY_BYTES - 1);
    for (def i as int init 0; $i < 5; $i = $i + 1) {
        $entries[] = archive.Entry{
            name: "files/pad" + convert.toString($i) + ".png",
            data: $padding,
            mode: 0o644,
            mtime: 0
        };
    }
    readKmz(archive.pack("zip", $entries));
}

func testReadKmzRefusesEntriesPastTheTotalCap() {
    testing.assertTrue(5 * (MAX_KMZ_ENTRY_BYTES - 1) > MAX_KMZ_TOTAL_BYTES);
    def message as string init "";
    try {
        failOnKmzPastTheTotalCap();
    } catch (e) {
        testing.assertEqual($e.kind, "limit");
        $message = $e.message;
    }
    # names the cap that was passed, not the per-entry one
    testing.assertContains($message, "MAX_KMZ_TOTAL_BYTES");
    testing.assertFalse(strings.contains($message, "MAX_KMZ_ENTRY_BYTES"));
}

func testKmzLimitBrokenNamesTheCapArchiveReports() {
    # the three cap messages archive.unpack raises with kind "limit"
    testing.assertContains(
        kmzLimitBroken("archive.unpack: an archive entry exceeds the 16777216-byte per-entry " +
            "limit"),
        "MAX_KMZ_ENTRY_BYTES");
    testing.assertContains(
        kmzLimitBroken("archive.unpack: total decompressed size exceeds the 67108864-byte " +
            "limit"),
        "MAX_KMZ_TOTAL_BYTES");
    def count as string init kmzLimitBroken("archive.unpack: archive holds more than 65536 " +
        "entries");
    testing.assertFalse(strings.contains($count, "MAX_KMZ"));
}

/**
 * A KMZ whose `doc.kml` sits beside a symbolic link named `link`.
 *
 * Written by Python's zipfile (a link is an entry with Unix mode 0o120777 in
 * its external attributes), which `archive.pack` cannot produce.
 */
func kmzWithASymlink() {
    def parts as list of string init [
        "UEsDBBQAAAAAAAAAIQDH+A8vUQAAAFEAAAAHAAAAZG9jLmttbDxrbWw+PFBsYWNlbWFyaz48UG9p",
        "bnQ+PGNvb3JkaW5hdGVzPjExLDQ3PC9jb29yZGluYXRlcz48L1BvaW50PjwvUGxhY2VtYXJrPjwv",
        "a21sPlBLAwQUAAAAAAAAACEAz8OdVQcAAAAHAAAABAAAAGxpbmtkb2Mua21sUEsBAhQDFAAAAAAA",
        "AAAhAMf4Dy9RAAAAUQAAAAcAAAAAAAAAAAAAAIABAAAAAGRvYy5rbWxQSwECFAMUAAAAAAAAACEA",
        "z8OdVQcAAAAHAAAABAAAAAAAAAAAAAAA/6F2AAAAbGlua1BLBQYAAAAAAgACAGcAAACfAAAAAAA="
    ];
    return encoding.fromText("base64", strings.join($parts, ""));
}

func testReadKmzSkipsASymbolicLink() {
    # the link holds no file; it must not cost the document beside it
    def doc as Document init readKmz(kmzWithASymlink());
    testing.assertEqual(len($doc.waypoints), 1);
    testing.assertEqual($doc.waypoints[0].lat, 47.0);
    testing.assertEqual($doc.waypoints[0].lon, 11.0);
}

func testATupleHasTwoOrThreeMembers() {
    for (def text in ["11.4,47.2,", "11.4,47.2,1,2", "11.4,47.2,1,2,x", ",47.2", "11.4,", "11.4"]) {
        testing.assertThrowsArgs("parseCoordinates", [$text], "geo");
    }
    testing.assertEqual(len(parseCoordinates("11.4,47.2\n 11.5,47.3,600\t")), 2);
}

func testOnlyXmlWhitespaceSurroundsANumber() {
    def nbsp as string init convert.fromCodepoint(160);
    testing.assertThrowsArgs("number", [$nbsp + "5", "x"], "geo");
    testing.assertThrowsArgs("parseCoordinates", ["11.4," + $nbsp + "47.2"], "geo");
    testing.assertEqual(number(" \t\r\n5\n", "x"), 5.0);
}
