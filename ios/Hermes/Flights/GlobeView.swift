import SwiftUI
import MapKit
import HermesCore

/// Your flights around the Earth: Apple's satellite globe, turning slowly in space until you take hold of it.
struct GlobeView: UIViewRepresentable {
    var scene: GlobeScene
    var style: GlobeStyle
    /// How much of the view the panel covers, so the globe sits in the middle of the rest.
    var covered: UIEdgeInsets
    /// Turn slowly when nobody's touching it.
    var spins: Bool
    var replay: Replay?
    var onTap: (GlobeTap) -> Void

    enum GlobeTap { case airport(String), route(Route), nothing }

    func makeCoordinator() -> Pilot { Pilot() }

    func makeUIView(context: Context) -> GlobeHolder {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.backgroundColor = .black
        map.showsCompass = false
        map.isPitchEnabled = true
        map.insetsLayoutMarginsFromSafeArea = false
        map.pointOfInterestFilter = .excludingAll
        map.register(DotView.self, forAnnotationViewWithReuseIdentifier: DotView.id)
        map.register(CodeView.self, forAnnotationViewWithReuseIdentifier: CodeView.id)
        map.register(PlaneView.self, forAnnotationViewWithReuseIdentifier: PlaneView.id)
        context.coordinator.take(map)
        let holder = GlobeHolder(map)
        holder.resized = { [weak p = context.coordinator] in p?.moved(animated: false) }
        return holder
    }

    func updateUIView(_ holder: GlobeHolder, context: Context) {
        let p = context.coordinator
        p.onTap = onTap
        if holder.covered != covered {
            context.animate {
                holder.covered = covered
                p.moved()
                holder.layoutIfNeeded()
            }
        }
        p.set(style: style)
        p.set(replay: replay)
        p.set(scene: scene)
        p.spins = spins && !UIAccessibility.isReduceMotionEnabled
    }

    static func dismantleUIView(_ holder: GlobeHolder, coordinator: Pilot) { coordinator.stop() }
}

/// Keeps the globe in what the panel leaves clear. A panel that slides up over it moves the map rather than
/// resizing it, which would make it jump; the strip that uncovers is behind the panel. Beside a panel the map
/// is only as wide as its side, since the wider it is, the bigger MapKit makes the Earth.
final class GlobeHolder: UIView {
    let map: MKMapView
    /// Called when there's a different amount of room, as when the phone is opened.
    var resized: () -> Void = {}
    var covered = UIEdgeInsets.zero { didSet { if covered != oldValue { setNeedsLayout() } } }
    /// How big the whole Earth is, when all of it's shown.
    private var radius: CGFloat?
    /// In the middle of the view whatever's over it, with nothing to hide the strip that sliding leaves.
    var stays = false { didSet { if stays != oldValue { setNeedsLayout() } } }
    /// Fill the view, for a map that goes on past the globe's edge.
    var fills = false { didSet { if fills != oldValue { setNeedsLayout() } } }

    init(_ map: MKMapView) {
        self.map = map
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        // Space goes on where the map doesn't.
        for _ in 0..<130 {
            let s = CALayer(), size = CGFloat.random(in: 0.6...1.5)
            s.frame = CGRect(x: .random(in: 0...1400), y: .random(in: 0...1400), width: size, height: size)
            s.cornerRadius = size / 2
            s.backgroundColor = UIColor(white: 1, alpha: .random(in: 0.35...0.9)).cgColor
            layer.addSublayer(s)
        }
        addSubview(map)
    }

    required init?(coder: NSCoder) { nil }

    func show(radius r: CGFloat?, animated: Bool) {
        guard r != radius else { return }
        radius = r
        setNeedsLayout()
        if animated { UIView.animate(withDuration: 1, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) { self.layoutIfNeeded() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let beside = !fills && !stays && covered.left + covered.right > 0
        let size = CGSize(width: beside ? min(bounds.width, ((bounds.width - covered.left - covered.right) / 2).rounded() * 2 + 60) : bounds.width,
                          // Its middle is a little off the screen's, so it has to be taller to reach both ends.
                          height: bounds.height + (beside ? abs(covered.top - covered.bottom).rounded(.up) : 0))
        if map.bounds.size != size {
            UIView.performWithoutAnimation { map.bounds.size = size }
            place(size)
            resized()
        }
        place(size)
    }

    private func place(_ size: CGSize) {
        let clear = bounds.inset(by: covered)
        var at = CGPoint(x: clear.midX, y: clear.midY)
        // Too big for the gap: its top shows, rising from behind the panel.
        if let radius, radius * 2 + 40 > clear.height { at.y = min(bounds.midY, max(at.y, clear.minY + 22 + radius)) }
        if stays || fills { at = CGPoint(x: bounds.midX, y: bounds.midY) }
        // On whole points, or its edge shows as a hairline.
        map.center = CGPoint(x: (at.x - size.width / 2).rounded() + size.width / 2, y: (at.y - size.height / 2).rounded() + size.height / 2)
        // Apple's name and the legal link stay where they can be seen.
        map.layoutMargins = UIEdgeInsets(top: clear.minY - map.frame.minY, left: clear.minX - map.frame.minX + 12, bottom: map.frame.maxY - clear.maxY + 4, right: map.frame.maxX - clear.maxX + 12)
    }

    /// What the panel leaves.
    var clear: CGSize { CGSize(width: max(80, bounds.width - covered.left - covered.right), height: max(80, bounds.height - covered.top - covered.bottom)) }
}

/// Flies the camera, draws the lines and moves the plane.
final class Pilot: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
    var onTap: (GlobeView.GlobeTap) -> Void = { _ in }
    var spins = false { didSet { if spins != oldValue { wake() } } }

    private weak var map: MKMapView?
    private var scene = GlobeScene()
    private var style: GlobeStyle?
    /// Framed by itself, not by a finger.
    private var framed = false
    private var replay: Replay?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0

    private struct Shot { var at: Spot; var distance: Double }
    private var move: (from: Shot, to: Shot, km: Double, start: CFTimeInterval, length: Double)?
    private var placed = false
    /// When it was last touched, or started turning.
    private var touched: CFTimeInterval = -100
    private var turningSince: CFTimeInterval = 0

    private var plane: PlanePoint?
    private var planeWay: (way: FlightWay, km: Double)?
    private var planeStart: CFTimeInterval = 0
    /// The lines flown so far in a replay, the last one still being drawn, and the airports seen.
    private var trails: [MKPolyline] = []
    private var trailEnd = 0.0
    private var trailWay = FlightWay(Spot(lat: 0, lon: 0), Spot(lat: 0, lon: 0))
    private var pins: [String: [Point]] = [:]
    /// How each group of lines is drawn, and whether it's the glow under them.
    private var looks: [ObjectIdentifier: (LineLook, glow: Bool)] = [:]
    private var playing = -1
    private var playedTo = 0.0
    private var landed = false
    private var finished = false
    /// It starts once the camera is there, and follows a scrub for a moment even when it's paused.
    private var holdUntil: CFTimeInterval = 0
    private var chaseUntil: CFTimeInterval = 0

    private var holder: GlobeHolder? { map?.superview as? GlobeHolder }

    private static let earth = 6_371_000.0
    /// The farthest away MapKit goes.
    private static let farthest = 31_000_000.0

    /// How strongly the camera magnifies: its view is 30° across the longer side.
    private var focal: Double { max(map?.bounds.width ?? 0, map?.bounds.height ?? 0, 100) / 2 / tan(.pi / 12) }

    /// How far away the whole Earth just fits.
    private var whole: Double {
        guard let holder, holder.bounds.width > 0 else { return Self.farthest }
        let r = min(holder.clear.width * 0.455, max(holder.clear.height * 0.46, holder.bounds.height * 0.3))
        return min(Self.farthest, Self.earth * ((1 + pow(focal / r, 2)).squareRoot() - 1))
    }

    /// How big the Earth looks from a distance.
    private func radius(from d: Double) -> CGFloat { focal * Self.earth / (pow(Self.earth + d, 2) - pow(Self.earth, 2)).squareRoot() }

    /// How far away everything within some distance of the middle fits.
    private func distance(showing km: Double) -> Double {
        guard let room = holder?.clear else { return 10_000_000 }
        let R = Self.earth, t = km / 6371
        if t > 1.35 { return whole }
        let x = min(room.width * 0.4, room.height * 0.36)
        return min(whole, max(1_100_000, focal * R * sin(t) / x - R * (1 - cos(t))))
    }

    func take(_ map: MKMapView) {
        self.map = map
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        map.addGestureRecognizer(tap)
        let touch = TouchWatcher { [weak self] in self?.held() }
        touch.delegate = self
        map.addGestureRecognizer(touch)
    }

    func stop() { link?.invalidate(); link = nil }

    // MARK: What's shown

    /// The panel moved: there's more or less room.
    func moved(animated: Bool = true) {
        guard framed, replay == nil, placed else { return }
        frame(animated: animated)
    }

    func set(style new: GlobeStyle) {
        guard new != style, let map else { return }
        let was = style
        style = new
        holder?.fills = new == .flat
        switch new {
        case .satellite: map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
        case .named:
            let c = MKHybridMapConfiguration(elevationStyle: .realistic)
            c.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = c
        case .flat:
            let c = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            c.pointOfInterestFilter = .excludingAll
            map.preferredConfiguration = c
        }
        if was != nil { frame(animated: false) }
        wake()
    }

    func set(scene new: GlobeScene) {
        guard new != scene || !placed else { return }
        let refocus = new.focused != scene.focused || new.lines.filter(\.lit).map(\.route) != scene.lines.filter(\.lit).map(\.route) || !placed
        scene = new
        if replay == nil {
            draw()
            if refocus, !scene.dots.isEmpty || !placed { frame(animated: placed) }
        }
        placed = true
        wake()
    }

    func set(replay new: Replay?) {
        // Back from another tab, it carries on.
        guard new !== replay else { if new != nil { wake() }; return }
        if let holder, holder.covered.right > 0 || holder.map.bounds.width < holder.bounds.width {
            // The map changes size with the panel gone, so it's faded across.
            UIView.transition(with: holder, duration: 0.5, options: [.transitionCrossDissolve, .allowUserInteraction]) {}
        }
        replay = new
        holder?.stays = new != nil
        move = nil
        playing = -1
        if new == nil {
            draw()
            frame(animated: true)
        }
        wake()
    }

    private func clear() {
        guard let map else { return }
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        looks = [:]
        plane = nil; planeWay = nil
        trails = []; pins = [:]
    }

    private func draw() {
        guard let map else { return }
        clear()
        // The most flown go on top, each with a glow under it.
        var tiers: [LineLook: [MKPolyline]] = [:]
        for l in scene.lines { tiers[LineLook(l, focused: scene.focused), default: []].append(line(l.a, l.b)) }
        for (look, lines) in tiers.sorted(by: { $0.key.rank < $1.key.rank }) {
            for glow in look.glows ? [true, false] : [false] {
                let o = MKMultiPolyline(lines)
                looks[ObjectIdentifier(o)] = (look, glow)
                map.addOverlay(o, level: .aboveLabels)
            }
        }
        let ranked = scene.dots.sorted { $0.visits > $1.visits }
        map.addAnnotations(ranked.enumerated().flatMap { i, d in
            // Two close together each keep their name on the outside.
            let near = ranked.filter { $0.code != d.code }.map { ($0.spot, distanceKm($0.spot, d.spot)) }.min { $0.1 < $1.1 }
            let above = near.map { $0.1 < 1200 && $0.0.lat < d.spot.lat } ?? false
            return [Point(d, rank: i, label: false)] + (d.lit ? [Point(d, rank: i, label: true, above: above)] : [])
        })
        if let p = scene.plane {
            planeWay = (FlightWay(p.from, p.to), distanceKm(p.from, p.to))
            planeStart = CACurrentMediaTime() + 0.8
            let point = PlanePoint(p.from)
            plane = point
            map.addAnnotation(point)
        }
    }

    private func line(_ a: Spot, _ b: Spot) -> MKPolyline {
        let way = FlightWay(a, b)
        guard way.bends else { return MKGeodesicPolyline(coordinates: [CLLocationCoordinate2D(a), CLLocationCoordinate2D(b)], count: 2) }
        // Point by point, carrying on past the edge of the map rather than jumping back across it.
        let world = MKMapSize.world.width
        var points: [MKMapPoint] = []
        for i in 0...160 {
            var p = MKMapPoint(CLLocationCoordinate2D(way.at(Double(i) / 160)))
            if let q = points.last { p.x += ((q.x - p.x) / world).rounded() * world }
            points.append(p)
        }
        return MKPolyline(points: points, count: points.count)
    }

    // MARK: The camera

    /// Points it at what's lit, or at everywhere you've been.
    private func frame(animated: Bool) {
        guard let map, replay == nil else { return }
        framed = true
        let spots = scene.dots.filter(\.lit).map(\.spot)
        if style == .flat {
            move = nil
            // MapKit fits a flat map inside its margins, which are what the panel leaves.
            holder?.layoutIfNeeded()
            guard scene.focused, !spots.isEmpty else {
                // As far out as a flat map goes, which is less than the whole world, around where you've been most.
                let k = MKMapSize.world.width / (2 * max(map.bounds.width, map.bounds.height, 1)), mid = usual
                let at = MKMapPoint(CLLocationCoordinate2D(Spot(lat: mid.lat - 10, lon: mid.lon)))
                let clear = map.bounds.inset(by: map.layoutMargins).size
                map.setVisibleMapRect(MKMapRect(x: at.x - clear.width * k / 2, y: at.y - clear.height * k / 2, width: clear.width * k, height: clear.height * k), animated: animated)
                return
            }
            let lit = scene.lines.filter(\.lit)
            var rect = spots.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint(CLLocationCoordinate2D($1)), size: MKMapSize(width: 0, height: 0))) }
            // The way there can go farther north than either end.
            if lit.count < 60 { for l in lit where !crossesDateLine(l.a, l.b) { rect = rect.union(line(l.a, l.b).boundingMapRect) } }
            if rect.width < 400_000 { rect = rect.insetBy(dx: -400_000, dy: -400_000) }
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 34, left: 24, bottom: 24, right: 24), animated: animated)
            return
        }
        var shot = Shot(at: usual, distance: whole)
        if scene.focused, let mid = middle(spots) {
            let reach = spots.map { distanceKm(mid, $0) }.max() ?? 0
            shot = Shot(at: mid, distance: distance(showing: reach))
        }
        holder?.show(radius: shot.distance > whole * 0.75 ? radius(from: shot.distance) : nil, animated: animated)
        if animated {
            fly(to: shot, length: 1.6)
        } else {
            move = nil
            look(shot)
        }
    }

    /// The middle of where you go, not too near a pole.
    private var usual: Spot {
        guard let mid = middle(scene.dots.flatMap { d in Array(repeating: d.spot, count: min(6, 1 + d.visits / 4)) }) else { return Spot(lat: 28, lon: -40) }
        return Spot(lat: min(38, max(-30, mid.lat)), lon: mid.lon)
    }

    private func look(_ s: Shot) {
        map?.setCamera(MKMapCamera(lookingAtCenter: CLLocationCoordinate2D(s.at), fromDistance: s.distance, pitch: 0, heading: 0), animated: false)
    }

    private var shot: Shot? {
        guard let c = map?.camera, c.centerCoordinateDistance.isFinite, c.centerCoordinateDistance > 0 else { return nil }
        return Shot(at: Spot(lat: c.centerCoordinate.latitude, lon: c.centerCoordinate.longitude), distance: c.centerCoordinateDistance)
    }

    private func fly(to: Shot, length: Double) {
        guard let from = shot, !UIAccessibility.isReduceMotionEnabled else { move = nil; look(to); return }
        move = (from, to, distanceKm(from.at, to.at), CACurrentMediaTime(), length)
        wake()
    }

    private func held() {
        touched = CACurrentMediaTime()
        chaseUntil = 0
        move = nil
        framed = false
    }

    // MARK: Every frame

    private func wake() {
        turningSince = CACurrentMediaTime()
        guard link == nil else { link?.isPaused = false; return }
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime(), dt = min(0.05, max(0.001, now - last))
        last = now
        guard let map, map.window != nil else { l.isPaused = true; return }
        var busy = false

        if let replay { busy = play(replay, now, dt) }
        if let m = move {
            busy = true
            let t = min(1, (now - m.start) / m.length)
            let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            // Going far, it backs off on the way.
            let rise = 1 + 0.55 * sin(.pi * t) * min(1, m.km / 6000)
            let d = exp(log(m.from.distance) + (log(m.to.distance) - log(m.from.distance)) * e) * rise
            look(Shot(at: along(m.from.at, m.to.at, e), distance: min(d, max(whole * 1.1, m.from.distance))))
            if t >= 1 { move = nil; touched = max(touched, now - 6) }
        } else if replay == nil, spins, style != .flat, !scene.focused, now - touched > 8, now - turningSince < 180, let s = shot, s.distance > 8_000_000 {
            busy = true
            let ease = min(1, (now - max(touched + 8, turningSince)) / 2)
            var lon = s.at.lon + 2.6 * dt * ease
            if lon > 180 { lon -= 360 }
            look(Shot(at: Spot(lat: s.at.lat, lon: lon), distance: s.distance))
        }
        if replay == nil, let plane, let way = planeWay {
            busy = true
            // Across, a moment at the gate, and across again.
            let length = 3.2 + way.km / 3500
            let t = max(0, now - planeStart).truncatingRemainder(dividingBy: length + 1.2) / length
            let u = min(1, t)
            put(plane, at: u * u * (3 - 2 * u), way: way.way)
        }
        // It may be about to turn again.
        if !busy, !(spins && style != .flat && !scene.focused && now - turningSince < 180) { l.isPaused = true }
    }

    private func put(_ p: PlanePoint, at t: Double, way: FlightWay) {
        guard let map else { return }
        let here = way.at(t)
        p.coordinate = CLLocationCoordinate2D(here)
        guard let v = map.view(for: p) as? PlaneView else { return }
        let a = map.convert(CLLocationCoordinate2D(way.at(max(0, t - 0.004))), toPointTo: map)
        let b = map.convert(CLLocationCoordinate2D(way.at(min(1, t + 0.004))), toPointTo: map)
        if hypot(b.x - a.x, b.y - a.y) > 0.01 { v.turn(atan2(b.y - a.y, b.x - a.x)) }
    }

    /// One step of the replay: moves it on, then shows that moment, however far it is from the last one.
    private func play(_ r: Replay, _ now: CFTimeInterval, _ dt: Double) -> Bool {
        guard let map else { return false }
        if playing != r.version {
            playing = r.version
            clear()
            playedTo = r.time; landed = false; finished = false
            holder?.stays = true
            fly(to: Shot(at: lowered(r.line.ends[0].from, from: whole * 0.6), distance: whole * 0.6), length: 1)
            holdUntil = now + 1.2
        }
        if r.time != playedTo {
            // Scrubbed or skipped.
            holdUntil = 0
            chaseUntil = now + 1.5
            move = nil
        }
        if r.running, now >= holdUntil {
            r.advance(dt)
            // Changing it can make SwiftUI catch up, and close this replay before the next line.
            guard replay === r, playing == r.version else { return true }
        }
        playedTo = r.time

        let m = r.line.at(r.time), (a, b) = r.line.ends[m.index]
        let e = m.part * m.part * (3 - 2 * m.part)
        if trails.count != m.index + 1 || trails.isEmpty {
            if trails.count > m.index + 1 {
                map.removeOverlays(Array(trails[(m.index + 1)...]))
                trails.removeSubrange((m.index + 1)...)
            } else {
                draw(trails.last, to: 1)
                let new = r.line.ends[trails.count...m.index].map { line($0.from, $0.to) }
                trails += new
                map.addOverlays(new, level: .aboveLabels)
            }
            trailWay = FlightWay(a, b)
            trailEnd = -1
            see(r.line.airports(at: m), r)
        } else if m.landed != landed {
            see(r.line.airports(at: m), r)
        }
        landed = m.landed
        if e != trailEnd { trailEnd = e; draw(trails.last, to: e) }

        if r.done != finished {
            finished = r.done
            if finished {
                if let plane { map.removeAnnotation(plane); self.plane = nil }
                fly(to: Shot(at: b, distance: whole), length: 2.4)
                holder?.show(radius: radius(from: whole), animated: false)
            }
            // The whole Earth sits clear of the controls; any nearer, it fills the screen.
            UIView.animate(withDuration: finished ? 2.4 : 0.6, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                self.holder?.stays = !self.finished
                self.holder?.layoutIfNeeded()
            }
        }
        guard !r.done else { return true }
        if plane == nil { let p = PlanePoint(a); plane = p; map.addAnnotation(p) }
        if let plane { put(plane, at: e, way: trailWay) }

        // The camera trails after the plane, nearer for a short hop, unless a finger is turning the globe.
        if move == nil, now < chaseUntil || (r.running && now - touched > 2.5), let s = shot {
            let k = 1 - exp(-dt * (now < chaseUntil ? 6 : max(2, 1.6 * r.speed / r.line.lengths[m.index])))
            // Not too near: the ground there takes time to load, and the globe is the point.
            let want = max(whole * 0.5, distance(showing: r.line.kms[m.index]))
            let far = s.distance + (want - s.distance) * k * 0.35
            look(Shot(at: along(s.at, lowered(along(a, b, min(1, e + 0.12)), from: far), k), distance: far))
        }
        return true
    }

    private func draw(_ t: MKPolyline?, to end: Double) {
        guard let t, let r = map?.renderer(for: t) as? MKPolylineRenderer else { return }
        r.strokeEnd = end
    }

    /// Where to look so a place shows above the controls at the bottom, not behind them.
    private func lowered(_ s: Spot, from d: Double) -> Spot {
        guard let c = holder?.covered else { return s }
        let up = max(0, Double(c.bottom - c.top) / 2)
        return Spot(lat: max(-80, s.lat - min(0.35, up * d / (focal * Self.earth)) * 180 / .pi), lon: s.lon)
    }

    /// Exactly these airports are on the globe.
    private func see(_ codes: Set<String>, _ r: Replay) {
        guard let map else { return }
        for (c, p) in pins where !codes.contains(c) { map.removeAnnotations(p); pins[c] = nil }
        for c in codes.sorted() where pins[c] == nil {
            guard let spot = r.log.airport(c)?.spot else { continue }
            let d = GlobeScene.Dot(code: c, spot: spot, visits: 1, lit: true)
            let p = [Point(d, rank: 0, label: false), Point(d, rank: pins.count, label: true)]
            pins[c] = p
            map.addAnnotations(p)
        }
    }

    /// Airports round the back of the Earth stay out of sight: MapKit draws them in the sky beside it.
    private func hideFar() {
        guard let map else { return }
        for case let p as Point in map.annotations {
            guard let v = map.view(for: p) else { continue }
            let hide = !faces(p.dot.spot)
            if v.isHidden != hide { v.isHidden = hide }
        }
    }

    // MARK: MapKit asks

    func mapViewDidChangeVisibleRegion(_ map: MKMapView) { hideFar() }

    func mapView(_ map: MKMapView, didAdd views: [MKAnnotationView]) { hideFar() }

    func mapView(_ map: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        if let t = overlay as? MKPolyline {
            let r = MKPolylineRenderer(polyline: t)
            r.strokeColor = UIColor(hex: 0x5CC8FF)
            r.lineWidth = 2.6
            r.lineCap = .round
            r.strokeEnd = t === trails.last ? max(0, trailEnd) : 1
            return r
        }
        guard let l = overlay as? MKMultiPolyline, let (look, glow) = looks[ObjectIdentifier(l)] else { return MKOverlayRenderer(overlay: overlay) }
        let r = MKMultiPolylineRenderer(multiPolyline: l)
        r.strokeColor = glow ? look.color.withAlphaComponent(0.2) : look.color
        r.lineWidth = glow ? look.width + 4.5 : look.width
        r.lineCap = .round
        if look.dashed { r.lineDashPattern = [2, 6] }
        return r
    }

    func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if annotation is PlanePoint { return map.dequeueReusableAnnotationView(withIdentifier: PlaneView.id, for: annotation) }
        guard let p = annotation as? Point else { return nil }
        return map.dequeueReusableAnnotationView(withIdentifier: p.label ? CodeView.id : DotView.id, for: p)
    }

    func mapView(_ map: MKMapView, didSelect annotation: MKAnnotation) {
        map.deselectAnnotation(annotation, animated: false)
        guard replay == nil, let p = annotation as? Point else { return }
        onTap(.airport(p.dot.code))
    }

    // MARK: Touch

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard let map, replay == nil else { return }
        let at = g.location(in: map)
        // The nearest airport within a finger's width, then the nearest line.
        let front = scene.dots.filter { faces($0.spot) }
        let dot = front.map { ($0, away(map.convert(CLLocationCoordinate2D($0.spot), toPointTo: map), at)) }.min { $0.1 < $1.1 }
        if let dot, dot.1 < 24 { onTap(.airport(dot.0.code)); return }
        var best: (Route, CGFloat)?
        for l in scene.lines {
            let n = min(80, max(12, Int(distanceKm(l.a, l.b) / 150)))
            let way = FlightWay(l.a, l.b)
            var before: CGPoint?
            for i in 0...n {
                let s = way.at(Double(i) / Double(n))
                guard faces(s) else { before = nil; continue }
                let p = map.convert(CLLocationCoordinate2D(s), toPointTo: map)
                if let q = before {
                    let d = away(at, from: q, to: p)
                    if d < best?.1 ?? 18 { best = (l.route, d) }
                }
                before = p
            }
        }
        onTap(best.map { .route($0.0) } ?? .nothing)
    }

    /// On this side of the Earth.
    private func faces(_ s: Spot) -> Bool {
        guard style != .flat, let c = shot else { return true }
        return distanceKm(c.at, s) / 6371 < acos(Self.earth / (Self.earth + c.distance)) - 0.08
    }

    private func away(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func away(_ p: CGPoint, from a: CGPoint, to b: CGPoint) -> CGFloat {
        let l = pow(b.x - a.x, 2) + pow(b.y - a.y, 2)
        let t = l == 0 ? 0 : max(0, min(1, ((p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y)) / l))
        return away(p, CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)))
    }
}

extension CLLocationCoordinate2D {
    init(_ s: Spot) { self.init(latitude: s.lat, longitude: s.lon) }
}

/// How a line looks: thicker and brighter the more it's flown (once, a few times, ten or more).
private struct LineLook: Hashable {
    var tier: Int
    var lit: Bool
    var focused: Bool
    var ahead: Bool

    init(_ l: GlobeScene.Line, focused: Bool) {
        tier = l.flights >= 10 ? 2 : l.flights >= 2 ? 1 : 0
        lit = l.lit
        ahead = l.ahead
        self.focused = focused
    }

    var rank: Int { (lit ? 10 : 0) + tier }
    var glows: Bool { lit && !ahead }
    var dashed: Bool { ahead }
    var width: CGFloat { (lit ? [1.7, 2.7, 4.2] : [1.2, 1.6, 2.2])[tier] }
    var color: UIColor {
        if !lit { return UIColor(hex: 0x4C86C8).withAlphaComponent(0.3) }
        if ahead { return UIColor(hex: 0xFFC76B) }
        return UIColor(hex: focused ? 0x7CD6FF : [0x3E9BFF, 0x57B7FF, 0xA6E2FF][tier])
    }
}

private final class Point: NSObject, MKAnnotation {
    let dot: GlobeScene.Dot
    let rank: Int
    let label: Bool
    var above = false
    let coordinate: CLLocationCoordinate2D
    var title: String? { nil }

    init(_ d: GlobeScene.Dot, rank: Int, label: Bool, above: Bool = false) {
        dot = d; self.rank = rank; self.label = label; self.above = above
        coordinate = CLLocationCoordinate2D(d.spot)
    }
}

private final class PlanePoint: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(_ s: Spot) { coordinate = CLLocationCoordinate2D(s) }
}

/// An airport: bigger the more you've been there.
private final class DotView: MKAnnotationView {
    static let id = "dot"
    private let disc = CALayer()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 26, height: 26)
        collisionMode = .none
        displayPriority = .required
        disc.borderColor = UIColor(hex: 0x2F8DFF).cgColor
        disc.backgroundColor = UIColor.white.cgColor
        disc.shadowColor = UIColor(hex: 0x57B7FF).cgColor
        disc.shadowOffset = .zero
        disc.shadowOpacity = 0.9
        layer.addSublayer(disc)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        guard let p = annotation as? Point else { return }
        let size: CGFloat = (p.dot.visits >= 10 ? 13 : p.dot.visits >= 2 ? 9.5 : 7) * (p.dot.lit ? 1 : 0.7)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.frame = CGRect(x: (bounds.width - size) / 2, y: (bounds.height - size) / 2, width: size, height: size)
        disc.cornerRadius = size / 2
        disc.borderWidth = size > 9 ? 2.5 : 1.8
        disc.shadowRadius = size / 2
        CATransaction.commit()
        alpha = p.dot.lit ? 1 : 0.45
        zPriority = MKAnnotationViewZPriority(rawValue: Float(max(1, 900 - p.rank)))
        accessibilityLabel = "\(p.dot.code), \(counted(p.dot.visits, "flight"))"
    }
}

/// An airport's code, beside its dot when there's room for it.
private final class CodeView: MKAnnotationView {
    static let id = "code"
    private let text = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 32, height: 14)
        collisionMode = .rectangle
        text.frame = bounds
        text.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        text.textColor = .white
        text.textAlignment = .center
        text.layer.shadowColor = UIColor.black.cgColor
        text.layer.shadowOpacity = 1
        text.layer.shadowRadius = 2
        text.layer.shadowOffset = .zero
        addSubview(text)
        isAccessibilityElement = false
        set()
    }

    required init?(coder: NSCoder) { nil }

    // Now rather than when it's shown: MapKit decides who gives way before that.
    override var annotation: MKAnnotation? { didSet { set() } }

    private func set() {
        guard let p = annotation as? Point else { return }
        text.text = p.dot.code
        centerOffset = CGPoint(x: 0, y: p.above ? -14 : 14)
        zPriority = MKAnnotationViewZPriority(rawValue: 950)
        displayPriority = MKFeatureDisplayPriority(rawValue: Float(max(100, 990 - p.rank * 4)))
    }
}

private final class PlaneView: MKAnnotationView {
    static let id = "plane"
    private let icon = UIImageView(image: UIImage(systemName: "airplane", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .bold)))

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 34, height: 34)
        collisionMode = .none
        displayPriority = .required
        zPriority = .max
        isUserInteractionEnabled = false
        icon.tintColor = .white
        icon.contentMode = .center
        icon.frame = bounds
        icon.layer.shadowColor = UIColor.black.cgColor
        icon.layer.shadowOpacity = 0.7
        icon.layer.shadowRadius = 3
        icon.layer.shadowOffset = .zero
        addSubview(icon)
    }

    required init?(coder: NSCoder) { nil }

    func turn(_ angle: CGFloat) { icon.transform = CGAffineTransform(rotationAngle: angle) }
}

/// Notices a finger without taking the touch from the map.
private final class TouchWatcher: UIGestureRecognizer {
    private let began: () -> Void
    init(_ began: @escaping () -> Void) { self.began = began; super.init(target: nil, action: nil); cancelsTouchesInView = false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { began() }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { began() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { began(); state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
}
