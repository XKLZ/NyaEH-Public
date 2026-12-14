import SwiftUI

struct VersionLabelInlineEditor: View {
    @Bindable var store: OrganizationStore
    let book: LibraryBook
    let localizer: AppLocalizer

    @State private var isAddPopoverPresented = false
    private var currentBook: LibraryBook {
        store.catalog.book(id: book.id) ?? book
    }

    private var labels: [String] {
        store.catalog.versionLabels(for: currentBook)
    }

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(labels, id: \.self) { label in
                VersionLabelChip(
                    label: label,
                    colorRole: .role(for: label),
                    localizer: localizer
                ) {
                    remove(label)
                }
            }

            Button {
                isAddPopoverPresented = true
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.semibold))
                    .frame(width: 22, height: 20)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("version-add-label-\(book.id)")
            .accessibilityLabel(localizer.string(.managementAddVersionLabel))
            .help(localizer.string(.managementAddVersionLabel))
            .popover(isPresented: $isAddPopoverPresented, arrowEdge: .bottom) {
                VersionLabelAddPopover(
                    store: store,
                    book: currentBook,
                    localizer: localizer,
                    isPresented: $isAddPopoverPresented
                )
                .frame(width: 310)
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityAction(named: Text(localizer.string(.managementAddVersionLabel))) {
            isAddPopoverPresented = true
        }
    }

    private func remove(_ label: String) {
        let nextLabels = labels.filter { $0.caseInsensitiveCompare(label) != .orderedSame }
        store.catalog.setVersionLabels(nextLabels, for: currentBook)
    }
}

private struct VersionLabelAddPopover: View {
    @Bindable var store: OrganizationStore
    let book: LibraryBook
    let localizer: AppLocalizer
    @Binding var isPresented: Bool

    @State private var draftLabel = ""
    @FocusState private var isDraftFocused: Bool

    private var currentBook: LibraryBook {
        store.catalog.book(id: book.id) ?? book
    }

    private var labels: [String] {
        store.catalog.versionLabels(for: currentBook)
    }

    private var trimmedDraft: String {
        draftLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var availablePresets: [String] {
        VersionLabelPreset.all.filter { preset in
            !labels.contains { $0.caseInsensitiveCompare(preset) == .orderedSame }
                && (trimmedDraft.isEmpty || preset.localizedCaseInsensitiveContains(trimmedDraft))
        }
    }

    private var historicalSuggestions: [VersionLabelSuggestion] {
        guard !trimmedDraft.isEmpty else { return [] }
        let presetKeys = Set(VersionLabelPreset.all.map { $0.lowercased() })
        return Array(store.catalog.versionLabelSuggestions(matching: trimmedDraft)
            .filter { !presetKeys.contains($0.label.lowercased()) }
            .filter { suggestion in
                !labels.contains { $0.caseInsensitiveCompare(suggestion.label) == .orderedSame }
            }
            .prefix(5))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localizer.string(.managementAddVersionLabel))
                .font(.headline)

            TextField(localizer.string(.managementCustomVersionLabel), text: $draftLabel)
                .textFieldStyle(.roundedBorder)
                .focused($isDraftFocused)
                .onSubmit(addDraft)
                .onKeyPress(.return) {
                    addDraft()
                    return .handled
                }
                .onExitCommand { isPresented = false }

            if !availablePresets.isEmpty {
                Text(localizer.string(.managementQuickAddLabels))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(availablePresets, id: \.self) { label in
                        VersionLabelQuickAddChip(
                            label: label,
                            colorRole: .role(for: label)
                        ) {
                            add(label, clearsDraft: false)
                        }
                    }
                }
            }

            if !historicalSuggestions.isEmpty {
                Text(localizer.string(.versionLabelSuggestions))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(historicalSuggestions) { suggestion in
                        Button {
                            add(suggestion.label, clearsDraft: true)
                        } label: {
                            Text(suggestion.label)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(suggestion.label)
                    }
                }
            }

            if !trimmedDraft.isEmpty {
                Button(action: addDraft) {
                    Label(localizer.string(.managementAddVersionLabel) + " “" + trimmedDraft + "”", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(labels.contains { $0.caseInsensitiveCompare(trimmedDraft) == .orderedSame })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { isDraftFocused = true }
    }

    private func addDraft() {
        add(draftLabel, clearsDraft: true)
    }

    private func add(_ label: String, clearsDraft: Bool) {
        let currentLabels = labels
        let nextLabels = VersionLabelFormatter.normalizedLabels(currentLabels + [label])
        if nextLabels != currentLabels {
            store.catalog.setVersionLabels(nextLabels, for: currentBook)
        }
        if clearsDraft { draftLabel = "" }
    }
}

enum VersionLabelColorRole: Hashable {
    case original
    case translated
    case fullColor
    case uncensored
    case special
    case custom(Int)

    static func role(for label: String) -> Self {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        switch normalized {
        case VersionLabelPreset.original: return .original
        case VersionLabelPreset.translated: return .translated
        case VersionLabelPreset.fullColor: return .fullColor
        case VersionLabelPreset.uncensored: return .uncensored
        case VersionLabelPreset.special: return .special
        default:
            // A fixed hash keeps custom label colors stable across process launches.
            var hash: UInt64 = 14_695_981_039_346_656_037
            for byte in normalized.utf8 {
                hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
            }
            return .custom(Int(hash % 6))
        }
    }

    var color: Color {
        switch self {
        case .original: return .indigo
        case .translated: return .teal
        case .fullColor: return .orange
        case .uncensored: return .purple
        case .special: return .pink
        case .custom(let index):
            return [Color.blue, .green, .cyan, .mint, .brown, .red][index]
        }
    }
}

private struct VersionLabelChip: View {
    let label: String
    let colorRole: VersionLabelColorRole
    let localizer: AppLocalizer
    let onRemove: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 7) {
            Text(label)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 180, alignment: .leading)
                .help(label)

            if isHovered {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(localizer.string(.remove)) \(label)")
                .help("\(localizer.string(.remove)) \(label)")
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(colorRole.color.opacity(contrast == .increased ? 0.22 : 0.13), in: Capsule())
        .overlay {
            Capsule()
                .stroke(colorRole.color.opacity(contrast == .increased ? 0.8 : 0.48), lineWidth: 1)
        }
        .onHover { isHovered = $0 }
        .accessibilityAction(named: Text("\(localizer.string(.remove)) \(label)"), onRemove)
        .contextMenu {
            Button(role: .destructive, action: onRemove) {
                Label(localizer.string(.remove), systemImage: "minus.circle")
            }
        }
    }
}

private struct VersionLabelQuickAddChip: View {
    let label: String
    let colorRole: VersionLabelColorRole
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: "plus.circle")
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 160, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(colorRole.color.opacity(contrast == .increased ? 0.18 : 0.09), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(colorRole.color.opacity(contrast == .increased ? 0.75 : 0.38), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }
}
