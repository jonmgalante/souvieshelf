import MapKit

struct MapLocation: Hashable {
    let latitude: Double
    let longitude: Double

    init(_ souvenir: SouvenirMapAnnotation) {
        latitude = souvenir.latitude
        longitude = souvenir.longitude == 180 ? -180 : souvenir.longitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct MapPinGroup {
    let location: MapLocation
    let members: [SouvenirMapAnnotation]

    static func groups(for souvenirs: [SouvenirMapAnnotation]) -> [Self] {
        Dictionary(grouping: souvenirs, by: MapLocation.init).map { location, members in
            Self(location: location, members: members)
        }
        .sorted { ($0.location.latitude, $0.location.longitude) < ($1.location.latitude, $1.location.longitude) }
    }

    /// Use a spherical mean so places on either side of the date line stay together.
    static func globeCenter(for groups: [Self]) -> CLLocationCoordinate2D {
        guard let first = groups.first else { return CLLocationCoordinate2D(latitude: 20, longitude: 0) }
        var x = 0.0, y = 0.0, z = 0.0
        for group in groups {
            let lat = group.location.latitude * .pi / 180
            let lon = group.location.longitude * .pi / 180
            x += cos(lat) * cos(lon)
            y += cos(lat) * sin(lon)
            z += sin(lat)
        }
        guard hypot(hypot(x, y), z) > 0.000_001 else { return first.location.coordinate }
        return CLLocationCoordinate2D(latitude: atan2(z, hypot(x, y)) * 180 / .pi,
                                      longitude: atan2(y, x) * 180 / .pi)
    }

    /// Start near a saved place. Near the poles MapKit caps the orbital distance
    /// early, so keep the starting latitude low enough to see the globe's outline.
    static func openingGlobeCenter(for groups: [Self]) -> CLLocationCoordinate2D {
        let mean = globeCenter(for: groups)
        let middle = CLLocation(latitude: mean.latitude, longitude: mean.longitude)
        let nearest = groups.min { lhs, rhs in
            let a = CLLocation(latitude: lhs.location.latitude, longitude: lhs.location.longitude)
            let b = CLLocation(latitude: rhs.location.latitude, longitude: rhs.location.longitude)
            return a.distance(from: middle) < b.distance(from: middle)
        }
        let saved = nearest?.location.coordinate ?? mean
        return CLLocationCoordinate2D(latitude: min(30, max(-30, saved.latitude)), longitude: saved.longitude)
    }

    /// Exclude the largest gap in the wrapped map instead of fitting across the opposite hemisphere.
    static func fittedRect(for groups: [Self]) -> MKMapRect? {
        let points = groups.map { MKMapPoint($0.location.coordinate) }.sorted { $0.x < $1.x }
        guard let first = points.first, let last = points.last else { return nil }
        let world = MKMapSize.world.width
        var gap = first.x + world - last.x
        var start = first.x
        var end = last.x
        for (left, right) in zip(points, points.dropFirst()) where right.x - left.x > gap {
            gap = right.x - left.x
            start = right.x
            end = left.x + world
        }
        let ys = points.map(\.y)
        let minY = ys.min() ?? first.y
        let maxY = ys.max() ?? first.y
        let minimum = MKMapPointsPerMeterAtLatitude(groups[0].location.latitude) * 800
        let width = max(end - start, minimum)
        let height = max(maxY - minY, minimum)
        return MKMapRect(x: (start + end - width) / 2, y: (minY + maxY - height) / 2, width: width, height: height)
    }
}

struct ProjectedMapPin {
    let anchor: MapLocation
    let point: CGPoint
    var members: [SouvenirMapAnnotation]

    /// Keep the tip on a real acquisition coordinate even when nearby pins share one button.
    static func visible(_ groups: [MapPinGroup], project: (MapLocation) -> CGPoint?) -> [Self] {
        var pins: [Self] = []
        for group in groups {
            guard let point = project(group.location) else { continue }
            if let index = pins.firstIndex(where: { hypot($0.point.x - point.x, $0.point.y - point.y) < 46 }) {
                pins[index].members += group.members
            } else {
                pins.append(Self(anchor: group.location, point: point, members: group.members))
            }
        }
        return pins
    }
}

/// MapKit's coordinate conversion can place orbital pins past the rendered horizon.
/// Calibrate the screen axes at the camera center, then project onto the visible sphere.
struct OrbitalPinProjection {
    private let latitude: Double
    private let longitude: Double
    private let radiusOverAltitude: Double
    private let origin: CGPoint
    private let eastAxis: CGVector
    private let northAxis: CGVector

    init?(camera: MKMapCamera, convert: (CLLocationCoordinate2D) -> CGPoint) {
        let center = camera.centerCoordinate
        guard camera.altitude.isFinite, camera.altitude > 0, CLLocationCoordinate2DIsValid(center) else { return nil }
        latitude = center.latitude * .pi / 180
        longitude = center.longitude * .pi / 180
        radiusOverAltitude = 6_371_000 / camera.altitude
        origin = convert(center)

        // A tangent step along a great circle also works for centers near a pole.
        let step = 0.005
        let lat = latitude, lon = longitude
        func probe(_ bearing: Double) -> CGPoint {
            let sampleLat = asin(sin(lat) * cos(step) + cos(lat) * sin(step) * cos(bearing))
            let sampleLon = lon + atan2(sin(bearing) * sin(step) * cos(lat), cos(step) - sin(lat) * sin(sampleLat))
            let wrapped = atan2(sin(sampleLon), cos(sampleLon))
            return convert(CLLocationCoordinate2D(latitude: sampleLat * 180 / .pi, longitude: wrapped * 180 / .pi))
        }
        func axis(_ positive: CGPoint, _ negative: CGPoint) -> CGVector {
            CGVector(dx: (positive.x - negative.x) / (2 * step), dy: (positive.y - negative.y) / (2 * step))
        }
        eastAxis = axis(probe(.pi / 2), probe(-.pi / 2))
        northAxis = axis(probe(0), probe(.pi))
        guard [origin.x, origin.y, eastAxis.dx, eastAxis.dy, northAxis.dx, northAxis.dy].allSatisfy(\.isFinite) else { return nil }
    }

    func point(at location: MapLocation) -> CGPoint? {
        let lat = location.latitude * .pi / 180
        let delta = location.longitude * .pi / 180 - longitude
        let dot = sin(lat) * sin(latitude) + cos(lat) * cos(latitude) * cos(delta)
        guard dot >= radiusOverAltitude / (1 + radiusOverAltitude) else { return nil }
        let east = cos(lat) * sin(delta)
        let north = cos(latitude) * sin(lat) - sin(latitude) * cos(lat) * cos(delta)
        let depth = 1 + radiusOverAltitude * (1 - dot)
        return CGPoint(x: origin.x + (eastAxis.dx * east + northAxis.dx * north) / depth,
                       y: origin.y + (eastAxis.dy * east + northAxis.dy * north) / depth)
    }
}
