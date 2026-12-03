import SwiftUI

struct ImportComparedTitle: View {
    let text: String
    let matches: [Range<String.Index>]

    var body: some View {
        Text(styledText)
    }

    private var styledText: AttributedString {
        var output = AttributedString()
        var start = text.startIndex
        for range in matches {
            output.append(AttributedString(text[start..<range.lowerBound]))
            var matched = AttributedString(text[range])
            matched.inlinePresentationIntent = .stronglyEmphasized
            matched.backgroundColor = Color.accentColor.opacity(0.20)
            output.append(matched)
            start = range.upperBound
        }
        output.append(AttributedString(text[start...]))
        return output
    }
}

struct ImportCoverComparison: View {
    let book: LibraryBook
    let candidate: ImportGalleryCandidate?
    let proxy: NetworkProxySettings
    let localizer: AppLocalizer
    var width: CGFloat = 42
    var height: CGFloat = 56
    var accessibilityID: String? = nil

    @State private var overAnchor = false
    @State private var overPreview = false
    @State private var pinned = false
    @State private var presented = false
    @State private var suppressHover = false
    @Environment(\.appearsActive) private var windowActive
    @Environment(\.coverPrivacyRevealAllowed) private var revealsAllowed

    private var identity: String {
        accessibilityID ?? "import-cover-\(book.id)-\(candidate?.id ?? "local")"
    }

    var body: some View {
        if let candidate {
            Button {
                guard windowActive, revealsAllowed else { return }
                if pinned { dismiss() }
                else { pinned = true; presented = true }
            } label: {
                localThumbnail
            }
            .buttonStyle(.plain)
            .focusable(true, interactions: .edit)
            .accessibilityLabel(localizer.string(.reviewCompareCovers))
            .accessibilityIdentifier(identity)
            .onKeyPress(keys: [.return, .space]) { _ in
                guard windowActive, revealsAllowed else { return .ignored }
                pinned = true
                presented = true
                return .handled
            }
            .onKeyPress(.escape) {
                guard presented else { return .ignored }
                dismiss()
                return .handled
            }
            .onHover { inside in
                overAnchor = inside
                if !inside { suppressHover = false }
            }
            .popover(isPresented: $presented, arrowEdge: .trailing) {
                comparison(candidate)
                    .onHover { overPreview = $0 }
                    .onExitCommand { dismiss() }
                    .onDisappear {
                        pinned = false
                        overPreview = false
                        suppressHover = overAnchor
                    }
            }
            .task(id: overAnchor || overPreview) {
                // Bridge the small gap between the anchor and the popover. A new hover
                // or a disappearing row cancels the earlier show/dismiss operation.
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard !pinned, windowActive, revealsAllowed else { return }
                presented = (overAnchor || overPreview) && !suppressHover
            }
            .onChange(of: candidate.id) { dismiss() }
            .onChange(of: windowActive && revealsAllowed) { if !windowActive || !revealsAllowed { dismiss() } }
            .onDisappear { dismiss() }
        } else {
            localThumbnail
        }
    }

    private var localThumbnail: some View {
        BookCoverThumbnail(book: book, width: width, height: height, cornerRadius: 4, fitsEntireImage: true)
            .contentShape(Rectangle())
    }

    private func comparison(_ candidate: ImportGalleryCandidate) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(localizer.string(.reviewLocalCover)).font(.headline)
                BookCoverThumbnail(book: book, width: 132, height: 174, cornerRadius: 4, fitsEntireImage: true)
                Text(URL(fileURLWithPath: book.filepath).lastPathComponent).font(.caption).lineLimit(2)
            }.frame(width: 132, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(localizer.string(.reviewGalleryCover)).font(.headline)
                ImportGalleryThumbnail(url: candidate.thumbnailURL, proxy: proxy, width: 132, height: 174)
                Text(candidate.title).font(.caption).lineLimit(2)
            }.frame(width: 132, alignment: .leading)
        }
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identity + "-preview")
    }

    private func dismiss() {
        pinned = false
        suppressHover = overAnchor
        presented = false
    }
}
