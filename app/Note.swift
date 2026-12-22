// The note itself: three states (hidden / default / expanded) in three looks.

import AppKit
import SwiftUI

enum NoteState { case hidden, compact, expanded }
enum FocusTarget: Equatable { case task(UUID), add }
enum NoteTab: String { case todo, notes }

enum NoteStyle: String, CaseIterable, Identifiable {
    case brass, wax, torn
    var id: String { rawValue }
    var name: String { switch self { case .brass: "Brass clip"; case .wax: "Wax seal"; case .torn: "Torn paper" } }
}

/// Torn paper writes in Shantell Sans, set as on the website: regular, 16pt, with a 1.42 line height.
/// The bundled font files carry that line height, so boxes and strike-throughs line up by themselves.
enum TornFont {
    static let size: CGFloat = 16

    static func faces(size: CGFloat) -> NoteFaces {
        func f(_ name: String) -> NSFont { NSFont(name: name, size: size) ?? .systemFont(ofSize: size * 0.8) }
        return NoteFaces(regular: f("ShantellSans-Regular"), bold: f("ShantellSans-Bold"),
                         italic: f("ShantellSans-Italic"), boldItalic: f("ShantellSans-BoldItalic"), boldOutline: 0)
    }
}

struct Theme {
    let ink, done, strike: NSColor
    let tick: Color
    let font, italic: NSFont
    let roundBox: Bool
    let pad: EdgeInsets
    let width: CGFloat
    let overhang: CGFloat          // how far the fastener sticks out above the paper

    var inkColor: Color { Color(nsColor: ink) }
    var doneColor: Color { Color(nsColor: done) }

    static func of(_ s: NoteStyle) -> Theme {
        switch s {
        case .brass:
            Theme(ink: NSColor(hex: 0x2a251e), done: NSColor(hex: 0x9b9183), strike: NSColor(hex: 0x3a2f22), tick: Color(hex: 0x2a251e),
                  font: font("CormorantGaramond-SemiBold", 22), italic: font("CormorantGaramond-MediumItalic", 18), roundBox: false,
                  pad: EdgeInsets(top: 46, leading: 36, bottom: 22, trailing: 30), width: 300, overhang: 30)
        case .wax:
            Theme(ink: NSColor(hex: 0x323a2c), done: NSColor(hex: 0x9aa290), strike: NSColor(hex: 0x5b6a4b), tick: Color(hex: 0x5b6a4b),
                  font: font("EBGaramond-Regular", 21), italic: font("EBGaramond-Italic", 17), roundBox: true,
                  pad: EdgeInsets(top: 56, leading: 38, bottom: 28, trailing: 30), width: 300, overhang: 40)
        case .torn:
            Theme(ink: NSColor(hex: 0x2d2d2b), done: NSColor(hex: 0x9a968e), strike: NSColor(hex: 0x55534f), tick: Color(hex: 0x3c3b38),
                  font: TornFont.faces(size: TornFont.size).regular,
                  italic: TornFont.faces(size: (TornFont.size * 0.9).rounded()).italic, roundBox: false,
                  pad: EdgeInsets(top: 44, leading: 40, bottom: 42, trailing: 52), width: 332, overhang: 20)
        }
    }
    private static func font(_ name: String, _ size: CGFloat) -> NSFont { NSFont(name: name, size: size) ?? .systemFont(ofSize: size * 0.8) }
}

extension NSColor {
    convenience init(hex: UInt32) { self.init(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1) }
}

enum Motion {
    static let ui = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.2)        // strong ease-out
    static let drawer = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)    // opening
    static let morph = Animation.timingCurve(0.77, 0, 0.175, 1, duration: 0.24)   // on-screen movement
    static let tick = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.22)
}

struct NoteView: View {
    @ObservedObject var store: Store
    var forceHover = false                 // used only by the debug snapshot build
    @State private var hovering = false
    @State private var fastenerHover = false
    @State private var editing = false
    @State private var pickerOpen = false
    private var hoveredRow: UUID? { store.pointerRow }   // the task under the mouse; see Store.updatePointerRow
    @StateObject private var formatControl = FormatController()
    @State private var draft = NotepadDoc()
    @State private var rowFrames: [UUID: CGRect] = [:]      // each row's rect in the list, measured while nothing is dragged
    @State private var drag: (id: UUID, dy: CGFloat)? = nil
    // Long lists scroll inside the note instead of running off the bottom (see todoList)
    @State private var listViewportHeight: CGFloat = 0
    @State private var sheetHeight: CGFloat = 0
    @State private var scrollTarget: UUID? = nil
    @State private var notepadHeight: CGFloat = 0
    @State private var moreAbove = false                     // scrolled down: fade the top edge
    @State private var moreBelow = false                     // more tasks below: fade the bottom edge
    @State private var pageTabsHeight: CGFloat = 0
    @State private var listScroll = ScrollMetrics()
    @State private var notesScroll = ScrollMetrics()
    @State private var renaming: Int? = nil                  // the note whose name is being typed
    @State private var renameText = ""
    @FocusState private var renameFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var theme: Theme { Theme.of(store.style) }
    private var controlsVisible: Bool { hovering || forceHover || editing || pickerOpen }

    var body: some View {
        ZStack(alignment: .top) {
            if store.state == .hidden {
                token
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
            } else {
                sheet
                    .transition(reduceMotion ? .opacity : .modifier(active: Reveal(progress: 0), identity: Reveal(progress: 1)))
            }
        }
        .id(store.style)
        .onChange(of: store.state) { fastenerHover = false }
        .transition(.modifier(active: BlurFade(on: true), identity: BlurFade(on: false)))
        .padding(.top, 52).padding(.horizontal, 24).padding(.bottom, 40)
    }

    // MARK: Hidden: just the fastener, about 1.5× the size of the old bubble

    private var token: some View {
        Group {
            switch store.style {
            case .brass:
                ZStack(alignment: .top) {
                    Deckle(amp: 1.6, seed: 3).fill(Ink.paper)
                        .overlay(Image(nsImage: Grain.image).resizable(resizingMode: .tile).clipShape(Deckle(amp: 1.6, seed: 3)))
                        .frame(width: 88, height: 40).padding(.top, 24)
                        .shadow(color: Color(hex: 0x46340f).opacity(0.2), radius: 5, y: 5)
                    BrassClip().frame(width: 84)
                }
            case .wax:
                WaxSeal().frame(width: 84, height: 84)
                    .shadow(color: Color(hex: 0x28321e).opacity(0.35), radius: 3, y: 4)
            case .torn:
                ZStack(alignment: .topLeading) {
                    TornPaper().frame(width: 84, height: 62).padding(.top, 16)
                    Paperclip().frame(width: 18, height: 60).offset(x: 52, y: 0)
                    StarSticker(size: 32, rotation: -12).offset(x: -12, y: 48)
                }
                .frame(width: 84, height: 84, alignment: .topLeading)
            }
        }
        .scaleEffect(fastenerHover ? 1.04 : 1)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Motion.ui) { fastenerHover = h } }
        .pointerStyle(.link)
        .onTapGesture { withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.drawer) { store.state = store.openState } }
        .simultaneousGesture(MoveNote(store: store).gesture)    // drag the folded clip anywhere; a click opens it
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { store.tokenRect = $0 }
        .help("Show note")
        .contextMenu {
            Button("Show Note") { withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.drawer) { store.state = store.openState } }
            Divider()
            Button("Quit Sticky Note") { NSApp.terminate(nil) }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Show note")
    }

    // MARK: Default + expanded

    private var sheet: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                card
                    .id(store.page)
                    .transition(.asymmetric(insertion: .identity,
                                            removal: .modifier(active: TearOff(on: true), identity: TearOff(on: false))))
                fastener
            }
            .overlay(alignment: .topLeading) { styleButton }
            .overlay(alignment: .topTrailing) { restartButton }
            .overlay(alignment: .topLeading) { if pickerOpen { picker } }
            undoBar
        }
        .frame(width: theme.width)
        .onHover { h in withAnimation(Motion.ui) { hovering = h } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { store.sheetRect = $0; sheetHeight = $0.height }
        .contextMenu {
            Button("Copy All Tasks") { store.copyAll() }.disabled(store.tasks.isEmpty)
            Button("Paste as Tasks") { withAnimation(Motion.drawer) { store.pasteAsTasks() } }
            Divider()
            Button("Start Fresh") { withAnimation(Motion.ui) { store.restart() } }.disabled(store.tasks.isEmpty)
            Button("Hide Note") { hide() }
            Divider()
            Button("Quit Sticky Note") { NSApp.terminate(nil) }
        }
    }

    /// Clicking the clip / seal / paperclip folds the note back to its hidden state.
    private var fastener: some View {
        Group {
            switch store.style {
            case .brass: BrassClip().frame(width: 112).alignmentGuide(.top) { $0[.top] + 30 }
            case .wax: WaxSeal().frame(width: 76, height: 76).shadow(color: Color(hex: 0x28321e).opacity(0.35), radius: 3, y: 4)
                    .alignmentGuide(.top) { $0[.top] + 40 }
            case .torn: Paperclip().frame(width: 26, height: 87).alignmentGuide(.top) { $0[.top] + 20 }
            }
        }
        .offset(y: fastenerHover ? -3 : 0)
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Motion.ui) { fastenerHover = h } }
        .pointerStyle(.link)
        .onTapGesture { hide() }
        .simultaneousGesture(MoveNote(store: store).gesture, including: drag == nil ? .all : .subviews)   // drag the note by its clip; a plain click still folds it
        .help("Hide note")
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Hide note")
        // Push the torn paperclip right *after* the tap area is set, so only the clip folds the note,
        // not a strip across the top of the card where the first tasks are typed.
        .frame(maxWidth: store.style == .torn ? .infinity : nil, alignment: .trailing)
        .padding(.trailing, store.style == .torn ? 20 : 0)
    }

    private func hide() {
        pickerOpen = false
        NSApp.keyWindow?.makeFirstResponder(nil)
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : Motion.ui) { store.state = .hidden }
    }

    private var shownTasks: ArraySlice<TodoItem> { store.state == .expanded ? store.tasks[...] : store.tasks.prefix(2) }
    private var hiddenCount: Int { max(0, store.tasks.count - 2) }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            // At the top, so it stays put however long the list or the note grows.
            // The offset centers it on the paper rather than on the (lopsided) text column.
            tabBar
                .frame(maxWidth: .infinity)
                .offset(x: (theme.pad.trailing - theme.pad.leading) / 2)
                .padding(.bottom, 14)
            if store.tab == .notes { notepad } else { todoList }
        }
        .coordinateSpace(name: "card")
        .padding(theme.pad)
        .frame(width: theme.width, alignment: .leading)
        .background(paper.gesture(MoveNote(store: store).gesture, isEnabled: drag == nil))   // the note stays put while a task is dragged
        .overlay { decorations }
    }

    /// The tasks scroll once they're taller than the room left in the note (the note never grows past
    /// its window or the screen); the tab bar above and "Add a task" / "Show less" below stay put.
    private var listRoom: CGFloat {
        let chrome = max(0, sheetHeight - listViewportHeight)      // everything in the note except the list
        return max(80, store.maxSheetHeight - chrome)
    }

    /// The list's full height, added up from its rows. Nil while rows at the end haven't been laid out,
    /// which (the list being lazy) means it runs past the room anyway. Measuring the lazy list
    /// itself would make it lay out every row, which is what made long lists lag.
    private var listHeight: CGFloat? {
        let heights = shownTasks.map { rowFrames[$0.id]?.height }
        let known = heights.compactMap { $0 }, missing = heights.count - known.count
        if missing == 0 { return known.reduce(0, +) }
        // A task just added hasn't been measured yet. Guess it from the others rather than give up:
        // giving up let the note stretch to full height for a moment and spring back, a visible bounce.
        // If the last row is measured, the gap is new tasks at the top, however many were pasted.
        if !known.isEmpty && (missing <= 3 || heights.last! != nil) { return known.reduce(0, +) * CGFloat(heights.count) / CGFloat(known.count) }
        return nil
    }

    private var listViewport: CGFloat { listHeight.map { min($0, listRoom) } ?? listRoom }

    @ViewBuilder private var todoList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {   // only the rows on screen are built and laid out
                    let plan = dragPlan
                    ForEach(Array(shownTasks.enumerated()), id: \.element.id) { i, item in
                        // Rebuilt only when this row's own inputs change, so typing in one task
                        // doesn't re-measure every other task in a long list
                        Keyed(key: RowKey(item: item, style: store.style, hovered: hoveredRow == item.id,
                                          dragging: drag?.id == item.id,
                                          focus: store.focusTarget == .task(item.id)),
                              content: row(item, index: i))
                            .equatable()
                            // While dragging, the others slide aside to show where the task will land
                            .offset(y: makeRoom(i, plan))
                            .animation(.easeOut(duration: 0.18), value: makeRoom(i, plan))
                            // The drag moves the finished row as a picture, outside Keyed, so the row
                            // itself doesn't redraw on every step of the drag
                            .offset(y: drag?.id == item.id ? drag!.dy : 0)
                            .scaleEffect(drag?.id == item.id ? 1.02 : 1)
                            .shadow(color: .black.opacity(drag?.id == item.id ? 0.18 : 0), radius: 6, y: 3)
                            .zIndex(drag?.id == item.id ? 1 : 0)
                            .id(item.id)
                            .transition(i < 2 ? .asymmetric(insertion: reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)),
                                                         removal: .opacity.animation(.easeOut(duration: 0.12))) : .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: -6)).animation(Motion.ui.delay(0.06 + Double(i - 2) * 0.04)),
                                removal: .opacity.animation(.easeOut(duration: 0.12))))
                    }
                }
                .padding(.leading, 28)               // room for the drag dots, which sit left of the rows
                .padding(.trailing, 16)              // and for the scroller, so it isn't over the ×
                .coordinateSpace(name: "list")       // row frames here don't change as the list scrolls
            }
            .scrollIndicators(.never)
            .scrollDisabled(listHeight.map { $0 <= listRoom + 0.5 } ?? false)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 1 } action: { _, v in moreAbove = v }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.containerSize.height < $0.contentSize.height - 1 } action: { _, v in moreBelow = v }
            .onScrollGeometryChange(for: ScrollMetrics.self) { ScrollMetrics(offset: $0.contentOffset.y, visible: $0.containerSize.height, total: $0.contentSize.height) } action: { _, m in listScroll = m }
            .mask {                                  // soft edges where tasks continue, instead of a hard cut
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: moreAbove ? 18 : 0)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: moreBelow ? 28 : 0)
                }
            }
            .padding(.leading, -28)               // after the fade, so the fade covers the drag dots' strip too
            // The scroller (even hidden) still takes the mouse along the right edge. Widen the list into
            // the paper's margin so that edge is past the ×; otherwise the × vanished as you reached it.
            .padding(.trailing, -16)
            .overlay(alignment: .trailing) { ThinScrollBar(metrics: listScroll, ink: theme.inkColor).offset(x: 10) }   // out in the margin, clear of the ×
            .frame(height: shownTasks.isEmpty ? 0 : listViewport)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listViewportHeight = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { store.listRect = $0.insetBy(dx: -14, dy: 0).offsetBy(dx: -14, dy: 0) }
            .onChange(of: store.focusTarget) { _, target in       // keep the task being typed in on screen
                if case .task(let id) = target { withAnimation(Motion.ui) { proxy.scrollTo(id) } }
            }
            .onChange(of: scrollTarget) { _, id in                // and a task just added from "Add a task"
                guard let id else { return }
                withAnimation(Motion.ui) { proxy.scrollTo(id) }
                scrollTarget = nil
            }
        }
        addRow                                   // always the line right after the visible tasks
        if hiddenCount > 0 { moreButton }
    }

    private var notepad: some View {
        // Grows into the room left in the note (as the task list does), then scrolls
        NotepadText(doc: $store.notepad, faces: NoteFaces.of(store.style, size: store.style == .torn ? TornFont.size : (theme.font.pointSize * 0.9).rounded()),
                    ink: theme.ink, placeholderInk: theme.done, controller: formatControl,
                    maxHeight: max(120, store.maxSheetHeight - max(0, sheetHeight - notepadHeight)),
                    onFocusChange: { editing = $0 }, onScroll: { notesScroll = $0 })
            .overlay(alignment: .trailing) { ThinScrollBar(metrics: notesScroll, ink: theme.inkColor).offset(x: min(12, theme.pad.trailing / 2)) }
            .id(store.pages[min(store.currentPage, store.pages.count - 1)].id)   // each note gets its own text view and undo
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notepadHeight = $0 }
            .padding(.vertical, 3)
            .frame(minHeight: pageTabsHeight, alignment: .top)    // tall enough for the note tabs beside it
            .overlay(alignment: .topLeading) {
                pageTabs
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageTabsHeight = $0 }
                    .offset(x: -theme.pad.leading + (theme.pad.leading - PageTab.thickness) / 2)
            }
            .overlay(alignment: .topLeading) { if renaming != nil { renameField } }
    }

    // MARK: Note tabs: up to five notes, as tabs standing up in the left margin

    private var pageTabs: some View {
        VStack(spacing: 6.5) {
            ForEach(Array(store.pages.enumerated()), id: \.element.id) { i, page in
                PageTab(title: page.title, selected: i == store.currentPage, theme: theme)
                    .onTapGesture { openPage(i) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { startRename(i) })
                    .help(page.title)
                    .contextMenu {
                        Button("Rename…") { startRename(i) }
                        Button("Delete Note") { deletePage(i) }.disabled(store.pages.count < 2)
                    }
                    .accessibilityLabel(page.title)
                    .accessibilityAddTraits(i == store.currentPage ? [.isButton, .isSelected] : .isButton)
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
            if store.pages.count < Store.maxPages {
                Button {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    withAnimation(Motion.ui) { store.addPage() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        .frame(width: PageTab.thickness, height: PageTab.thickness)
                        .background(Circle().fill(theme.inkColor.opacity(0.07)))
                        .foregroundStyle(theme.inkColor.opacity(0.55))
                        .contentShape(Circle())
                }
                .buttonStyle(PressScale())
                .help("New note")
                .accessibilityLabel("New note")
            }
        }
    }

    private func openPage(_ i: Int) {
        guard i != store.currentPage else { return }
        renaming = nil
        NSApp.keyWindow?.makeFirstResponder(nil)
        withAnimation(Motion.ui) { store.selectPage(i) }
        DispatchQueue.main.async { formatControl.refresh() }
    }

    private func startRename(_ i: Int) {
        guard store.pages.indices.contains(i) else { return }
        openPage(i)
        renameText = store.pages[i].title
        renaming = i
        DispatchQueue.main.async { renameFocus = true }
    }

    private func finishRename(save: Bool) {
        guard let i = renaming else { return }
        renaming = nil
        if save { store.renamePage(i, to: renameText) }
    }

    private func deletePage(_ i: Int) {
        renaming = nil
        NSApp.keyWindow?.makeFirstResponder(nil)
        withAnimation(Motion.ui) { store.deletePage(i) }
    }

    /// Typing a note's name: a small field over the top of the page. Return saves, Esc cancels.
    private var renameField: some View {
        TextField("Name this note", text: $renameText)
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color(hex: 0x2a251e))
            .focused($renameFocus)
            .onSubmit { finishRename(save: true) }
            .onExitCommand { finishRename(save: false) }
            .onChange(of: renameFocus) { _, on in if !on { finishRename(save: true) } }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .frame(width: 160)
            .background(Capsule().fill(Ink.paper).shadow(color: Color(hex: 0x46340f).opacity(0.22), radius: 5, y: 2))
            .overlay(Capsule().strokeBorder(theme.inkColor.opacity(0.15), lineWidth: 1))
    }

    // MARK: Tab bar: to-do or notes, plus bold / italic while writing notes

    private var tabBar: some View {
        HStack(spacing: 2) {
            tabButton(.todo, icon: "checklist", title: "To-do")
            tabButton(.notes, icon: "note.text", title: "Notes")
            // B formats the notepad, or on the to-do page the task you last clicked into. Dimmed until it
            // has something to act on. Italic (⌘I) and bullets ("- " or ⇧⌘7) are keyboard only.
            Rectangle().fill(theme.inkColor.opacity(0.15)).frame(width: 1, height: 14).padding(.horizontal, 4)
            formatButton(Text("B").bold(), on: formatControl.bold, help: "Bold (⌘B)") { formatControl.toggle(.noteBold) }
                .opacity(formatControl.hasTarget ? 1 : 0.35)
                .allowsHitTesting(formatControl.hasTarget)
        }
        .padding(3)
        .background(Capsule().fill(Ink.paper.opacity(0.2)))           // see-through: the paper shows under it
        .overlay(Capsule(style: .circular).strokeBorder(theme.inkColor.opacity(0.1), lineWidth: 1))   // .continuous drew stray ticks at the ends
    }

    private func tabButton(_ tab: NoteTab, icon: String, title: String) -> some View {
        let selected = store.tab == tab
        return Button {
            guard !selected else { return }
            NSApp.keyWindow?.makeFirstResponder(nil)
            withAnimation(Motion.ui) { store.tab = tab }
            DispatchQueue.main.async { formatControl.refresh() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(theme.inkColor.opacity(selected ? 0.12 : 0)))
            .foregroundStyle(theme.inkColor.opacity(selected ? 1 : 0.55))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func formatButton(_ label: Text, on: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label.font(.system(size: 12, design: .serif))
                .frame(width: 24, height: 22)
                .background(Capsule().fill(theme.inkColor.opacity(on ? 0.12 : 0)))
                .foregroundStyle(theme.inkColor.opacity(on ? 1 : 0.6))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScale())
        .help(help)
        .accessibilityLabel(help)
    }

    @ViewBuilder private var paper: some View {
        switch store.style {
        case .brass: BrassPaper()
        case .wax: WaxPaper()
        case .torn: TornPaper()
        }
    }

    @ViewBuilder private var decorations: some View {
        if store.style == .torn {
            ZStack {
                StarSticker(size: 44, rotation: -10).position(x: 0, y: -4)
                StarSticker(size: 34, rotation: 14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).offset(x: 16, y: 12)
                StarSticker(size: 26, rotation: -8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).offset(x: -22, y: 24)
            }
            .allowsHitTesting(false)
        }
    }

    // "5 more" opens everything; "Show less" goes back to the first two.
    private var moreButton: some View {
        Button {
            let opening = store.state != .expanded
            if !opening { NSApp.keyWindow?.makeFirstResponder(nil) }
            store.showAll = opening              // remembered: the note opens this way from now on
            withAnimation(opening ? Motion.drawer : Motion.ui) { store.state = opening ? .expanded : .compact }
        } label: {
            HStack(spacing: 6) {
                Text(store.state == .expanded ? "Show less" : "\(hiddenCount) more")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(store.state == .expanded ? 180 : 0))
            }
            .font(Font(theme.italic))
            .padding(.vertical, 4).padding(.trailing, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(MoreButtonStyle(theme: theme))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 4)
    }

    // MARK: Rows

    private func row(_ item: TodoItem, index: Int) -> some View {
        let content = Binding(get: { store.tasks.first(where: { $0.id == item.id })?.content ?? NotepadDoc() },
                              set: { new in
                                  guard let i = store.tasks.firstIndex(where: { $0.id == item.id }) else { return }
                                  store.tasks[i].text = new.text
                                  store.tasks[i].runs = new.runs.isEmpty ? nil : new.runs
                              })
        return HStack(alignment: .top, spacing: 12) {
            Button { withAnimation(Motion.ui) { store.toggleDone(item.id) } } label: {
                CheckBox(done: item.done, theme: theme)
            }
            .buttonStyle(PressScale())
            .padding(.top, theme.font.firstLineXMid - 7.5)
            .accessibilityLabel(item.done ? "Mark as not done" : "Mark as done")
            TaskText(content: content, done: item.done, faces: taskFaces, controller: formatControl,
                     ink: theme.ink, doneInk: theme.done, strike: theme.strike,
                     focusRequested: store.focusTarget == .task(item.id),
                     onReturn: { returnPressed(after: item.id) },
                     onPasteLines: { lines in pasted(lines, into: item.id) },
                     onDeleteWhenEmpty: { remove(item.id) },
                     onFocusChange: { editing = $0 },
                     onFocused: { store.focusTarget = nil })
            Button { remove(item.id, focusPrevious: false) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    .frame(width: 15, height: 15).contentShape(Rectangle())
            }
            .buttonStyle(PressScale())
            .pointerStyle(.default)                       // a plain arrow: click, not drag
            .foregroundStyle(theme.inkColor.opacity(0.45))
            .padding(.top, theme.font.firstLineXMid - 7.5)
            .opacity(hoveredRow == item.id ? 1 : 0)       // shows on hover so the page stays clean
            .accessibilityLabel("Delete task")
        }
        .padding(.vertical, 3)
        .overlay(alignment: .leading) { grip(for: item).offset(x: -24) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("list")) } action: { if drag == nil { rowFrames[item.id] = $0 } }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { store.rowRects[item.id] = $0.insetBy(dx: -14, dy: 0).offsetBy(dx: -14, dy: 0) }   // plus the drag dots on the left
        .onDisappear { store.rowRects[item.id] = nil }
        .contextMenu {
            Button("Copy Task") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) }
            Button("Copy All Tasks") { store.copyAll() }
            Button("Paste as Tasks") { withAnimation(Motion.drawer) { store.pasteAsTasks() } }
            Divider()
            Button("Delete Task") { remove(item.id) }
            Button("Hide Note") { hide() }
            Divider()
            Button("Quit Sticky Note") { NSApp.terminate(nil) }
        }
    }

    private var addRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if theme.roundBox { Circle().strokeBorder(theme.inkColor.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2])) }
                else { RoundedRectangle(cornerRadius: 2).strokeBorder(theme.inkColor.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2])) }
            }
            .frame(width: 15, height: 15)
            .padding(.top, theme.font.firstLineXMid - 7.5)
            TaskText(content: $draft, done: false, faces: taskFaces, controller: formatControl,
                     ink: theme.ink, doneInk: theme.done, strike: theme.strike,
                     placeholder: store.tasks.isEmpty ? "Click to add tasks" : "Add a task", placeholderFont: theme.italic.withSize(theme.font.pointSize),
                     focusRequested: store.focusTarget == .add,
                     onReturn: commitDraft,
                     onPasteLines: { lines in commitDraft(); withAnimation(Motion.drawer) { _ = store.insert(lines, at: 0) } },
                     onFocusChange: { editing = $0 },
                     onFocused: { store.focusTarget = nil })
        }
        .padding(.vertical, 3)
    }

    // Six dots left of the checkbox. Drag one up or down to reorder; open tasks stay above ticked ones.
    /// Everything a task row's look depends on; see `Keyed`.
    private struct RowKey: Equatable {
        let item: TodoItem, style: NoteStyle, hovered: Bool, dragging: Bool, focus: Bool
    }

    /// Where the task being dragged would land, and how far the others move to make room.
    private var dragPlan: (from: Int, to: Int, h: CGFloat)? {
        guard let d = drag, let f = rowFrames[d.id], let from = shownTasks.firstIndex(where: { $0.id == d.id }) else { return nil }
        return (from, dropIndex(d.id, from: from, mid: f.midY + d.dy), f.height)
    }

    /// The index the dragged task's middle has reached. Open tasks stay above ticked ones, as in Store.move.
    private func dropIndex(_ id: UUID, from: Int, mid: CGFloat) -> Int {
        var target = 0, open = 0
        for (j, t) in shownTasks.enumerated() where t.id != id {
            if !t.done { open += 1 }
            // A row gives way as soon as the dragged task's middle crosses its near edge, so the gap
            // stays right under the task. Rows the lazy list never laid out sit where their index says.
            if rowFrames[t.id].map({ j < from ? $0.maxY < mid : $0.minY < mid }) ?? (j < from) { target += 1 }
        }
        return shownTasks[from].done ? max(target, open) : min(target, open)
    }

    private func makeRoom(_ i: Int, _ plan: (from: Int, to: Int, h: CGFloat)?) -> CGFloat {
        guard let p = plan, i != p.from else { return 0 }
        if p.from < p.to, i > p.from, i <= p.to { return -p.h }
        if p.to < p.from, i >= p.to, i < p.from { return p.h }
        return 0
    }

    private func grip(for item: TodoItem) -> some View {
        VStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 2.5) { Circle().frame(width: 2.6, height: 2.6); Circle().frame(width: 2.6, height: 2.6) }
            }
        }
        .foregroundStyle(theme.inkColor.opacity(drag?.id == item.id || hoveredRow == item.id ? 0.6 : 0.28))
        .frame(width: 16, height: 22)
        .contentShape(Rectangle())
        .padding(.top, theme.font.firstLineXMid - 11)
        .frame(maxHeight: .infinity, alignment: .top)
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("card"))
            .onChanged { drag = (item.id, $0.translation.height) }
            .onEnded { v in
                if let f = rowFrames[item.id], let from = shownTasks.firstIndex(where: { $0.id == item.id }) {
                    let target = dropIndex(item.id, from: from, mid: f.midY + v.translation.height)
                    withAnimation(Motion.ui) { store.move(item.id, to: target); drag = nil }
                } else { drag = nil }
            })
        .pointerStyle(drag?.id == item.id ? .grabActive : .grabIdle)   // a hand: this one drags
        .help("Drag to reorder")
        .accessibilityLabel("Reorder task")
    }

    private func commitDraft() {
        let d = draft.trimmed()
        guard !d.text.isEmpty else { return }
        draft = NotepadDoc()
        let item = TodoItem(text: d.text, runs: d.runs.isEmpty ? nil : d.runs)
        withAnimation(Motion.ui) { store.insert(item, at: 0) }   // first in the list; the others move down one
        store.focusTarget = .add
        if store.state == .expanded { DispatchQueue.main.async { scrollTarget = item.id } }
    }

    private var taskFaces: NoteFaces { NoteFaces.of(store.style, size: theme.font.pointSize) }

    /// Return starts a blank task right after this one, if that spot is on screen.
    private func returnPressed(after id: UUID) {
        guard let i = store.tasks.firstIndex(where: { $0.id == id }) else { return }
        guard store.state == .expanded || i + 1 < 2 else { NSApp.keyWindow?.makeFirstResponder(nil); return }
        let blank = withAnimation(Motion.ui) { store.insert([""], at: i + 1)[0] }
        store.focusTarget = .task(blank.id)
    }

    private func pasted(_ lines: [String], into id: UUID) {
        guard var i = store.tasks.firstIndex(where: { $0.id == id }) else { return }
        var rest = lines[...]
        if store.tasks[i].text.isEmpty, let first = rest.first { store.tasks[i].text = first; rest = rest.dropFirst() }
        i += 1
        withAnimation(Motion.drawer) { _ = store.insert(Array(rest), at: i) }
    }

    private func remove(_ id: UUID, focusPrevious: Bool = true) {
        guard let i = store.tasks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.ui) { _ = store.tasks.remove(at: i) }
        if focusPrevious, i > 0 { store.focusTarget = .task(store.tasks[i - 1].id) }
    }

    // MARK: Controls

    private var styleButton: some View {
        OutlineButton(theme: theme, tip: pickerOpen ? "Close" : "Change style", tipEdge: .leading) {
            withAnimation(Motion.ui) { pickerOpen.toggle() }
        } label: {
            MorphMenuIcon(open: pickerOpen, color: theme.inkColor)
        }
        .padding(.top, theme.overhang + (store.style == .torn ? 14 : 12)).padding(.leading, store.style == .torn ? 16 : 12)
        .opacity(controlsVisible ? 1 : 0)
        .accessibilityLabel(pickerOpen ? "Close style menu" : "Change style")
    }

    /// Start fresh: clears whichever page is showing, the tasks or the notes, with a 5-second Undo.
    private var restartButton: some View {
        let notes = store.tab == .notes
        return OutlineButton(theme: theme, tip: notes ? "Clear notes" : "Start fresh", tipEdge: .trailing) {
            if notes { NSApp.keyWindow?.makeFirstResponder(nil) }
            withAnimation(Motion.ui) { if notes { store.clearNotes() } else { store.restart() } }
        } label: {
            Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .medium))
        }
        .padding(.top, theme.overhang + 12).padding(.trailing, store.style == .torn ? 58 : 12)
        .opacity(controlsVisible ? 1 : 0)
        .disabled(notes ? store.notepad.text.isEmpty : store.tasks.isEmpty)
        .accessibilityLabel(notes ? "Clear the notes page" : "Start a fresh page")
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(NoteStyle.allCases) { s in
                Button {
                    withAnimation(Motion.ui) { pickerOpen = false }
                    withAnimation(Motion.morph) { store.style = s }
                } label: {
                    HStack(spacing: 10) {
                        Group {
                            switch s {
                            case .brass: BrassClip().frame(width: 26)
                            case .wax: WaxSeal().frame(width: 18, height: 18)
                            case .torn: StarSticker(size: 17, rotation: -10)
                            }
                        }
                        .frame(width: 28)
                        Text(s.name).font(Font(NSFont(name: "EBGaramond-Regular", size: 15) ?? .systemFont(ofSize: 13)))
                        Spacer(minLength: 8)
                        if s == store.style { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)) }
                    }
                    .foregroundStyle(Color(hex: 0x2a251e))
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PickerRowStyle())
            }
        }
        .padding(5)
        .frame(width: 176)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(hex: 0xfffdf7).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.black.opacity(0.07)))
        .shadow(color: Color(hex: 0x46340f).opacity(0.16), radius: 12, y: 8)
        .padding(.top, theme.overhang + 46).padding(.leading, 10)
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
    }

    private var canUndo: Bool { store.undoable != nil || store.undoableNotes != nil || store.undoablePage != nil }

    private var undoBar: some View {
        HStack(spacing: 12) {
            Text(store.undoablePage != nil ? "Note deleted" : store.undoableNotes != nil ? "Notes cleared" : "Page cleared").foregroundStyle(Color(hex: 0xf6f1e6))
            Button("Undo") { withAnimation(Motion.ui) { store.undo() } }
                .buttonStyle(PressScale())
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Color(hex: 0xefe6cf)))
                .foregroundStyle(Color(hex: 0x2c2822))
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 7)
        .background(Capsule().fill(Color(hex: 0x2c2822)))
        .padding(.top, 18)
        .opacity(canUndo ? 1 : 0)
        .offset(y: canUndo ? 0 : 6)
        .allowsHitTesting(canUndo)
    }
}

// MARK: - Pieces

/// Three lines that fold into an ×. Top and bottom rotate onto the centre; the middle one shrinks away.
struct MorphMenuIcon: View {
    var open: Bool
    var color: Color
    var body: some View {
        ZStack {
            Capsule().frame(width: 12, height: 1.5).rotationEffect(.degrees(open ? 45 : 0)).offset(y: open ? 0 : -4)
            Capsule().frame(width: 12, height: 1.5).scaleEffect(x: open ? 0.2 : 1).opacity(open ? 0 : 1)
            Capsule().frame(width: 12, height: 1.5).rotationEffect(.degrees(open ? -45 : 0)).offset(y: open ? 0 : 4)
        }
        .foregroundStyle(color)
        .frame(width: 14, height: 14)
        .animation(Motion.morph, value: open)
    }
}

/// Quiet round button: transparent fill, thin ink stroke, icon at half strength. A label appears after a short hover.
struct OutlineButton<Label: View>: View {
    var theme: Theme
    var tip: String
    var tipEdge: HorizontalEdge
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hover = false
    @State private var showTip = false

    var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(theme.inkColor.opacity(hover ? 0.8 : 0.5))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color(hex: 0xfffdf7).opacity(hover ? 0.65 : 0.3)))
                .overlay(Circle().strokeBorder(theme.inkColor.opacity(hover ? 0.42 : 0.26), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .overlay(alignment: tipEdge == .leading ? .bottomLeading : .bottomTrailing) {
            Text(tip)
                .font(Font(NSFont(name: "EBGaramond-Italic", size: 13) ?? .systemFont(ofSize: 11)))
                .foregroundStyle(theme.inkColor.opacity(0.7))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xfffdf7).opacity(0.85)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.06)))
                .fixedSize()
                .offset(x: tipEdge == .leading ? -3 : 3, y: showTip ? -32 : -30)
                .opacity(showTip ? 1 : 0)
                .allowsHitTesting(false)
        }
        .onHover { h in
            withAnimation(.easeOut(duration: 0.16)) { hover = h }
            if h { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if hover { withAnimation(Motion.ui) { showTip = true } } } }
            else { withAnimation(.easeOut(duration: 0.1)) { showTip = false } }
        }
    }
}

struct CheckBox: View {
    var done: Bool
    var theme: Theme
    var body: some View {
        ZStack {
            if theme.roundBox { Circle().strokeBorder(theme.inkColor.opacity(0.75), lineWidth: 1.2) }
            else { RoundedRectangle(cornerRadius: 2).strokeBorder(theme.inkColor.opacity(0.75), lineWidth: 1.2) }
            // Tick sits in the middle of the 15pt box
            Path { p in p.move(to: CGPoint(x: 3.9, y: 8.2)); p.addLine(to: CGPoint(x: 6.8, y: 11.1)); p.addLine(to: CGPoint(x: 12.1, y: 4.9)) }
                .trim(from: 0, to: done ? 1 : 0)
                .stroke(theme.tick, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .animation(Motion.tick, value: done)
        }
        .frame(width: 15, height: 15)
        .contentShape(Rectangle())
    }
}

/// Brass-clip look: deckled cotton card on a pinked mat, ticking stripe peeking out behind.
struct BrassPaper: View {
    var body: some View {
        ZStack {
            StripeCard().frame(width: 150, height: 120).rotationEffect(.degrees(-7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).offset(x: -26, y: 30)
            Pinked().fill(Ink.mat).overlay(Image(nsImage: Grain.image).resizable(resizingMode: .tile).clipShape(Pinked()))
                .padding(-9).rotationEffect(.degrees(-1.6))
            Deckle(amp: 2.2, seed: 7).fill(Ink.paper)
                .overlay(Image(nsImage: Grain.mottle).resizable(resizingMode: .tile).blendMode(.softLight).opacity(0.1).clipShape(Deckle(amp: 2.2, seed: 7)))
                .overlay(Image(nsImage: Grain.image).resizable(resizingMode: .tile).clipShape(Deckle(amp: 2.2, seed: 7)))
                .overlay(Deckle(amp: 2.2, seed: 7).stroke(Ink.rim, lineWidth: 2.5))
        }
        .compositingGroup()
        .shadow(color: Color(hex: 0x46340f).opacity(0.18), radius: 0.8, y: 1)
        .shadow(color: Color(hex: 0x46340f).opacity(0.15), radius: 9, y: 12)
    }
}

struct StripeCard: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Ink.stripeBase))
            var x: CGFloat = 9
            while x < size.width { ctx.fill(Path(CGRect(x: x, y: 0, width: 8, height: size.height)), with: .color(Ink.stripe)); x += 17 }
        }
        .shadow(color: Color(hex: 0x323c50).opacity(0.15), radius: 1, y: 1)
    }
}

/// Paper rolls down from the fastener: a mask that grows from the top, content itself never squashes.
struct Reveal: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat { get { progress } set { progress = newValue } }
    func body(content: Content) -> some View {
        content
            .mask(alignment: .top) { Rectangle().padding(-80).scaleEffect(x: 1, y: max(progress, 0.001), anchor: .top) }
            .opacity(min(1, progress * 3))
    }
}

/// Style switch: brief blur so the two looks read as one transformation, not two objects swapping.
struct BlurFade: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View { content.blur(radius: on ? 2 : 0).opacity(on ? 0 : 1) }
}

/// The old sheet lifts off toward the top-left while the fresh one stays put.
struct TearOff: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(on ? -5 : 0)).offset(x: on ? -18 : 0, y: on ? -40 : 0).opacity(on ? 0 : 1)
    }
}

/// Moves the whole note with the mouse. Done here rather than by macOS (WindowDragGesture), which
/// stops a window's top edge at the menu bar; most of this window above the note is see-through,
/// so that kept the note far below the top of the screen. The app delegate decides the limits.
@MainActor struct MoveNote {
    let store: Store
    var gesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in MainActor.assumeIsolated { store.moveNote?(NSEvent.mouseLocation, false) } }
            .onEnded { _ in MainActor.assumeIsolated { store.moveNote?(NSEvent.mouseLocation, true) } }
    }
}

/// One note's tab: its name turned on its side, standing up in the paper's left margin.
struct PageTab: View {
    static let thickness: CGFloat = 19
    static let maxLength: CGFloat = 84          // longer names are cut short; hover shows the whole name
    var title: String
    var selected: Bool
    var theme: Theme
    @State private var hover = false

    var body: some View {
        Sideways(length: PageTab.maxLength) {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, 8)
                .frame(height: PageTab.thickness)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Ink.paper : theme.inkColor.opacity(hover ? 0.11 : 0.07))
                    .shadow(color: Color(hex: 0x46340f).opacity(selected ? 0.2 : 0), radius: 3, y: 1))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(theme.inkColor.opacity(selected ? 0.12 : 0), lineWidth: 1))
                .foregroundStyle(theme.inkColor.opacity(selected ? 1 : 0.6))
                .contentShape(Rectangle())
                .rotationEffect(.degrees(-90))
        }
        .onHover { h in withAnimation(Motion.ui) { hover = h } }
        .pointerStyle(.link)
    }
}

/// Takes up its content's size turned on its side (the content turns itself), so sideways tabs stack.
struct Sideways: Layout {
    var length: CGFloat
    private func natural(_ v: LayoutSubview) -> CGSize {
        let s = v.sizeThatFits(ProposedViewSize(width: length, height: nil))
        return CGSize(width: min(s.width, length), height: s.height)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        let s = natural(v)
        return CGSize(width: s.height, height: s.width)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let v = subviews.first else { return }
        v.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(natural(v)))
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.94 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct MoreButtonStyle: ButtonStyle {
    var theme: Theme
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hover ? theme.inkColor : theme.doneColor)
            .scaleEffect(configuration.isPressed ? 0.97 : 1, anchor: .leading)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

struct PickerRowStyle: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x2a251e).opacity(configuration.isPressed ? 0.1 : hover ? 0.06 : 0)))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Wraps a view so SwiftUI skips updating it (and the text views inside) while `key` is unchanged.
struct Keyed<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    let content: Content
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content }
}
