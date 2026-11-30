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

    static func facesCamera(_ location: MapLocation, center: CLLocationCoordinate2D, altitude: Double) -> Bool {
        let radians = Double.pi / 180
        let lat = location.latitude * radians
        let viewLat = center.latitude * radians
        let dot = sin(lat) * sin(viewLat) + cos(lat) * cos(viewLat) * cos((location.longitude - center.longitude) * radians)
        let earthRadius = 6_371_000.0
        return dot >= earthRadius / (earthRadius + max(1, altitude))
    }
}
