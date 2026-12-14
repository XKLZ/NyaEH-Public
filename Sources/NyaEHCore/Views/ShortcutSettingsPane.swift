import SwiftUI

enum ShortcutScope: String, CaseIterable {
    case main, cards, files, resources, relationships, reader

    var title: L10nKey {
        switch self {
        case .main: .settingsMainWindow
        case .cards: .settingsBookKeys
        case .files: .filesManager
        case .resources: .resourceUIPage
        case .relationships: .relPage
        case .reader: .settingsReader
        }
    }
}

struct SettingsShortcut: Identifiable {
    let scope: ShortcutScope
    let group: L10nKey
    let title: L10nKey
    let keys: [[String]]
    var hint: L10nKey?
    var id: L10nKey { title }

    private init(_ scope: ShortcutScope, _ group: L10nKey, _ title: L10nKey, _ keys: [[String]], hint: L10nKey? = nil) {
        self.scope = scope
        self.group = group
        self.title = title
        self.keys = keys
        self.hint = hint
    }

    static let all: [Self] = {
        var result = [Self(.main, .settingsNavigation, .settings, [["⌘", ","]])]
        for command in AppShortcutPreset.builtIn {
            guard let key = command.key else { continue }
            var caps: [String] = []
            if command.modifiers.contains(.control) { caps.append("⌃") }
            if command.modifiers.contains(.option) { caps.append("⌥") }
            if command.modifiers.contains(.shift) { caps.append("⇧") }
            if command.modifiers.contains(.command) { caps.append("⌘") }
            switch key {
            case .character(let char): caps.append(String(char).uppercased())
            case .leftArrow: caps.append("←")
            case .rightArrow: caps.append("→")
            case .returnKey: caps.append("↩")
            case .escape: caps.append("Esc")
            }
            let group: L10nKey = switch command.id {
            case .goBack, .refreshLibrary, .focusSearch, .focusCandidates: .settingsNavigation
            default: command.menu == .file ? .settingsBookDetail : .settingsPaging
            }
            result.append(Self(command.menu == .file ? .cards : .main, group, command.titleKey, [caps]))
        }
        result += [
            Self(.main, .homeShuffle, .homeShuffleSkip, [["Space"]]),
            Self(.main, .homeShuffle, .homeShuffleAgain, [["Space"]]),
            Self(.main, .homeShuffle, .homeShuffleRead, [["↩"]]),
            Self(.main, .homeShuffle, .homeShuffleClose, [["Esc"]]),
            Self(.files, .filesManager, .filesUp, [["⌘", "↑"]]),
            Self(.files, .filesManager, .filesOpen, [["⌘", "↓"]]),
            Self(.files, .filesManager, .filesInspector, [["Space"]]),
            Self(.files, .filesManager, .filesNew, [["⇧", "⌘", "N"]]),
            Self(.files, .filesManager, .filesRename, [["↩"]]),
            Self(.files, .filesManager, .moveToTrash, [["⌘", "⌫"]]),
            Self(.files, .filesManager, .filesUndo, [["⌘", "Z"]]),
            Self(.files, .filesManager, .filesRedo, [["⇧", "⌘", "Z"]]),
            Self(.relationships, .relPage, .relSearch, [["⌘", "F"]]),
            Self(.relationships, .relPage, .relPick, [["↑"], ["↓"]]),
            Self(.relationships, .relPage, .relExpand, [["Space"]]),
            Self(.relationships, .relPage, .relAdd, [["⌘", "N"]]),
            Self(.relationships, .relPage, .relSelectAll, [["⌘", "A"]]),
            Self(.relationships, .relPage, .relUndo, [["⌘", "Z"]]),
            Self(.relationships, .relPage, .relRedo, [["⇧", "⌘", "Z"]]),
            Self(.relationships, .relPage, .relEscape, [["Esc"]]),
            Self(.resources, .resourceUIPage, .resourceUISearch, [["⌘", "F"]]),
            Self(.resources, .resourceUIPage, .resourceUISelect, [["↑"], ["↓"]]),
            Self(.resources, .resourceUIPage, .resourceUISave, [["⌘", "S"]]),
            Self(.resources, .resourceUIPage, .resourceUISaveNext, [["⌘", "↩"]]),
            Self(.resources, .resourceUIPage, .resourceUIUndo, [["⌘", "Z"]]),
            Self(.resources, .resourceUIPage, .resourceUIQuickLook, [["Space"]]),
            Self(.resources, .resourceUIPage, .resourceUIPaste, [["⌘", "V"]]),
            Self(.cards, .cardDisplay, .settingsFlip, [["Space"]], hint: .settingsCoverGrid),
            Self(.cards, .cardDisplay, .advancedSearchPreview, [["Space"]], hint: .settingsCompactRow),
            Self(.cards, .cardDisplay, .cardViewDetails, [["↩"]], hint: .settingsCoverAndList),
            Self(.cards, .cardDisplay, .settingsVersionMenu, [["V"]], hint: .settingsVersionKeyHint)
        ]
        // Resolve the action through the reader's own policy, including alternate keys.
        var commands: [(ReaderCommand, [[String]])] = []
        func add(_ key: ReaderKeyboardKey, _ caps: [String], _ modifiers: ReaderKeyboardModifiers = []) {
            guard let command = ReaderKeyboardCommandPolicy.command(for: key, modifiers: modifiers) else { return }
            if let index = commands.firstIndex(where: { $0.0 == command }) {
                commands[index].1.append(caps)
            } else { commands.append((command, [caps])) }
        }
        add(.leftArrow, ["←"]); add(.upArrow, ["↑"]); add(.pageUp, ["Page Up"]); add(.space, ["⇧", "Space"], .shift)
        add(.rightArrow, ["→"]); add(.downArrow, ["↓"]); add(.pageDown, ["Page Down"]); add(.space, ["Space"])
        add(.home, ["Home"]); add(.end, ["End"])
        for c in "123wha+-=0f" { add(.character(c), [String(c).uppercased()]) }
        add(.character("s"), ["⌥", "⌘", "S"], [.option, .command])
        add(.escape, ["Esc"])
        result += commands.map { command, caps in
            let label: L10nKey = switch command {
            case .navigate(.previous): .previousPage
            case .navigate(.next): .nextPage
            case .firstPage: .settingsFirstPage
            case .lastPage: .settingsLastPage
            case .setLayout(.singlePage): .readerSinglePage
            case .setLayout(.doublePage): .readerDoublePage
            case .setLayout(.continuous): .readerContinuous
            case .setFit(.fitHeight): .readerFitHeight
            case .setFit(.fitWidth): .readerFitWidth
            case .setFit(.actualSize): .readerActualSize
            case .setFit(.custom): .readerCustomZoom
            case .zoomIn: .readerZoomIn
            case .zoomOut: .readerZoomOut
            case .resetZoom: .settingsResetZoom
            case .toggleThumbnails: .readerThumbnails
            case .toggleFullscreen: .readerFullscreen
            case .close: .settingsExitReader
            }
            let paging = [L10nKey.previousPage, .nextPage, .settingsFirstPage, .settingsLastPage].contains(label)
            return Self(.reader, paging ? .settingsNavigation : .settingsPaging, label, caps)
        }
        return result
    }()

    func matches(_ query: String, localizer: AppLocalizer) -> Bool {
        var value = query.lowercased().filter { !$0.isWhitespace }
        for (name, symbol) in [("command","⌘"), ("cmd","⌘"), ("shift","⇧"), ("option","⌥"), ("alt","⌥"),
                               ("control","⌃"), ("ctrl","⌃"), ("return","↩"), ("enter","↩"), ("−","-"),
                               ("空格键","space"), (localizer.string(.settingsSpace).lowercased(),"space"),
                               (localizer.string(.settingsReturn).lowercased(),"↩"), ("left","←"), ("right","→"),
                               ("up","↑"), ("down","↓"), ("delete","⌫"), ("backspace","⌫")] {
            value = value.replacingOccurrences(of: name, with: symbol)
        }
        var modifiers = Set<Character>()
        while let first = value.first, "⌃⌥⇧⌘".contains(first) {
            modifiers.insert(first)
            value.removeFirst()
            if value.hasPrefix("+"), value.count > 1 { value.removeFirst() }
        }
        return keys.contains { caps in
            guard let last = caps.last else { return false }
            let key = last.lowercased().filter { !$0.isWhitespace }
            return (modifiers.isEmpty || modifiers == Set(caps.dropLast().joined()))
                && (value == key || (value.isEmpty && !modifiers.isEmpty))
        }
    }
}

struct ShortcutKeycaps: View {
    let shortcut: SettingsShortcut
    let localizer: AppLocalizer

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { combinations }
            VStack(alignment: .trailing, spacing: 5) { combinations }
        }
    }

    private var combinations: some View {
        ForEach(shortcut.keys, id: \.self) { caps in
            HStack(spacing: 3) {
                ForEach(caps, id: \.self) { key in
                    Text(key == "Space" ? localizer.string(.settingsSpace) : key)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 5).frame(minWidth: 24, minHeight: 23)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 5))
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.26)) }
                        .fixedSize()
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct ShortcutSettingsPane: View {
    @Bindable var navigation: SettingsNavigation
    let localizer: AppLocalizer

    var body: some View {
        let rows = SettingsShortcut.all.filter { $0.scope == navigation.shortcutScope }
        Picker(localizer.string(.settingsKeys), selection: $navigation.shortcutScope) {
            ForEach(ShortcutScope.allCases, id: \.self) { scope in
                Text(localizer.string(scope.title)).tag(scope)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)

        ForEach([L10nKey.settingsNavigation, .settingsPaging, .homeShuffle, .settingsBookDetail, .cardDisplay, .filesManager, .resourceUIPage, .relPage], id: \.self) { group in
            let members = rows.filter { $0.group == group }
            if !members.isEmpty {
                Section(localizer.string(group)) {
                    ForEach(members) { shortcut in
                        LabeledContent {
                            ShortcutKeycaps(shortcut: shortcut, localizer: localizer)
                        } label: {
                            Text(localizer.string(shortcut.title))
                            if let hint = shortcut.hint { Text(localizer.string(hint)) }
                        }
                        .setting(shortcut.title)
                    }
                }
            }
        }
        if navigation.shortcutScope == .reader {
            Text(localizer.string(.settingsReaderKeysHint)).font(.caption).foregroundStyle(.secondary)
        }
    }
}
