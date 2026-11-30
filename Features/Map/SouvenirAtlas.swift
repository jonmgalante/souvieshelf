import MapKit
import SwiftUI

struct AtlasFraming: Equatable {
    enum Target: Equatable {
        case globe, zoomIn, zoomOut
        case scope
        case souvenirs(Set<UUID>)
    }

    var target: Target
    var revision = 0
}

final class AtlasCameraMemory {
    var scope: String?
    var framing: AtlasFraming?
    var camera: MKMapCamera?
}

enum AtlasRotation {
    static func enabled(visible: Bool, active: Bool, paused: Bool, reduceMotion: Bool,
                        voiceOver: Bool, hasSelection: Bool) -> Bool {
        visible && active && !paused && !reduceMotion && !voiceOver && !hasSelection
    }

    private static let stopDistance = 2_000_000.0

    static func allowed(isWorld: Bool, enabled: Bool, onScreen: Bool, touching: Bool, distance: Double) -> Bool {
        isWorld && enabled && onScreen && !touching && distance > stopDistance
    }
    static func longitude(_ value: Double, after seconds: TimeInterval, distance: Double) -> Double {
        // The released map eases by (360 / 180) / 60 degrees once per second.
        // It tapers over the last two zoom levels before letting the camera rest.
        let scale = min(1, max(0, log2(max(1, distance) / stopDistance) / 2))
        let next = value - min(max(seconds, 0), 1) * (1.0 / 30) * scale
        return next < -180 ? next + 360 : next
    }
}

struct SouvenirAtlas: UIViewRepresentable {
    let groups: [MapPinGroup]
    let scope: String
    let isWorld: Bool
    let framing: AtlasFraming
    let selected: UUID?
    let memory: AtlasCameraMemory
    let canRotate: Bool
    let onPick: ([UUID]) -> Void
    let onClear: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> AtlasSurface { AtlasSurface(memory: memory) }

    static func dismantleUIView(_ surface: AtlasSurface, coordinator: ()) { surface.stopRotation() }

    func updateUIView(_ surface: AtlasSurface, context: Context) {
        surface.onPick = onPick
        surface.onClear = onClear
        surface.update(groups: groups, scope: scope, isWorld: isWorld, framing: framing,
                       selected: selected, reduceMotion: reduceMotion, canRotate: canRotate)
    }
}

private final class PinOverlay: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}

final class AtlasSurface: UIView, MKMapViewDelegate, UIGestureRecognizerDelegate {
    private let map = MKMapView(frame: .zero)
    private let overlay = PinOverlay()
    private var controls: [MapLocation: PhotoPinView] = [:]
    private var displayedMembers: [MapLocation: [UUID]] = [:]
    private var groups: [MapPinGroup] = []
    private var scope: String?
    private var isWorld = false
    private var framing = AtlasFraming(target: .scope)
    private var appliedFraming: AtlasFraming?
    private var selected: UUID?
    private var reduceMotion = false
    private let memory: AtlasCameraMemory
    private var canRotate = false
    private var touching = false
    private var lastInteraction = -Double.infinity
    private var lastTick = 0.0
    private var timer: Timer?
    private var delayedResume: DispatchWorkItem?
    var onPick: (([UUID]) -> Void)?
    var onClear: (() -> Void)?

    init(memory: AtlasCameraMemory) {
        self.memory = memory
        super.init(frame: .zero)
        clipsToBounds = true
        map.delegate = self
        map.showsUserLocation = false
        map.showsCompass = true
        map.isPitchEnabled = false
        map.isRotateEnabled = true
        map.accessibilityIdentifier = "atlas.map"
        addSubview(map)
        overlay.isAccessibilityElement = false
        addSubview(overlay)
        let tap = UITapGestureRecognizer(target: self, action: #selector(mapTapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        map.addGestureRecognizer(tap)
        let touch = AtlasTouches { [weak self] active in self?.touchChanged(active) }
        map.addGestureRecognizer(touch)
    }

    required init?(coder: NSCoder) { nil }

    func update(groups: [MapPinGroup], scope: String, isWorld: Bool, framing: AtlasFraming,
                selected: UUID?, reduceMotion: Bool, canRotate: Bool) {
        self.groups = groups
        self.selected = selected
        self.framing = framing
        self.reduceMotion = reduceMotion
        self.canRotate = canRotate
        if self.scope != scope {
            self.scope = scope
            self.isWorld = isWorld
            appliedFraming = nil
            if isWorld {
                let globe = MKHybridMapConfiguration(elevationStyle: .realistic)
                globe.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = globe
            } else {
                let local = MKStandardMapConfiguration(elevationStyle: .flat)
                local.emphasisStyle = .muted
                local.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = local
            }
        }
        applyFraming()
        updatePins()
        updateRotation()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stopRotation() } else { updateRotation() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        map.frame = bounds
        overlay.frame = bounds
        applyFraming()
        updatePins()
    }

    private func applyFraming() {
        guard scope != nil, map.bounds.width > 0, map.bounds.height > 0, framing != appliedFraming else { return }
        if appliedFraming == nil, memory.scope == scope, memory.framing == framing, let saved = memory.camera {
            appliedFraming = framing
            map.setCamera(saved, animated: false)
            return
        }
        let animate = appliedFraming != nil && !reduceMotion
        if appliedFraming != nil { touchChanged(false) }
        if memory.scope != scope { memory.camera = nil }
        memory.scope = scope
        memory.framing = framing
        let displayed: [MapPinGroup]
        switch framing.target {
        case .zoomIn, .zoomOut:
            appliedFraming = framing
            let camera = map.camera
            let factor = framing.target == .zoomIn ? 0.45 : 2.2
            let distance = min(55_000_000, max(300, camera.centerCoordinateDistance * factor))
            map.setCamera(MKMapCamera(lookingAtCenter: camera.centerCoordinate, fromDistance: distance,
                                      pitch: 0, heading: camera.heading), animated: animate)
            return
        case .globe:
            appliedFraming = framing
            let center = MapPinGroup.openingGlobeCenter(for: groups)
            map.setCamera(MKMapCamera(lookingAtCenter: center, fromDistance: 48_000_000,
                                       pitch: 0, heading: 0), animated: animate)
            return
        case .scope:
            displayed = groups
        case .souvenirs(let ids):
            displayed = groups.filter { group in group.members.contains { ids.contains($0.id) } }
        }
        guard let first = displayed.first else { return }
        appliedFraming = framing
        if displayed.count == 1 {
            let region = MKCoordinateRegion(center: first.location.coordinate, latitudinalMeters: 8_000, longitudinalMeters: 8_000)
            map.setRegion(region, animated: animate)
        } else if let rect = MapPinGroup.fittedRect(for: displayed) {
            let h = min(70, bounds.height * 0.19)
            let w = min(58, bounds.width * 0.16)
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: h + 15, left: w, bottom: h, right: w), animated: animate)
        }
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        if appliedFraming != nil, memory.scope == scope, window != nil {
            memory.camera = mapView.camera.copy() as? MKMapCamera
        }
        updatePins()
        updateRotation()
    }
    func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) { updatePins() }

    private func updatePins() {
        guard map.bounds.width > 0, map.bounds.height > 0 else { return }
        let camera = map.camera
        let viewport = map.bounds.insetBy(dx: -22, dy: -26)
        // Native annotations disappear at orbit. Place the controls using the same
        // live camera as the map and keep their tips on the earth as it turns.
        let orbital = isWorld && camera.centerCoordinateDistance > 1_000_000
        let sphere = orbital ? OrbitalPinProjection(camera: camera) { map.convert($0, toPointTo: map) } : nil
        let pins = ProjectedMapPin.visible(groups) { location in
            let point: CGPoint
            if orbital {
                guard let projected = sphere?.point(at: location) else { return nil }
                point = projected
            } else {
                point = map.convert(location.coordinate, toPointTo: map)
            }
            return point.x.isFinite && point.y.isFinite && viewport.contains(point) ? point : nil
        }
        let active = Set(pins.map(\.anchor))
        for anchor in Set(controls.keys).subtracting(active) {
            controls.removeValue(forKey: anchor)?.removeFromSuperview()
            displayedMembers.removeValue(forKey: anchor)
        }
        for pin in pins {
            let control: PhotoPinView
            if let existing = controls[pin.anchor] {
                control = existing
            } else {
                control = PhotoPinView()
                control.onContact = { [weak self] active in self?.touchChanged(active) }
                controls[pin.anchor] = control
                overlay.addSubview(control)
                control.addAction(UIAction { [weak self, anchor = pin.anchor] _ in
                    guard let self, let ids = self.displayedMembers[anchor] else { return }
                    self.onPick?(ids)
                }, for: .touchUpInside)
            }
            let entries = pin.members
            guard let first = entries.first else { continue }
            let ids = entries.map(\.id)
            displayedMembers[pin.anchor] = ids
            let label = entries.count == 1 ? [first.title, first.placeSummary].compactMap { $0 }.joined(separator: ", ")
                                           : "\(entries.count) souvenirs, \(first.placeSummary ?? first.title)"
            control.accessibilityIdentifier = entries.count == 1 ? "atlas.pin.\(first.id.uuidString)" : "atlas.cluster"
            control.configure(image: entries.first(where: { $0.thumbnailData != nil })?.thumbnailData,
                              count: entries.count, label: label)
            control.isSelected = selected.map(ids.contains) ?? false
            control.center = CGPoint(x: pin.point.x, y: pin.point.y - 25)
        }
    }

    private func touchChanged(_ active: Bool) {
        touching = active
        lastInteraction = CACurrentMediaTime()
        stopRotation()
        if !active {
            let resume = DispatchWorkItem { [weak self] in self?.updateRotation() }
            delayedResume = resume
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: resume)
        }
    }

    func stopRotation() {
        timer?.invalidate()
        timer = nil
        delayedResume?.cancel()
        delayedResume = nil
    }

    private func updateRotation() {
        guard AtlasRotation.allowed(isWorld: isWorld, enabled: canRotate, onScreen: window != nil,
                                    touching: touching, distance: map.camera.centerCoordinateDistance) else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil, CACurrentMediaTime() - lastInteraction >= 1 else { return }
        lastTick = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.turn() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func turn() {
        guard let camera = map.camera.copy() as? MKMapCamera else { return }
        let now = CACurrentMediaTime()
        var center = camera.centerCoordinate
        center.longitude = AtlasRotation.longitude(center.longitude, after: now - lastTick, distance: camera.centerCoordinateDistance)
        lastTick = now
        camera.centerCoordinate = center
        map.setCamera(camera, animated: false)
    }

    @objc private func mapTapped() { onClear?() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}

/// Observe first contact and the last lift without competing with MapKit's pan, pinch or double tap.
private final class AtlasTouches: UIGestureRecognizer {
    private var activeTouches: Set<UITouch> = []
    private let report: (Bool) -> Void

    init(_ report: @escaping (Bool) -> Void) {
        self.report = report
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if activeTouches.isEmpty { report(true) }
        activeTouches.formUnion(touches)
        state = state == .possible ? .began : .changed
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { state = .changed }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouches.subtract(touches)
        if activeTouches.isEmpty { report(false); state = .ended }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        activeTouches.removeAll()
        report(false)
        state = .cancelled
    }
    override func reset() {
        if !activeTouches.isEmpty { activeTouches.removeAll(); report(false) }
        super.reset()
    }
}
