import SwiftUI

struct VersionBookComparisonInfoView: View {
    let book: LibraryBook
    let localizer: AppLocalizer
    let showsTitlesAndTags: Bool
    let showsFacts: Bool

    private static let namespacePriority: [String: Int] = [
        "artist": 0,
        "group": 1,
        "parody": 2,
        "character": 3
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsTitlesAndTags {
                VStack(alignment: .leading, spacing: 4) {
                    ComparisonTextRow(
                        label: localizer.string(.bookTitleOriginal),
                        value: displayText(book.title, fallback: "—")
                    )
                    ComparisonTextRow(
                        label: localizer.string(.bookTitleJapanese),
                        value: displayText(book.titleJpn, fallback: "—")
                    )
                }
            }

            if showsFacts {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach([VersionComparisonField.language, .translation, .censorship, .color, .localPages, .galleryPages, .size], id: \.self) { field in
                        ComparisonInfoPill(label: localizer.string(field.key),
                                           value: field.value(book, mode: .originalTitle, localizer: localizer) ?? "—")
                    }
                }
            }

            if showsTitlesAndTags && !sortedTags.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(localizer.string(.tags))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    FlowLayout(spacing: 5, lineSpacing: 5) {
                        ForEach(sortedTags, id: \.rawValue) { tag in
                            Text(tag.rawValue)
                                .font(.caption2)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 220)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color(nsColor: .quaternaryLabelColor).opacity(0.16), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private var sortedTags: [Tag] {
        TagParser.parseJSON(book.tags).sorted { lhs, rhs in
            let lhsPriority = Self.namespacePriority[lhs.namespace] ?? 99
            let rhsPriority = Self.namespacePriority[rhs.namespace] ?? 99
            if lhsPriority != rhsPriority {
                return lhsPriority < rhsPriority
            }
            if lhs.namespace != rhs.namespace {
                return lhs.namespace < rhs.namespace
            }
            return lhs.name < rhs.name
        }
    }

    private func displayText(_ value: String?, fallback: String) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? fallback : trimmed
    }
}

private struct ComparisonTextRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)

            Text(value)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ComparisonInfoPill: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .foregroundStyle(.primary)
        }
        .font(.caption2)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(Color(nsColor: .quaternaryLabelColor).opacity(0.14), in: Capsule())
    }
}

struct VersionMemberCard: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    @Bindable var store: OrganizationStore
    let book: LibraryBook
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let isSelected: Bool
    let onSelect: (LibraryBook) -> Void
    let onOpenReader: (LibraryBook) -> Void
    let onSelectMember: () -> Void
    let onRemove: () -> Void

    @State private var isComparisonExpanded = false
    @State private var isHovered = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browsingFocusEffectHidden) private var browsingFocusEffectHidden

    private var currentBook: LibraryBook {
        store.catalog.book(id: book.id) ?? book
    }

    private var isSaving: Bool {
        currentBook.databaseID.map { store.catalog.savingOrganizationKeys.contains("book:\($0)") } ?? false
    }

    private var showsControls: Bool { isHovered || isFocused }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                ManagementCoverButton(
                    book: currentBook,
                    width: 65,
                    height: 90,
                    cornerRadius: 7,
                    onSelect: onSelect
                )
                .overlay(alignment: .topTrailing) {
                    if isSelected { ManagementMemberSelectionMark().padding(4) }
                }

                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        BookTitleCopyButton(
                            book: currentBook,
                            titleDisplayMode: titleDisplayMode,
                            localizer: localizer,
                            showsFullTitleHelp: true
                        )
                        if isSaving {
                            ProgressView()
                                .controlSize(.mini)
                                .accessibilityLabel(localizer.string(.saving))
                        }
                        if currentBook.isPrimaryVersion {
                            Label(localizer.string(.primaryVersion), systemImage: "checkmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(accentColor.opacity(0.12), in: Capsule())
                                .fixedSize()
                        } else {
                            Button {
                                store.catalog.setPrimaryVersion(currentBook)
                            } label: {
                                Text(localizer.string(.setPrimaryVersion))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.secondary.opacity(0.1), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                            .help(localizer.string(.setPrimaryVersion))
                            .disabled(isSaving)
                            .accessibilityLabel(localizer.string(.setPrimaryVersion))
                            .accessibilityIdentifier("version-promote-\(book.id)")
                        }
                    }

                    compactFacts
                    HStack(alignment: .bottom, spacing: 8) {
                        VersionLabelInlineEditor(store: store, book: currentBook, localizer: localizer)
                        HStack(spacing: 6) {
                            actionsMenu
                            removeButton
                                .opacity(showsControls ? 1 : 0)
                                .allowsHitTesting(showsControls)
                                .accessibilityHidden(!showsControls)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isComparisonExpanded {
                VersionBookComparisonInfoView(
                    book: currentBook,
                    localizer: localizer,
                    showsTitlesAndTags: true,
                    showsFacts: true
                )
                .padding(.leading, 77)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isSelected ? accentColor.opacity(0.12) : Color.primary.opacity(isHovered ? 0.04 : 0))
                        .strokeBorder(isSelected ? accentColor : Color.primary.opacity(0.10), lineWidth: isSelected ? 1.5 : 0.5)
                }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture(perform: onSelectMember)
        .onHover { isHovered = $0 }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled(browsingFocusEffectHidden)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsControls)
        .contextMenu { actions }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("version-member-\(book.id)")
    }

    private var compactFacts: some View {
        let book = currentBook
        let fields: [VersionComparisonField] = [.language, .translation, .censorship, .color]
        return FlowLayout(spacing: 5, lineSpacing: 5) {
            ForEach(fields, id: \.self) { field in
                let value = field.value(book, mode: titleDisplayMode, localizer: localizer)
                let label = localizer.string(field.key)
                let display = field == .translation && book.isTranslated ? label : value ?? "\(label) —"
                fact(display, help: "\(label) · \(value ?? localizer.string(.unknown))", known: value != nil)
            }
            if let local = book.fileCount, local == book.pages {
                fact(localizer.bookPageCount(local), help: localizer.string(.pages))
            } else {
                ForEach([VersionComparisonField.localPages, .galleryPages], id: \.self) { field in
                    let value = field.value(book, mode: titleDisplayMode, localizer: localizer)
                    let label = localizer.string(field.key)
                    fact("\(label) \(value ?? "—")", help: label, known: value != nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ value: String, help: String, known: Bool = true) -> some View {
        Text(value)
            .font(.caption)
            .foregroundStyle(known ? Color.primary : .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.055), in: Capsule())
            .help(help)
    }

    private var actionsMenu: some View {
        Menu {
            actions
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(localizer.string(.managementMoreActions))
        .help(localizer.string(.managementMoreActions))
    }

    private var removeButton: some View {
        Button(role: .destructive, action: onRemove) {
            Image(systemName: "minus.circle")
                .foregroundStyle(.red)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("version-remove-\(book.id)")
        .accessibilityLabel(localizer.string(.remove))
        .help(localizer.string(.remove))
    }

    @ViewBuilder private var actions: some View {
        Button {
            onOpenReader(currentBook)
        } label: {
            Label(localizer.string(.readerOpen), systemImage: "book.pages")
        }
        Button {
            onSelect(currentBook)
        } label: {
            Label(localizer.string(.details), systemImage: "book.closed")
        }
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { isComparisonExpanded.toggle() }
        } label: {
            Label(localizer.string(.managementComparisonDetails), systemImage: "list.bullet.rectangle")
        }
        if !currentBook.isPrimaryVersion {
            Button {
                store.catalog.setPrimaryVersion(currentBook)
            } label: {
                Label(localizer.string(.setPrimaryVersion), systemImage: "checkmark.circle")
            }
        }
        Divider()
        Button(role: .destructive, action: onRemove) {
            Label(localizer.string(.remove), systemImage: "minus.circle")
        }
    }
}
