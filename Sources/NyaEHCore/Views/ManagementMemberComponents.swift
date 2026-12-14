import AppKit
import SwiftUI

struct ManagementMemberSelectionMark: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 18, height: 18)
            .background(accentColor, in: Circle())
            .overlay {
                Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct BookTitleCopyButton: View {
    let book: LibraryBook
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    var showsFullTitleHelp = false

    @State private var isTitleCopied = false

    var body: some View {
        HStack(spacing: 6) {
            Button {
                copyTitle()
            } label: {
                Text(BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode))
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showsFullTitleHelp
                ? "\(BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode))\n\(localizer.string(.copyTitle))"
                : localizer.string(.copyTitle))

            if isTitleCopied {
                Image(systemName: "checkmark")
                    .foregroundStyle(.secondary)
                    .help(localizer.string(.titleCopied))
                    .accessibilityLabel(localizer.string(.titleCopied))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copyTitle() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode), forType: .string)
        isTitleCopied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            isTitleCopied = false
        }
    }
}
