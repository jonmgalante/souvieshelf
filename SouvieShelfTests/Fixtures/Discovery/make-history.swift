// macOS: swift make-history.swift <empty output folder>. Only bundled sample art is used.
import Foundation
import ImageIO
import UniformTypeIdentifiers

let fm = FileManager.default
let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try fm.createDirectory(at: out, withIntermediateDirectories: true)
let existing = try fm.contentsOfDirectory(atPath: out.path)
precondition(existing.isEmpty)
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("App/Media.xcassets")
let coast = assets.appendingPathComponent(
    "LibraryHomeFeatureRecentTripAmalfiCoast.imageset/feature-recent-trip-amalfi-coast.jpg")
let coast2 = assets.appendingPathComponent("GoalRecentTripAmalfi.imageset/GoalRecentTripAmalfi.png")
let kyoto = assets.appendingPathComponent("GoalKyoto.imageset/GoalKyoto.png")
let plate = assets.appendingPathComponent(
    "LibraryHomeGrid02PositanoLemonPlate.imageset/grid-02-positano-lemon-plate.jpg")
let home = assets.appendingPathComponent(
    "LibraryHomeGrid01BlueCeramicMug.imageset/grid-01-blue-ceramic-mug.jpg")
let octopus = root.appendingPathComponent("SouvieShelfTests/Fixtures/Gallery/octopus.jpg")
let iso = ISO8601DateFormatter()
let exif = DateFormatter()
exif.locale = Locale(identifier: "en_US_POSIX")
exif.timeZone = TimeZone(secondsFromGMT: 0)
exif.dateFormat = "yyyy:MM:dd HH:mm:ss"
typealias Point = (Double, Double)
let ny: Point = (40.7128, -74.006)
let denver: Point = (39.7392, -104.9903)
let naples: Point = (40.85216, 14.26811)
let ravello: Point = (40.64932, 14.61167)
var counter = 0
func make(_ label: String, _ date: Date, _ point: Point?, _ art: URL) throws {
    counter += 1
    let output = out.appendingPathComponent(String(format: "%04d-", counter) + label + ".jpg")
    let source = CGImageSourceCreateWithURL(art as CFURL, nil)!
    let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 560, kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)!
    let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    let stamp = exif.string(from: date)
    var properties: [CFString: Any] = [
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: stamp,
            kCGImagePropertyExifDateTimeDigitized: stamp, "OffsetTimeOriginal" as CFString: "+00:00",
        ],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFDateTime: stamp],
        kCGImageDestinationLossyCompressionQuality: 0.75,
    ]
    if let p = point {
        properties[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: abs(p.0), kCGImagePropertyGPSLatitudeRef: p.0 < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude: abs(p.1), kCGImagePropertyGPSLongitudeRef: p.1 < 0 ? "W" : "E",
        ]
    }
    CGImageDestinationAddImage(writer, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(writer))
    try fm.setAttributes([.modificationDate: date], ofItemAtPath: output.path)
}
func shot(_ label: String, _ ds: String, _ p: Point?, _ art: URL) throws {
    try make(label, iso.date(from: ds)!, p, art)
}
// Routine weeks in two home regions. Keep routine travel days out of away itineraries.
for (year, month, point) in [
    (2010, 5, ny), (2013, 12, ny), (2014, 1, ny), (2016, 4, ny), (2021, 6, denver), (2025, 9, denver),
] {
    for day in [-55, -43, -33, -22, -11, 12, 22, 33, 44, 55] {
        let start = iso.date(from: String(format: "%04d-%02d-15T12:00:00Z", year, month))!
        let date = start.addingTimeInterval(Double(day) * 86400)
        let stamp = iso.string(from: date)
        if ("2013-12-28"..."2014-01-06").contains(String(stamp.prefix(10))) { continue }
        if ("2021-06-10"..."2021-06-16").contains(String(stamp.prefix(10))) { continue }
        try make("routine", date, point, home)
    }
}
try shot("Kyoto-garden", "2010-05-14T04:00:00Z", (35.0116, 135.7681), kyoto)
try shot("Kyoto-market", "2010-05-16T06:00:00Z", (35.0116, 135.7681), plate)
try shot("Naples-harbour", "2013-12-30T12:00:00Z", naples, coast)
try shot("Naples-evening", "2013-12-31T16:00:00Z", naples, coast2)
try shot("undated-place-not-date", "2014-01-01T13:00:00Z", nil, plate)
try shot("Ravello-terrace", "2014-01-02T11:00:00Z", ravello, coast2)
try shot("Ravello-square", "2014-01-03T17:00:00Z", ravello, coast)
try shot("octopus-photographed-at-home", "2014-01-12T15:00:00Z", ny, octopus)
try shot("single-airport", "2016-04-15T14:00:00Z", (51.47, -0.4543), plate)
try shot("Ravello-return", "2021-06-11T09:00:00Z", ravello, coast2)
try shot("Ravello-return-square", "2021-06-14T16:00:00Z", ravello, coast)
for hour in [9, 12, 15] {
    try shot("Santa-Fe-day-trip", String(format: "2025-09-06T%02d:00:00Z", hour + 6), (35.687, -105.938), plate)
}
print("\(counter) synthetic photos spanning 2010–2025")
