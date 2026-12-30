import SwiftUI

/// The library's notes and what links them, as a picture or a list.
struct GraphScreen: View {
    let library: Library
    let browser: LibraryBrowser
    let actions: LibraryActions
    @Bindable var model: GraphModel
    @State private var width: CGFloat = 0
    @State private var showsOptions = false
    @State private var showsLinks = false
    @State private var picks = false
    @State private var query = ""
    @FocusState private var searches: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.sidebarIsBeside) private var sidebarIsBeside
    @Environment(\.libraryIsCovered) private var isCovered
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private var margin: CGFloat { sizeClass == .regular ? 32 : 20 }
    /// Room for the chosen note's links beside the graph.
    private var hasPanel: Bool { width >= 860 && !textSize.isAccessibilitySize }
    /// Room under it for how it's shown. Otherwise that's behind a button.
    private var hasFooter: Bool { hasPanel && width >= 1000 }

    /// Everything the graph is made from, or nil while that isn't known or can't be seen.
    private struct Known: Equatable { var graph: NoteGraph? }
    private var known: Known { Known(graph: library.hasReadLinks && !isCovered ? library.graph : nil) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                content
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if hasPanel, model.graph[model.chosen] != nil {
                Theme.hairline.frame(width: 1).ignoresSafeArea(edges: .vertical).accessibilityHidden(true)
                ScrollView { GraphDetails(model: model, open: open, pick: { picks = true }).padding(24) }
                    .frame(width: 320)
                    .background(Theme.card.ignoresSafeArea(edges: .vertical))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(Theme.paper)
        .onChange(of: known, initial: true) { _, known in if let graph = known.graph { model.take(graph) } }
        .navigationTitle("Graph")
        .kitHidesBar()
        .sheet(isPresented: $showsLinks) {
            KitSheet("Links", done: (title: "Done", isEnabled: true, action: { showsLinks = false })) {
                ScrollView { GraphDetails(model: model, open: open, pick: nil).padding(20) }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $picks) { picker }
    }

    private func open(_ node: NoteGraph.Node) {
        showsLinks = false
        if node.kind == .database { actions.go(to: .database(node.id)) } else if let note = library.active.first(where: { $0.id == node.id }) { actions.open(note) }
    }

    /// Finds a note by its name, which in a large library is quicker than looking for its light.
    @ViewBuilder private var picker: some View {
        if let chosen = model.chosen {
            NotePicker(library: library, title: "Link to a note") { $0.id != chosen } onPick: { note in
                model.stopLinking()
                model.link(chosen, to: note.id)
            } onCreate: { title in
                model.stopLinking()
                Task { await model.link(chosen, toNew: title) }
            }
        }
    }

    // MARK: Top

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            if sidebarIsBeside, !browser.showsSidebar { SidebarToggle(shows: false) { actions.app.toggleSidebar() } }
            KitHeader("Graph") {
                KitSegments("Show as", selection: $model.view, options: GraphModel.Layout.allCases) { $0.name }.fixedSize()
                if !hasFooter {
                    KitIconButton("What to show", "slider.horizontal.3") { showsOptions = true }
                        .popover(isPresented: $showsOptions) { options }
                }
                more
            }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 12)
    }

    private var more: some View {
        KitMenu {
            ActionButton(.undo)
            ActionButton(.redo)
            Divider()
            Button("Tidy up", kit: "sparkles") { model.tidy() }
            Divider()
            ActionButton(.palette, "Commands")
            ActionButton(.settings)
        } label: { KitIconFace(icon: "ellipsis") }
            .buttonStyle(KitBareStyle(radius: 12))
            .accessibilityLabel("More")
    }

    private var options: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.view == .graph { labelled("Steps away from the chosen note") { reach } }
                labelled("Colours show") { colours }
                VStack(alignment: .leading, spacing: 0) { legend }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 300, maxWidth: sizeClass == .compact ? .infinity : 360)
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.card)
        .presentationBackground(Theme.card)
        .presentationDetents([.medium, .large])
    }

    private func labelled(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).kitText(.label)
            content()
        }
    }

    // MARK: Middle

    @ViewBuilder private var content: some View {
        if model.graph.nodes.isEmpty {
            Group {
                if library.hasReadLinks {
                    KitEmpty("Nothing to link yet", icon: Place.graph.symbol, text: "Notes and databases appear here as soon as you make them, with a line between any that are linked.") {
                        KitMenu("New", icon: "plus") { NewButtons() }.buttonStyle(.kit(.main))
                    }
                } else {
                    busy("Reading your notes’ links")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack(alignment: .top) {
                if model.view == .graph { picture } else { list }
                if let notice = model.notice {
                    KitNotice(notice.text, icon: notice.icon, undo: notice.canUndo ? { model.undoNotice() } : nil)
                        .frame(maxWidth: 420)
                        .id(notice.id)
                        .padding(.horizontal, 12)
                        .transition(reducesMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(.kitOpen, value: model.notice)
            if !hasPanel { card }
            if hasFooter { footer }
        }
    }

    private func busy(_ words: String) -> some View {
        HStack(spacing: 12) {
            KitBusy().foregroundStyle(Theme.ink)
            Text(words).kitText(.body)
        }
    }

    private var picture: some View {
        GraphCanvas(model: model, onOpen: open)
            .overlay(alignment: .bottomTrailing) { zoom.padding(12) }
            .overlay { if model.isPlacing, model.homes.isEmpty { busy("Finding a place for each note") } }
    }

    /// For anyone who can't pinch.
    private var zoom: some View {
        VStack(spacing: 0) {
            KitIconButton("Zoom in", "plus", shortcut: "⌘+") { model.zoom(by: 1.25) }.disabled(!model.canZoomIn)
            KitIconButton("Zoom out", "minus", shortcut: "⌘−") { model.zoom(by: 0.8) }.disabled(!model.canZoomOut)
            KitIconButton("Show everything", "arrow.up.left.and.down.right.magnifyingglass", shortcut: "⌘0") { model.showAll() }
        }
        .padding(4)
        .floatingBar()
    }

    // MARK: List

    private var rows: [NoteGraph.Node] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? model.shown : model.shown.filter { $0.title.localizedStandardContains(typed) }
    }

    private var list: some View {
        let rows = rows
        return VStack(spacing: 0) {
            KitSearchField("Search these notes", text: $query, focused: $searches)
                .autocorrectionDisabled()
                .padding(.horizontal, margin)
                .padding(.vertical, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { node in
                        Theme.hairline.frame(height: 1).accessibilityHidden(true)
                        row(node)
                    }
                }
                .padding(.horizontal, margin)
                .padding(.bottom, 20)
                if rows.isEmpty { KitEmpty("No notes to show", icon: "magnifyingglass", text: "Try another word, or turn on more colours.").padding(.top, 40) }
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func row(_ node: NoteGraph.Node) -> some View {
        let isChosen = node.id == model.chosen, linked = model.graph.linked(to: node.id).compactMap { model.graph[$0]?.title }
        let isWide = width >= 700 && !textSize.isAccessibilitySize
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return Button { model.choose(node.id) } label: {
            HStack(spacing: 14) {
                GraphDot(color: model.color(of: model.group(of: node)), kind: node.kind)
                layout {
                    Text(node.title).font(.kit(.body, weight: isChosen ? .semibold : .medium)).foregroundStyle(Theme.ink).lineLimit(2)
                        .frame(width: isWide ? 230 : nil, alignment: .leading)
                    Text(linked.isEmpty ? "No links yet" : "Links to \(linked.joined(separator: ", "))").kitText(.description, color: Theme.inkTwo).lineLimit(isWide ? 1 : 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .background(isChosen ? Theme.selected : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityHint(model.isLinking && !isChosen ? "Links to it" : "")
        .accessibilityAction(named: "Open") { open(node) }
    }

    // MARK: Bottom

    /// The chosen note, where there's no room for it at the side.
    @ViewBuilder private var card: some View {
        if let node = model.graph[model.chosen] {
            VStack(alignment: .leading, spacing: 12) {
                GraphHeading(model: model, node: node)
                GraphButtons(model: model, node: node, open: open, pick: { picks = true })
                if !model.isLinking, model.graph.count(of: node.id) > 0 {
                    Button("See \(GraphModel.links(model.graph.count(of: node.id)))", kit: "link") { showsLinks = true }.buttonStyle(.kit(.quiet)).padding(.leading, -18)
                }
            }
            .padding(.horizontal, margin)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .overlay(alignment: .top) { Theme.hairline.frame(height: 1).accessibilityHidden(true) }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowRow(spacing: 24) {
                HStack(spacing: 12) {
                    Text("Colours show").kitText(.description, color: Theme.inkTwo)
                    colours.fixedSize()
                }
                if model.view == .graph {
                    HStack(spacing: 12) {
                        Text("Steps away").kitText(.description, color: Theme.inkTwo)
                        reach.fixedSize()
                    }
                }
            }
            // As many folders as there are can be in here.
            ScrollView { FlowRow(spacing: 2) { legend }.padding(.leading, -10).frame(maxWidth: .infinity, alignment: .leading) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 92)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, margin)
        .padding(.vertical, 12)
    }

    private var colours: some View { KitSegments("Colours show", selection: $model.colours, options: GraphModel.Colours.allCases) { $0.name } }
    private var reach: some View { KitSegments("Steps away", selection: $model.reach, options: GraphModel.Reach.allCases) { $0.name } }

    /// What each colour means. Pressing one hides what has it.
    private var legend: some View {
        ForEach(model.groups, id: \.self) { group in
            let isOn = !model.hidden.contains(group), name = model.name(of: group)
            Button { model.hidden.formSymmetricDifference([group]) } label: {
                HStack(spacing: 8) {
                    GraphDot(color: model.color(of: group), kind: group.kind, isOn: isOn)
                    Text(name).font(.kit(.description, weight: .medium)).strikethrough(!isOn).foregroundStyle(isOn ? Theme.ink : Theme.inkThree).lineLimit(1)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            .accessibilityLabel(name)
            .accessibilityValue(isOn ? "Shown" : "Hidden")
            .accessibilityAddTraits(.isToggle)
        }
    }
}

private extension GraphModel.Group {
    var kind: NoteGraph.Kind? { if case .kind(let kind) = self { kind } else { nil } }
}

// MARK: - The chosen note

private struct GraphHeading: View {
    let model: GraphModel
    let node: NoteGraph.Node

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(node.title).kitText(.panel).lineLimit(3).accessibilityAddTraits(.isHeader)
            Text(model.detail(of: node)).kitText(.body, color: Theme.inkTwo)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GraphButtons: View {
    let model: GraphModel
    let node: NoteGraph.Node
    let open: (NoteGraph.Node) -> Void
    /// Offers to find the other note by name.
    let pick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.isLinking {
                Text("Now choose the note to link to.")
                    .font(.kit(.body, weight: .medium)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.well, in: .rect(cornerRadius: 12))
                    // It comes by itself, so VoiceOver has to be told.
                    .onAppear { AccessibilityNotification.Announcement("Now choose the note to link to").post() }
                FlowRow(spacing: 10) {
                    Button("Find by name", kit: "magnifyingglass", action: pick).buttonStyle(.kit(.plain))
                    Button("Cancel") { model.stopLinking() }.buttonStyle(.kit(.quiet))
                }
            } else {
                FlowRow(spacing: 10) {
                    Button("Open") { open(node) }.buttonStyle(.kit(.main))
                    Button("Link to a note", kit: "link") { model.startLinking() }.buttonStyle(.kit(.plain))
                }
            }
        }
    }
}

/// The chosen note, what can be done with it, and everything it's linked to and why.
private struct GraphDetails: View {
    let model: GraphModel
    let open: (NoteGraph.Node) -> Void
    /// Nil where only the links are wanted.
    let pick: (() -> Void)?

    var body: some View {
        if let node = model.graph[model.chosen] {
            let linked = model.graph.linked(to: node.id).compactMap { model.graph[$0] }
            VStack(alignment: .leading, spacing: 20) {
                GraphHeading(model: model, node: node)
                if let pick { GraphButtons(model: model, node: node, open: open, pick: pick) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(GraphModel.links(linked.count)).kitText(.section).accessibilityAddTraits(.isHeader).padding(.bottom, 10)
                    ForEach(linked) { row($0, from: node) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ other: NoteGraph.Node, from node: NoteGraph.Node) -> some View {
        let reasons = model.graph.reasons(node.id, other.id)
        return VStack(spacing: 0) {
            Theme.hairline.frame(height: 1).accessibilityHidden(true)
            HStack(spacing: 4) {
                Button { model.show(other.id) } label: {
                    HStack(spacing: 12) {
                        GraphDot(color: model.color(of: model.group(of: other)), kind: other.kind)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(other.title).font(.kit(.body, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(2)
                            Text(reasons.map(\.label).joined(separator: ", ")).kitText(.detail, color: Theme.inkThree)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 10))
                .accessibilityHint("Shows its links")
                if reasons.contains(.hand) { KitIconButton("Remove link to \(other.title)", "xmark") { model.unlink(node.id, other.id) } }
            }
        }
    }
}
