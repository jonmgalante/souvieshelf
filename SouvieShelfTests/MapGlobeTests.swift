import CoreData
import MapKit
import XCTest
@testable import SouvieShelf

@MainActor final class MapGlobeTests: XCTestCase {
    private func record(_ title: String, country: String?, lat: Double, lon: Double, trip: UUID? = nil) -> MapSouvenirRecord {
        MapSouvenirRecord(souvenirID: UUID(), title: title, acquiredDate: nil, updatedAt: nil, tripID: trip,
                          tripTitle: nil, tripDeletedAt: nil, gotItInName: nil, gotItInCity: nil,
                          gotItInCountry: country, latitude: lat, longitude: lon, thumbnailData: nil)
    }

    func testFourCountriesWithNineMappedSouvenirsAndTenOnShelf() throws {
        let italy = UUID(), japan = UUID()
        let scope = MapFilterContext.library(storeScope: .privateLibrary)
        var rows = [record("First", country: "Italy", lat: 40.6491, lon: 14.6115, trip: italy),
                    record("Second", country: " it ", lat: 40.6491, lon: 14.6115, trip: italy)]
        rows += (0..<6).map { record("Piece \($0)", country: "Japan", lat: 35.0116, lon: 135.7681, trip: japan) }
        rows += [record("Ticket", country: "Ecuador", lat: 0, lon: -78.4558), record("Keepsake", country: "Peru", lat: 0, lon: 0)]
        let eligible = MapPresentationLogic.annotations(from: rows, filterContext: scope)
        let grouped = MapPinGroup.groups(for: eligible)
        XCTAssertEqual(rows.count, 10)
        XCTAssertEqual(eligible.count, 9)
        XCTAssertEqual(MapPresentationLogic.countryCount(from: rows, in: scope), 4)
        XCTAssertEqual(grouped.map { $0.members.count }.sorted(), [1, 2, 6])
        XCTAssertEqual(Set(grouped.flatMap { $0.members.map(\.id) }), Set(rows.dropLast().map(\.souvenirID)))
        XCTAssertNil(eligible.first { $0.id == rows.last?.souvenirID })
        let trip = MapFilterContext.trip(japan, storeScope: .privateLibrary)
        let after = MapPresentationLogic.annotations(from: Array(rows.dropFirst(3)), filterContext: trip)
        XCTAssertEqual(MapPinGroup.groups(for: after).first?.members.count, 5)
        XCTAssertEqual(MapPresentationLogic.countryCount(from: rows, in: trip), 1)
        XCTAssertNotNil(MapPresentationLogic.coordinate(latitude: 51.4, longitude: 0))
        XCTAssertNil(MapPresentationLogic.coordinate(latitude: .nan, longitude: 0))
        let unknown = [record("a", country: " UNKNOWN ", lat: 0, lon: 0), record("b", country: nil, lat: 0, lon: 0),
                       record("c", country: "not assigned", lat: 1, lon: 2)]
        XCTAssertEqual(MapPresentationLogic.countryCount(from: unknown, in: scope), 0)
    }

    func testCountryFetchReadsOnlyActiveLibraryAndRetainsUnlocatedRows() async throws {
        let pc = try PersistenceController.inMemory()
        let repo = PersistenceBackedAppBackend(persistenceController: pc, iCloudStatusProvider: FixedICloudStatusProvider(fixedStatus: .unavailable))
        let selected = try await repo.createLibrary(title: "Our Library")
        let context = pc.viewContext
        let library = try XCTUnwrap(context.fetch(Library.fetchRequest()).first)
        let store = try pc.persistentStore(for: selected.storeScope)
        let second = NSEntityDescription.insertNewObject(forEntityName: "Library", into: context) as! Library
        second.id = UUID()
        context.assign(second, to: store)
        for (parent, name) in [(library, "Peru"), (library, "Deleted"), (second, "Other shelf")] {
            let item = NSEntityDescription.insertNewObject(forEntityName: "Souvenir", into: context) as! Souvenir
            item.library = parent
            item.id = UUID()
            item.title = name
            item.gotItInCountryCode = name
            if name == "Deleted" { item.deletedAt = .now }
            context.assign(item, to: store)
        }
        try context.save()
        let result = try context.fetch(repo.souvenirFetchRequest(for: .library(storeScope: .privateLibrary), activeLibraryContext: selected))
        XCTAssertEqual(result.compactMap(\.title), ["Peru"])
    }

    func testMapGeometryKeepsOriginalLocationsAndFitsAcrossDateLine() throws {
        let scope = MapFilterContext.library(storeScope: .privateLibrary)
        let rows = [record("a", country: nil, lat: 1, lon: 179.5), record("b", country: nil, lat: 1, lon: -179.5)]
        let groups = MapPinGroup.groups(for: MapPresentationLogic.annotations(from: rows, filterContext: scope))
        let rect = try XCTUnwrap(MapPinGroup.fittedRect(for: groups))
        XCTAssertLessThan(rect.width, MKMapSize.world.width / 100.0)
        XCTAssertEqual(abs(MapPinGroup.globeCenter(for: groups).longitude), 180, accuracy: 0.01)
        let close = ProjectedMapPin.visible(groups) { _ in CGPoint(x: 10, y: 10) }
        XCTAssertEqual(close.count, 1)
        XCTAssertEqual(close.first?.members.count, 2)
        XCTAssertEqual(close.first?.anchor, groups.first?.location)
        let center = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let camera = MKMapCamera(lookingAtCenter: center, fromDistance: 45_000_000, pitch: 0, heading: 0)
        let globe = try XCTUnwrap(OrbitalPinProjection(camera: camera) { coordinate in
            CGPoint(x: 100 + coordinate.longitude * .pi / 180 * 90,
                    y: 100 - coordinate.latitude * .pi / 180 * 90)
        })
        XCTAssertNil(globe.point(at: groups[0].location))
        let nearLimb = record("Near the edge", country: nil, lat: 0, lon: 75)
        let annotation = try XCTUnwrap(MapPresentationLogic.annotations(from: [nearLimb], filterContext: scope).first)
        let point = try XCTUnwrap(globe.point(at: MapLocation(annotation)))
        XCTAssertEqual(point.y, 100, accuracy: 0.01)
        XCTAssertGreaterThan(point.x, 170)
        XCTAssertLessThan(point.x, 181)
    }

    func testOneTownStartsAtGlobeDistanceAndScopedMapsStayLocal() throws {
        let rows = [record("Cup", country: "Italy", lat: 40.6491, lon: 14.6115),
                    record("Plate", country: "Italy", lat: 40.6491, lon: 14.6115)]
        let groups = MapPinGroup.groups(for: MapPresentationLogic.annotations(from: rows, filterContext: .library(storeScope: .privateLibrary)))
        let surface = AtlasSurface(memory: AtlasCameraMemory())
        surface.frame = CGRect(x: 0, y: 0, width: 402, height: 354)
        surface.layoutIfNeeded()
        let map = try XCTUnwrap(surface.subviews.compactMap { $0 as? MKMapView }.first)
        surface.update(groups: groups, scope: "library", isWorld: true, framing: .init(target: .globe),
                       selected: nil, reduceMotion: true, canRotate: false)
        XCTAssertTrue(map.preferredConfiguration is MKHybridMapConfiguration)
        XCTAssertGreaterThan(map.camera.centerCoordinateDistance, 6_000_000)
        let firstPin = groups[0].location.coordinate
        XCTAssertEqual(map.centerCoordinate.longitude, firstPin.longitude, accuracy: 0.01)
        XCTAssertLessThanOrEqual(abs(map.centerCoordinate.latitude), 30.01)
        for scope in ["trip", "place"] {
            surface.update(groups: groups, scope: scope, isWorld: false, framing: .init(target: .scope),
                           selected: nil, reduceMotion: true, canRotate: false)
            XCTAssertTrue(map.preferredConfiguration is MKStandardMapConfiguration)
            XCTAssertLessThan(map.camera.centerCoordinateDistance, 100_000)
            XCTAssertEqual(map.centerCoordinate.latitude, 40.6491, accuracy: 0.01)
            XCTAssertEqual(map.centerCoordinate.longitude, 14.6115, accuracy: 0.01)
        }
    }

    func testIdleOrbitPausesForSelectionMotionVoiceOverInteractionAndVisibility() {
        func enabled(_ state: [Bool]) -> Bool {
            AtlasRotation.enabled(visible: state[0], active: state[1], paused: state[2], reduceMotion: state[3],
                                  voiceOver: state[4], hasSelection: state[5])
        }
        let idle = [true, true, false, false, false, false]
        XCTAssertTrue(enabled(idle))
        for i in idle.indices {
            var paused = idle
            paused[i].toggle()
            XCTAssertFalse(enabled(paused))
        }
        XCTAssertFalse(AtlasRotation.allowed(isWorld: false, enabled: true, onScreen: true, touching: false, distance: 48_000_000))
        XCTAssertFalse(AtlasRotation.allowed(isWorld: true, enabled: true, onScreen: true, touching: true, distance: 48_000_000))
        XCTAssertFalse(AtlasRotation.allowed(isWorld: true, enabled: true, onScreen: false, touching: false, distance: 48_000_000))
        XCTAssertFalse(AtlasRotation.allowed(isWorld: true, enabled: true, onScreen: true, touching: false, distance: 5_000))
        XCTAssertEqual(AtlasRotation.longitude(-179.99, after: 1, distance: 48_000_000), 179.97667, accuracy: 0.00001)
        XCTAssertEqual(AtlasRotation.longitude(20, after: 1, distance: 4_000_000), 20 - 1.0 / 60, accuracy: 0.00001)
        XCTAssertEqual(AtlasRotation.longitude(20, after: 1, distance: 2_000_000), 20)
    }
}
