import CoreGraphics
import Forme
import Foundation
import Testing
@testable import Saccade

struct NoteGraphTests {
    private let ids = (0..<5).map { _ in UUID() }
    private func node(_ index: Int, _ kind: NoteGraph.Kind = .document) -> NoteGraph.Node { .init(id: ids[index], title: "Note \(index)", kind: kind) }

    @Test func thereIsOneLineBetweenTwoNotesHoweverOftenTheyAreLinked() {
        let graph = NoteGraph((0..<3).map { node($0) }, [
            .init(from: ids[0], to: ids[1], reason: .mention), .init(from: ids[1], to: ids[0], reason: .highlight), .init(from: ids[1], to: ids[0], reason: .mention),
            // To itself, and to something that's gone.
            .init(from: ids[2], to: ids[2], reason: .mention), .init(from: ids[2], to: UUID(), reason: .hand),
        ])
        #expect(graph.lines == [Ends(ids[0], ids[1])])
        #expect(graph.reasons(ids[1], ids[0]) == [.highlight, .mention] && graph.reasons(ids[0], ids[2]).isEmpty)
        #expect(graph.count(of: ids[0]) == 1 && graph.count(of: ids[2]) == 0)
    }

    @Test func stepsGoBothWaysAndRoundInCircles() {
        let graph = NoteGraph((0..<5).map { node($0) }, [(0, 1), (2, 1), (2, 3), (3, 0)].map { .init(from: ids[$0.0], to: ids[$0.1], reason: .mention) })
        #expect(graph.steps(from: ids[0]) == [ids[0]: 0, ids[1]: 1, ids[3]: 1, ids[2]: 2])
        #expect(graph.steps(from: ids[4]) == [ids[4]: 0] && graph.steps(from: UUID()).isEmpty)
        #expect(graph.linked(to: ids[2]) == [ids[1], ids[3]])
    }

    @Test func aGraphOfNothing() {
        #expect(NoteGraph().mostLinked == nil && NoteGraph()[nil] == nil && GraphLayout.places(for: NoteGraph()).isEmpty)
    }

    /// Many notes, some with a great many links and some with none.
    private func large(_ count: Int) -> NoteGraph {
        let ids = (0..<count).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
        let links = (1..<count).filter { $0 % 5 != 0 }.flatMap { i in [i / 7, (i * 31) % count].map { NoteGraph.Link(from: ids[i], to: ids[$0], reason: .mention) } }
        return NoteGraph(ids.enumerated().map { .init(id: $1, title: "Note \($0)", kind: .document) }, links)
    }

    private func closest(_ places: [UUID: CGPoint]) -> CGFloat {
        let points = Array(places.values)
        return points.indices.flatMap { i in points[(i + 1)...].map { (points[i] - $0).length } }.min() ?? .infinity
    }

    @Test(arguments: [2, 12, 150]) func notesAreApartAndAlwaysInTheSamePlace(_ count: Int) {
        let graph = large(count), places = GraphLayout.places(for: graph)
        #expect(places.count == count && places.values.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        #expect(closest(places) > GraphLayout.least * 0.8)
        #expect(places == GraphLayout.places(for: graph))
    }

    @Test func linkedNotesAreNearerThanOthers() {
        let graph = large(60), places = GraphLayout.places(for: graph)
        func average(_ pairs: [(UUID, UUID)]) -> CGFloat { pairs.map { (places[$0.0]! - places[$0.1]!).length }.reduce(0, +) / CGFloat(pairs.count) }
        let ids = graph.nodes.map(\.id)
        #expect(average(graph.lines.map { ($0.a, $0.b) }) < average(ids.indices.flatMap { i in ids[(i + 1)...].map { (ids[i], $0) } }))
    }

    @Test func aNewNoteLeavesTheRestWhereTheyAre() {
        let graph = large(40)
        var known = GraphLayout.places(for: graph)
        let new = graph.nodes[7].id
        known[new] = nil
        let places = GraphLayout.places(for: graph, keeping: known)
        #expect(places.filter { $0.key != new } == known)
        #expect(places.filter { $0.key != new }.values.allSatisfy { ($0 - places[new]!).length > GraphLayout.least * 0.5 })
    }

    @Test func aLargeLibraryIsQuick() {
        let graph = large(1500), start = ContinuousClock.now
        #expect(GraphLayout.places(for: graph).count == 1500)
        #expect(ContinuousClock.now - start < .seconds(30))
    }
}

@MainActor struct LibraryGraphTests {
    private func folder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory) }
    private func library(_ root: URL? = nil) -> Library { Library(localRoot: root ?? folder(), defaults: UserDefaults(suiteName: UUID().uuidString)!) }

    /// Saving happens in the background, so ask the disk until it agrees.
    private func settled(_ condition: () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Never reached the disk")
    }

    private func link(to address: String) -> Block {
        var block = Block(.paragraph, "")
        block.text = RichText([.init("See "), .init("this", link: address)])
        return block
    }

    @Test func linksComeFromWhatNotesSay() async throws {
        let library = library(), reading = UUID()
        library.databases.create("Reading", id: reading)
        let paper = try await library.createNotebook(), board = try await library.createWhiteboard()
        let index = try await library.createDocument(titled: "Index", [link(to: NoteLink(note: paper.id).address), link(to: NoteLink(note: board.id, page: UUID(), mark: UUID()).address)], in: nil)
        let plan = try await library.createDocument(titled: "Plan", [Block.database(reading, shown: Arrangement(.list))], in: nil)
        library.databases.change(reading, "Add") {
            let field = $0.addField("Notes", .note)
            $0.add([Field.name: .string("One"), field: .string(board.id.uuidString)])
        }
        let graph = library.graph
        #expect(Set(graph.nodes.map(\.kind)) == [.document, .notebook, .whiteboard, .database])
        #expect(graph.reasons(index.id, paper.id) == [.mention] && graph.reasons(board.id, index.id) == [.highlight])
        #expect(graph.reasons(plan.id, reading) == [.shown] && graph.reasons(reading, board.id) == [.field])
        #expect(graph.lines.count == 4)
        library.trash(paper.id)
        #expect(library.graph[paper.id] == nil && library.graph.lines.count == 3)
    }

    @Test func linksMadeByHandAreKept() async throws {
        let library = library(), a = try await library.createNotebook(), b = try await library.createWhiteboard()
        library.link(a.id, to: b.id)
        #expect(library.graph.reasons(b.id, a.id) == [.hand] && library.linking(to: b.id).map(\.id) == [a.id] && library.linking(to: a.id).isEmpty)
        try await settled { await library.disk.links(all: true).first?.isThere == true }

        let again = self.library(library.disk.root)
        #expect(!again.hasReadLinks)
        await again.reload()
        #expect(again.hasReadLinks && again.graph.reasons(a.id, b.id) == [.hand])
        // Named the other way round, it's still the same link.
        again.unlink(b.id, a.id)
        #expect(again.graph.lines.isEmpty && again.linking(to: b.id).isEmpty)
        try await settled { await again.disk.links(all: true).first?.isThere == false }
        #expect(await again.disk.links(all: true).count == 1)
        // The first hears of it.
        await library.reload()
        #expect(library.graph.lines.isEmpty)
    }

    @Test func deletingANoteForGoodTakesItsLinksWithIt() async throws {
        let library = library(), a = try await library.createNotebook(), b = try await library.createNotebook()
        library.link(a.id, to: b.id)
        await library.deleteForever(a.id)
        try await settled { await library.disk.links(all: true).first?.isThere == false }
    }

    @Test func devicesAgreeOnLinks() async throws {
        let here = LibraryDisk(root: folder()), there = LibraryDisk(root: folder()), a = UUID(), b = UUID(), c = UUID()
        let made = HandLink(from: a, to: b, modifiedAt: Date(timeIntervalSince1970: 1)), removed = HandLink(from: b, to: a, modifiedAt: Date(timeIntervalSince1970: 2), removed: true)
        try await here.save(made)
        try await there.save(removed)
        try await there.save(HandLink(from: b, to: c, modifiedAt: Date(timeIntervalSince1970: 1)))
        _ = try await here.absorb(there, included: [:])
        _ = try await there.absorb(here, included: [:])
        for disk in [here, there] { #expect(Set(await disk.links(all: true).filter(\.isThere).map(\.ends)) == [Ends(b, c)]) }
        // An older one doesn't undo it.
        #expect(try await here.save(made) == removed)
        #expect(HandLink.later(made, removed) == removed && HandLink.later(removed, made) == removed)
    }
}

@MainActor struct GraphModelTests {
    private func model(_ defaults: UserDefaults = UserDefaults(suiteName: UUID().uuidString)!, still: Bool = true) async throws -> (GraphModel, [Note]) {
        let library = Library(localRoot: .temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory), defaults: defaults)
        var notes = [try await library.createNotebook(), try await library.createNotebook(), try await library.createWhiteboard()]
        notes.append(try await library.createDocument(titled: "Alone", in: nil))
        library.link(notes[0].id, to: notes[1].id)
        library.link(notes[1].id, to: notes[2].id)
        let model = GraphModel(library: library, defaults: defaults)
        model.reducesMotion = { still }
        model.resize(CGSize(width: 800, height: 600))
        model.take(library.graph)
        await model.placed()
        return (model, notes)
    }

    @Test func itStartsAtTheMostLinkedWithEverythingInView() async throws {
        let (model, notes) = try await model()
        #expect(model.chosen == notes[1].id && !model.isPlacing)
        for note in notes {
            let at = model.onScreen(try #require(model.place(of: note.id)))
            #expect(CGRect(x: 0, y: 0, width: 800, height: 600).contains(at) && model.light(at: at) == note.id)
        }
        #expect(model.isLit(notes[0].id) && !model.isLit(notes[3].id))
        model.choose(notes[0].id)
        #expect(!model.isLit(notes[2].id))
        model.reach = .two
        #expect(model.isLit(notes[2].id) && !model.isLit(notes[3].id))
        model.reach = .all
        #expect(model.isLit(notes[3].id))
    }

    @Test func linkingAndTakingItBack() async throws {
        let (model, notes) = try await model(), library = model.library
        model.choose(notes[0].id)
        model.startLinking()
        model.choose(notes[0].id)
        #expect(model.isLinking, "a note can't be linked to itself")
        model.choose(notes[3].id)
        #expect(!model.isLinking && model.chosen == notes[0].id && model.notice?.canUndo == true)
        #expect(library.graph.reasons(notes[0].id, notes[3].id) == [.hand])
        model.undoNotice()
        #expect(library.graph.reasons(notes[0].id, notes[3].id).isEmpty && model.notice == nil)
        model.history.redo()
        model.take(library.graph)
        #expect(library.graph.reasons(notes[0].id, notes[3].id) == [.hand])
        // A second time does nothing but say so.
        model.link(notes[3].id, to: notes[0].id)
        #expect(model.notice?.canUndo == false)
        model.unlink(notes[3].id, notes[0].id)
        #expect(library.graph.reasons(notes[0].id, notes[3].id).isEmpty)
        model.undoNotice()
        #expect(library.graph.reasons(notes[0].id, notes[3].id) == [.hand])
    }

    @Test func aDraggedNoteStaysPutAndIsThereNextTime() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!, (model, notes) = try await model(defaults)
        let id = notes[1].id, before = try #require(model.homes[id]), start = model.onScreen(before)
        let others = model.homes.filter { $0.key != id }
        model.pickUp(id, at: start + CGPoint(x: 5, y: 5))
        model.drag(to: start + CGPoint(x: 65, y: 5))
        model.letGo()
        let after = try #require(model.homes[id])
        #expect((after - before - CGPoint(x: 60 / model.scale, y: 0)).length < 0.01)
        #expect(model.homes.filter { $0.key != id } == others && model.moved.isEmpty)
        let again = GraphModel(library: model.library, defaults: defaults)
        #expect(try (#require(again.homes[id]) - after).length < 0.01)
        model.history.undo()
        #expect(model.homes[id] == before)
    }

    @Test func linkedNotesLeanAndSpringBack() async throws {
        let (model, notes) = try await model(still: false), id = notes[1].id, start = model.onScreen(try #require(model.homes[id]))
        model.pickUp(id, at: start)
        model.drag(to: start + CGPoint(x: 100, y: 0))
        for _ in 0..<200 { _ = model.step() }
        let lean = try #require(model.place(of: notes[0].id)) - #require(model.homes[notes[0].id])
        #expect(abs(lean.x - 20 / model.scale) < 1 && abs(lean.y) < 1 && model.moved[notes[3].id] == nil)
        model.letGo()
        for _ in 0..<400 { _ = model.step() }
        #expect(model.moved.isEmpty && !model.step())
    }

    @Test func lightsNearThePointerTrembleAndComeToRest() async throws {
        let (model, notes) = try await model(still: false), id = notes[1].id, home = try #require(model.homes[id]), homes = model.homes
        let at = model.onScreen(home)
        var furthest: CGFloat = 0
        for index in 0..<40 {
            model.stir(at: at + CGPoint(x: index % 2 == 0 ? 8 : -8, y: 0), by: CGPoint(x: 12, y: 3))
            _ = model.step()
            furthest = max(furthest, (try #require(model.place(of: id)) - home).length * model.scale)
            #expect(model.restingPlace(of: id) == home)
        }
        #expect(furthest > 1 && furthest <= GraphModel.tremble + 0.01)
        for _ in 0..<120 { _ = model.step() }
        #expect(model.moved.isEmpty && !model.step() && model.homes == homes && !model.history.canUndo)
        // Nothing far from it, and nothing at all with Reduce Motion.
        model.stir(at: at + CGPoint(x: 0, y: 5000), by: CGPoint(x: 12, y: 0))
        #expect(model.moved.isEmpty)
        model.reducesMotion = { true }
        model.stir(at: at, by: CGPoint(x: 12, y: 0))
        #expect(model.moved.isEmpty)
    }

    @Test func coloursCanBeHidden() async throws {
        let (model, notes) = try await model()
        #expect(model.groups == [.kind(.document), .kind(.notebook), .kind(.whiteboard)])
        model.hidden = [.kind(.whiteboard)]
        #expect(!model.shown.contains { $0.id == notes[2].id })
        #expect(model.light(at: model.onScreen(try #require(model.place(of: notes[2].id)))) != notes[2].id)
        // Asking for it brings its colour back.
        model.show(notes[2].id)
        #expect(model.hidden.isEmpty && model.chosen == notes[2].id)
        model.colours = .folder
        #expect(model.groups == [.folder(nil)])
    }

    @Test func zoomingKeepsWhatsUnderTheFingers() async throws {
        let (model, notes) = try await model(), point = model.onScreen(try #require(model.place(of: notes[0].id)))
        model.zoom(by: 1.4, at: point)
        #expect((model.onScreen(try #require(model.place(of: notes[0].id))) - point).length < 0.01)
        for _ in 0..<40 { model.zoom(by: 1.5) }
        #expect(!model.canZoomIn)
        for _ in 0..<60 { model.zoom(by: 0.5) }
        #expect(!model.canZoomOut && model.scale > 0)
    }

    @Test func turningTheScreenFitsEverythingAgainUnlessItWasMoved() async throws {
        let (model, notes) = try await model()
        func isAllInView() throws -> Bool { try notes.allSatisfy { CGRect(origin: .zero, size: model.size).contains(model.onScreen(try #require(model.place(of: $0.id)))) } }
        model.resize(CGSize(width: 300, height: 700))
        #expect(try isAllInView())
        // Only as tall as what's under it leaves, which mustn't make it jump.
        let scale = model.scale
        model.resize(CGSize(width: 300, height: 640))
        #expect(model.scale == scale)
        model.pan(by: CGPoint(x: 40, y: 0))
        model.resize(CGSize(width: 800, height: 600))
        #expect(model.scale == scale)
    }

    @Test func arrowKeysGoToTheNextNote() async throws {
        let (model, notes) = try await model()
        var reached: Set<UUID> = []
        for way in [GraphModel.Direction.up, .down, .left, .right] {
            model.choose(notes[1].id)
            model.go(way)
            if let chosen = model.chosen, chosen != notes[1].id { reached.insert(chosen) }
        }
        #expect(!reached.isEmpty)
        // While linking they only point.
        model.choose(notes[1].id)
        model.startLinking()
        for way in [GraphModel.Direction.up, .down, .left, .right] { model.go(way) }
        #expect(model.chosen == notes[1].id && model.aim != nil && model.aim != notes[1].id)
    }
}
