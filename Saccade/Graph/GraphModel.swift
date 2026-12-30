import Observation
import SwiftUI

/// The graph on screen: where each note is, which one is chosen, and what's being done. It outlives the screen, so coming back
/// from a note finds it as it was.
@MainActor @Observable
final class GraphModel {
    enum Layout: String, CaseIterable {
        case graph, list

        var name: String { rawValue.capitalized }
    }

    /// What a note's colour stands for.
    enum Colours: String, CaseIterable {
        case kind, folder

        var name: String { rawValue.capitalized }
    }

    /// How many links away from the chosen note is lit.
    enum Reach: Int, CaseIterable {
        case one = 1, two = 2, all = 0

        var name: String { self == .all ? "All" : "\(rawValue)" }
    }

    /// One of the colours in use, which can be turned off to hide everything that has it.
    enum Group: Hashable {
        case kind(NoteGraph.Kind), folder(UUID?), databases
    }

    struct Notice: Equatable {
        let id = UUID()
        var text: String
        var icon: String
        var canUndo = true
    }

    enum Direction { case up, down, left, right }

    // MARK: What there is

    private(set) var graph = NoteGraph()
    /// Where each note belongs, in points at a zoom of 1. Kept on this device.
    private(set) var homes: [UUID: CGPoint]
    /// Where notes are for the moment, if that isn't where they belong.
    private(set) var moved: [UUID: CGPoint] = [:]
    /// New notes are being found a place.
    private(set) var isPlacing = false

    // MARK: How it's looked at

    var view: Layout { didSet { defaults.set(view.rawValue, forKey: "graphView") } }
    var colours: Colours {
        didSet {
            defaults.set(colours.rawValue, forKey: "graphColours")
            if colours != oldValue { hidden = [] }
        }
    }
    var reach: Reach { didSet { defaults.set(reach.rawValue, forKey: "graphReach") } }
    /// The colours turned off.
    var hidden: Set<Group> = []
    private(set) var scale: CGFloat = 1
    /// Where the middle of the graph's own space is on the screen.
    private(set) var offset = CGPoint.zero
    @ObservationIgnored private(set) var size = CGSize.zero
    /// To be fitted to the screen once its size and everything's place are known.
    @ObservationIgnored private var needsFit = true
    /// Everything was fitted to the screen, and it hasn't been moved since.
    @ObservationIgnored private var isFitted = false
    /// To be brought into view as soon as there's somewhere to bring it.
    @ObservationIgnored private var showing: UUID?

    // MARK: What's being done

    private(set) var chosen: UUID? { didSet { if chosen != oldValue { measure() } } }
    /// The next note chosen is linked to this one.
    private(set) var isLinking = false
    /// The note the arrow keys are on while there's one to choose for a link.
    private(set) var aim: UUID?
    private(set) var notice: Notice?
    private var steps: [UUID: Int] = [:]

    let library: Library
    let history = StepHistory()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var reducesMotion: () -> Bool = { UIAccessibility.isReduceMotionEnabled }
    @ObservationIgnored private var placing: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    init(library: Library, defaults: UserDefaults = .standard) {
        (self.library, self.defaults) = (library, defaults)
        view = defaults.string(forKey: "graphView").flatMap(Layout.init) ?? .graph
        colours = defaults.string(forKey: "graphColours").flatMap(Colours.init) ?? .kind
        reach = (defaults.object(forKey: "graphReach") as? Int).flatMap(Reach.init) ?? .one
        let saved = defaults.dictionary(forKey: "graphPlaces") as? [String: [Double]] ?? [:]
        homes = Dictionary(saved.compactMap { key, at in
            guard let id = UUID(uuidString: key), at.count == 2 else { return nil }
            return (id, CGPoint(x: at[0], y: at[1]))
        }) { first, _ in first }
    }

    // MARK: Keeping up

    /// Takes in what the library has now. Notes that are new to the graph are found a place, and the rest stay where they are.
    func take(_ new: NoteGraph) {
        if new != graph { graph = new }
        if graph[aim] == nil { aim = nil }
        if let wanted = graph[showing]?.id { chosen = wanted }
        if graph[chosen] == nil {
            isLinking = false
            chosen = graph.mostLinked
        }
        measure()
        findPlaces()
    }

    private func measure() {
        let new = chosen.map(graph.steps) ?? [:]
        if steps != new { steps = new }
    }

    private func findPlaces() {
        placing?.cancel()
        guard graph.nodes.contains(where: { homes[$0.id] == nil }) else {
            isPlacing = false
            return arrive()
        }
        isPlacing = true
        let graph = graph, known = homes
        placing = Task {
            let places = await Task.detached(priority: .userInitiated) { GraphLayout.places(for: graph, keeping: known) }.value
            guard !Task.isCancelled else { return }
            // Any moved in the meantime stay where they were put.
            homes.merge(places) { mine, _ in mine }
            isPlacing = false
            save()
            arrive()
        }
    }

    /// For tests, which can't wait for a screen.
    func placed() async { await placing?.value }

    private func arrive() {
        guard size.width > 0, size.height > 0, !isPlacing, !graph.nodes.isEmpty else { return }
        if needsFit {
            (needsFit, isFitted) = (false, true)
            (scale, offset) = fitted()
        }
        if let id = showing, homes[id] != nil {
            showing = nil
            reveal(id)
        }
    }

    private func save() {
        // Those of notes that have gone are kept only as long as the graph hasn't been laid out without them.
        defaults.set(Dictionary(uniqueKeysWithValues: homes.filter { graph[$0.key] != nil }.map { ($0.key.uuidString, [Double($0.value.x), Double($0.value.y)]) }), forKey: "graphPlaces")
    }

    /// Lays everything out afresh.
    func tidy() {
        let before = homes, graph = graph
        placing?.cancel()
        isPlacing = true
        placing = Task {
            let after = await Task.detached(priority: .userInitiated) { GraphLayout.places(for: graph) }.value
            guard !Task.isCancelled else { return }
            isPlacing = false
            put(after)
            record { $0.put(before) } redo: { $0.put(after) }
            say("Graph tidied", "checkmark")
        }
    }

    private func put(_ places: [UUID: CGPoint]) {
        homes.merge(places) { _, new in new }
        save()
        showAll()
    }

    // MARK: Colours

    func group(of node: NoteGraph.Node) -> Group {
        if colours == .kind { return .kind(node.kind) }
        return node.kind == .database ? .databases : .folder(node.folder)
    }

    /// The colours in use, in the order they're listed.
    var groups: [Group] {
        let used = Set(graph.nodes.map(group))
        let all: [Group] = colours == .kind ? NoteGraph.Kind.allCases.map { .kind($0) } : library.tree.rows().map { .folder($0.id) } + [.folder(nil), .databases]
        return all.filter(used.contains)
    }

    func isShown(_ node: NoteGraph.Node) -> Bool { !hidden.contains(group(of: node)) }
    var shown: [NoteGraph.Node] { hidden.isEmpty ? graph.nodes : graph.nodes.filter(isShown) }

    /// Within reach of the chosen note. While there's one to choose for a link, they all are.
    func isLit(_ id: UUID) -> Bool { isLinking || reach == .all || steps[id].map { $0 <= reach.rawValue } == true }

    // MARK: Choosing and linking

    /// Chooses a note, or links the chosen one to it if that's what was asked for.
    func choose(_ id: UUID) {
        guard graph[id] != nil else { return }
        if isLinking {
            guard let chosen, chosen != id else { return }
            stopLinking()
            link(chosen, to: id)
        } else {
            chosen = id
        }
    }

    /// Chooses a note and makes sure that it can be seen.
    func show(_ id: UUID) {
        stopLinking()
        if let node = graph[id] {
            hidden.remove(group(of: node))
            chosen = id
        }
        showing = id
        arrive()
    }

    func startLinking() {
        guard chosen != nil else { return }
        (isLinking, aim) = (true, nil)
    }

    func stopLinking() { (isLinking, aim) = (false, nil) }

    func link(_ from: UUID, to: UUID) {
        guard from != to else { return }
        let title = graph[to]?.title ?? library.notes.first { $0.id == to }?.title ?? "that note"
        guard graph.reasons(from, to).isEmpty else { return say("Already linked to “\(title)”", "link", canUndo: false) }
        library.link(from, to: to)
        record { $0.library.unlink(from, to) } redo: { $0.library.link(from, to: to) }
        say("Linked to “\(title)”", "link")
    }

    /// Makes a document and links it to the chosen note.
    func link(_ from: UUID, toNew title: String) async {
        do { link(from, to: try await library.createDocument(titled: title, in: library.tree[graph[from]?.folder]?.id).id) } catch { library.errorMessage = error.localizedDescription }
    }

    /// Only one made by hand. The rest are in what a note says.
    func unlink(_ a: UUID, _ b: UUID) {
        guard graph.reasons(a, b).contains(.hand) else { return }
        let title = graph[b]?.title ?? "that note"
        library.unlink(a, b)
        record { $0.library.link(a, to: b) } redo: { $0.library.unlink(a, b) }
        say("Link to “\(title)” removed", "link")
    }

    private func say(_ text: String, _ icon: String, canUndo: Bool = true) {
        notice = Notice(text: text, icon: icon, canUndo: canUndo)
        noticeTask?.cancel()
        // It can still be undone afterwards, with ⌘Z or by the button beside the link.
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { notice = nil }
        }
    }

    func undoNotice() { history.undo() }

    /// The notice offers to undo the last step, so it goes as soon as there's another, or that one has been undone.
    private func record(undo: @escaping (GraphModel) -> Void, redo: @escaping (GraphModel) -> Void) {
        notice = nil
        func run(_ change: @escaping (GraphModel) -> Void) -> () -> Void {
            { [weak self] in
                guard let self else { return }
                notice = nil
                change(self)
            }
        }
        history.record(undo: run(undo), redo: run(redo))
    }

    // MARK: Looking around

    func place(of id: UUID) -> CGPoint? { moved[id] ?? homes[id] }
    func onScreen(_ point: CGPoint) -> CGPoint { point * scale + offset }
    private func inGraph(_ point: CGPoint) -> CGPoint { (point - offset) * (1 / scale) }

    func resize(_ new: CGSize) {
        guard new.width > 0, new.height > 0, new != size else { return }
        // Turned round, or beside something else now.
        if isFitted, size.width > 0, new.width != size.width { needsFit = true }
        // Otherwise what was in the middle stays there.
        if size.width > 0 { offset = offset + CGPoint(x: (new.width - size.width) / 2, y: (new.height - size.height) / 2) }
        size = new
        arrive()
    }

    private static let zooms: ClosedRange<CGFloat> = 0.1...3

    /// Everything on screen, with room at the sides for names.
    private func fitted() -> (CGFloat, CGPoint) {
        let points = shown.compactMap { homes[$0.id] }
        guard let first = points.first else { return (scale, offset) }
        let box = points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        let room = CGSize(width: max(size.width - 150, 60), height: max(size.height - 110, 60))
        let scale = min(max(min(room.width / max(box.width, 1), room.height / max(box.height, 1)), Self.zooms.lowerBound), 1.25)
        return (scale, CGPoint(x: size.width / 2, y: size.height / 2) - box.center * scale)
    }

    func showAll() {
        guard size.width > 0 else { return needsFit = true }
        let (scale, offset) = fitted()
        travel(to: scale, offset)
        isFitted = true
    }

    func pan(by change: CGPoint) {
        (trip, isFitted) = (nil, false)
        offset = offset + change
    }

    /// Zooms about a point on the screen, which stays where it is. The buttons zoom about the middle.
    func zoom(by factor: CGFloat, at point: CGPoint? = nil) {
        isFitted = false
        let end = trip?.end ?? (scale: scale, offset: offset)
        let middle = point ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let new = min(max(end.scale * factor, Self.zooms.lowerBound), Self.zooms.upperBound)
        let target = middle - (middle - end.offset) * (new / end.scale)
        if point == nil { travel(to: new, target) } else { (trip, scale, offset) = (nil, new, target) }
    }

    var canZoomIn: Bool { scale < Self.zooms.upperBound }
    var canZoomOut: Bool { scale > Self.zooms.lowerBound }

    /// Moves only if a note is out of sight or right at the edge.
    private func reveal(_ id: UUID) {
        guard let home = homes[id], size.width > 0 else { return }
        let end = trip?.end ?? (scale: scale, offset: offset)
        let room = CGRect(origin: .zero, size: size).insetBy(dx: min(70, size.width / 4), dy: min(50, size.height / 4))
        guard !room.contains(home * end.scale + end.offset) else { return }
        isFitted = false
        travel(to: end.scale, CGPoint(x: size.width / 2, y: size.height / 2) - home * end.scale)
    }

    /// The note under a finger, or the nearest one to it. Each has 44 points to hit, however small its light.
    func light(at point: CGPoint) -> UUID? {
        shown.compactMap { node in place(of: node.id).map { (node.id, (onScreen($0) - point).length) } }.filter { $0.1 <= 24 }.min { $0.1 < $1.1 }?.0
    }

    /// Goes to the nearest note in a direction, for the arrow keys.
    func go(_ way: Direction) {
        let from = isLinking ? aim ?? chosen : chosen
        guard let from, let start = place(of: from) else { return }
        let unit = switch way {
        case .up: CGPoint(x: 0, y: -1)
        case .down: CGPoint(x: 0, y: 1)
        case .left: CGPoint(x: -1, y: 0)
        case .right: CGPoint(x: 1, y: 0)
        }
        let found = shown.compactMap { node -> (UUID, CGFloat)? in
            guard node.id != from, !(isLinking && node.id == chosen), let place = place(of: node.id) else { return nil }
            let away = place - start, along = away.x * unit.x + away.y * unit.y, aside = abs(away.x * unit.y) + abs(away.y * unit.x)
            // Nothing that's more to the side than ahead.
            return along > 0 && aside <= along * 1.5 ? (node.id, along + aside * 2) : nil
        }.min { $0.1 < $1.1 }?.0
        guard let found else { return }
        if isLinking { aim = found } else { chosen = found }
        reveal(found)
    }

    // MARK: Moving

    private struct Held {
        let id: UUID
        /// From the finger to the note.
        let grip: CGPoint
    }

    private struct Trip {
        let start: (scale: CGFloat, offset: CGPoint)
        let end: (scale: CGFloat, offset: CGPoint)
        var time: CGFloat = 0
    }

    @ObservationIgnored private var held: Held?
    @ObservationIgnored private var speeds: [UUID: CGPoint] = [:]
    /// Those the pointer has set trembling.
    @ObservationIgnored private var stirred: Set<UUID> = []
    @ObservationIgnored private var trip: Trip?
    @ObservationIgnored private lazy var clock = FrameClock { [weak self] in self?.step() ?? false }

    func pickUp(_ id: UUID, at point: CGPoint) {
        guard let place = place(of: id) else { return }
        trip = nil
        choose(id)
        held = Held(id: id, grip: place - inGraph(point))
        moved[id] = place
        speeds[id] = nil
        stirred.remove(id)
    }

    /// Lights near the pointer tremble a little as it goes by, and soon come to rest. They never go further than a
    /// few points, so they can still be hit, and nothing moves while the pointer rests.
    func stir(at point: CGPoint, by move: CGPoint) {
        let length = move.length
        guard length > 0.5, held == nil, trip == nil, !reducesMotion() else { return }
        for node in shown {
            // One that's still on its way back from a lean is left to it.
            guard let place = place(of: node.id), moved[node.id] == nil || stirred.contains(node.id) else { continue }
            let near = 1 - (onScreen(place) - point).length / Self.nearby
            guard near > 0 else { continue }
            var speed = speeds[node.id, default: .zero] + move * (min(length * 0.15, 1.2) * near / length / scale)
            if speed.length * scale > 1.2 { speed = speed * (1.2 / (speed.length * scale)) }
            speeds[node.id] = speed
            moved[node.id] = place
            stirred.insert(node.id)
        }
        if !stirred.isEmpty { clock.start() }
    }

    /// How close the pointer has to be, and how far a light can tremble, in points on the screen.
    private static let nearby: CGFloat = 70
    static let tremble: CGFloat = 4

    /// Where a note's name goes by. Names would swap sides, or come and go, if they went by a light that's trembling.
    func restingPlace(of id: UUID) -> CGPoint? { stirred.contains(id) ? homes[id] : place(of: id) }

    func drag(to point: CGPoint) {
        guard let held else { return }
        moved[held.id] = inGraph(point) + held.grip
        if !reducesMotion() { clock.start() }
    }

    /// Leaves the note where it is. What it was pulling goes back.
    func letGo() {
        guard let held else { return }
        self.held = nil
        guard let after = moved.removeValue(forKey: held.id), let before = homes[held.id] else { return }
        homes[held.id] = after
        save()
        guard after != before else { return }
        let id = held.id
        record { $0.move(id, to: before) } redo: { $0.move(id, to: after) }
    }

    private func move(_ id: UUID, to place: CGPoint) {
        homes[id] = place
        save()
        reveal(id)
    }

    private func travel(to scale: CGFloat, _ offset: CGPoint) {
        guard !reducesMotion() else { return (self.scale, self.offset) = (scale, offset) }
        trip = Trip(start: (self.scale, self.offset), end: (scale, offset))
        clock.start()
    }

    /// A sixtieth of a second. Notes linked to one being dragged lean the way it's going, and spring back once it's let go.
    /// - Returns: Whether there's more to come.
    func step() -> Bool {
        if var trip {
            trip.time = min(trip.time + 1 / 18, 1)
            let done = 1 - pow(1 - trip.time, 3)
            scale = trip.start.scale + (trip.end.scale - trip.start.scale) * done
            offset = trip.start.offset + (trip.end.offset - trip.start.offset) * done
            self.trip = trip.time < 1 ? trip : nil
        }
        var pull = CGPoint.zero, pulled: Set<UUID> = []
        if let held, let at = moved[held.id], let home = homes[held.id] {
            pull = (at - home) * 0.2
            pulled = Set(graph.linked(to: held.id))
        }
        var moved = moved
        for id in pulled.union(moved.keys) where id != held?.id {
            guard let home = homes[id] else { moved[id] = nil; continue }
            let at = moved[id] ?? home, target = pulled.contains(id) ? home + pull : home
            if pulled.contains(id) { stirred.remove(id) }
            let trembles = stirred.contains(id)
            // Tighter and looser than a lean, which makes it tremble rather than swing.
            let speed = (speeds[id, default: .zero] + (target - at) * (trembles ? 0.16 : 0.09)) * (trembles ? 0.9 : 0.74)
            if held == nil || trembles, speed.length < 0.05, (target - at).length < (trembles ? 0.15 : 0.5) {
                (moved[id], speeds[id]) = (nil, nil)
                stirred.remove(id)
            } else {
                var away = at + speed - home
                if trembles, away.length * scale > Self.tremble { away = away * (Self.tremble / (away.length * scale)) }
                (moved[id], speeds[id]) = (home + away, speed)
            }
        }
        if moved != self.moved { self.moved = moved }
        return trip != nil || held != nil || !moved.isEmpty
    }
}

/// Calls back sixty times a second for as long as there's something to do.
@MainActor
private final class FrameClock: NSObject {
    private let step: () -> Bool
    private var link: CADisplayLink?

    init(_ step: @escaping () -> Bool) { self.step = step }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        guard !step() else { return }
        link?.invalidate()
        link = nil
    }
}
