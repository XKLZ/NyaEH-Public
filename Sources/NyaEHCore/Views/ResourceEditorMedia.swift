import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// A draft can replace or remove a saved asset without ever changing the source file.
enum ResourceEditorSource: Equatable, Sendable {
    case saved(path: String, revision: Int64)
    case replacement(Data)

    init?(_ draft: ResourceDraft, kind: TagVisualDropImportKind) {
        switch kind == .foreground ? draft.foreground : draft.background {
        case .remove: return nil
        case .replace(let data): self = .replacement(data)
        case .unchanged:
            let saved = draft.tag.visualProfile
            guard let path = kind == .foreground ? saved?.foregroundAssetPath : saved?.backgroundAssetPath else { return nil }
            self = .saved(path: path, revision: saved?.updatedAt ?? 0)
        }
    }

    @MainActor
    func load(store: ResourceManagementStore, foreground: Bool) async -> ResourceEditorImage? {
        let service = store.catalog.resourceService
        return try? await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let bytes: Data
            switch self {
            case .saved(let path, _):
                bytes = try Data(contentsOf: service.tagVisualAssetURL(relativePath: path))
            case .replacement(let data): bytes = data
            }
            return try ResourceEditorImage(bytes: bytes, foreground: foreground)
        }.cancellableValue
    }
}

/// The stored bytes are also the exported bytes. Trimming transparent margins only affects display.
struct ResourceEditorImage: Sendable {
    let bytes: Data
    let original: CGImage
    let display: CGImage
    let type: UTType
    let palette: TagVisualBackgroundPalette?

    var nsImage: NSImage { NSImage(cgImage: display, size: .zero) }
    var details: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes.count), countStyle: .file)
        let format = type == .jpeg ? "JPEG" : (type.preferredFilenameExtension ?? type.identifier).uppercased()
        return "\(original.width) × \(original.height) · \(format) · \(size)"
    }

    init(bytes: Data, foreground: Bool) throws {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              type.conforms(to: .image),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary), CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw NyaEHError.tagVisualAssetInvalid }
        self.bytes = bytes
        self.type = type
        self.original = image
        if foreground {
            guard let cropped = try WorkTopicAvatarCache.croppedPortrait(image) else { throw NyaEHError.tagVisualAssetInvalid }
            display = cropped
            palette = TagVisualAssetService.palette(from: NSImage(cgImage: cropped, size: .zero))
        } else {
            display = image
            palette = nil
        }
    }
}

private struct ResourceExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.png, .jpeg, .image]
    let data: Data
    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The store owns file, drag, and paste reads through the complete import and navigation cycle.
/// Accept image bytes and local file URLs only; a text URL must not trigger a network request.
@MainActor
private struct ResourceImageInput {
    enum Source { case file(URL), item(NSItemProvider), clipboard }
    let source: Source

    func data() async throws -> Data {
        switch source {
        case .file(let url):
            return try await read(url)
        case .clipboard:
            let board = NSPasteboard.general
            if let url = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first, url.isFileURL {
                return try await read(url)
            }
            for type in [UTType.png, .jpeg, .tiff, .heic, .gif, .bmp, .webP] {
                if let bytes = board.data(forType: .init(type.identifier)) { return bytes }
            }
            throw NyaEHError.tagVisualDropImageUnavailable
        case .item(let provider):
            let file = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            let firstImage = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            let type = file ? UTType.fileURL.identifier : firstImage ?? UTType.image.identifier
            let bytes: Data = try await withCheckedThrowingContinuation { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
                    if let data { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? NyaEHError.tagVisualDropImageUnavailable) }
                }
            }
            try Task.checkCancellation()
            guard file else { return bytes }
            guard let url = URL(dataRepresentation: bytes, relativeTo: nil) else {
                throw NyaEHError.tagVisualDropImageUnavailable
            }
            return try await read(url)
        }
    }

    private func read(_ url: URL) async throws -> Data {
        guard url.isFileURL else { throw NyaEHError.tagVisualDropImageUnavailable }
        return try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw NyaEHError.tagVisualDropImageUnavailable
            }
            return try Data(contentsOf: url)
        }.cancellableValue
    }
}

struct ResourceEditorImageCard: View {
    let store: ResourceManagementStore
    let tagID: Tag.DatabaseID
    let kind: TagVisualDropImportKind
    let title: String
    let canvasHeight: CGFloat
    let image: ResourceEditorImage?
    let hasSource: Bool
    let loading: Bool
    let adjust: () -> Void

    @State private var targeted = false
    @State private var hovered = false
    @State private var choosing = false
    @State private var exporting = false
    @State private var removing = false
    @State private var previewing = false
    @FocusState private var focused: Bool
    @Environment(\.nyaehAccentColor) private var accent
    private var l: AppLocalizer { store.localizer }
    private var key: String { kind == .foreground ? "foreground" : "background" }
    private var busy: Bool { store.isSaving || store.isProcessingImage }

    var body: some View {
        VStack(alignment: .leading, spacing: ResourceEditorLayout.cardSpacing) {
            HStack {
                Text(title).font(.headline).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                if image != nil {
                    Button(action: adjust) {
                        ViewThatFits(in: .horizontal) {
                            Label(l.string(.resourceEditFrame), systemImage: "crop").fixedSize()
                            Image(systemName: "crop")
                        }
                    }
                    .help(l.string(.resourceEditFrame)).accessibilityLabel(l.string(.resourceEditFrame))
                    .controlSize(.small).accessibilityIdentifier("resources.\(key).adjust")
                }
                Menu { actions } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(title).accessibilityIdentifier("resources.\(key).menu")
            }
            .frame(height: ResourceEditorLayout.headerHeight)
            canvas
            Group {
                if let image {
                    Text(image.details).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8).help(image.details)
                } else {
                    Button(l.string(.resourceEditPaste)) { receive(.clipboard) }
                        .buttonStyle(.link).font(.caption)
                }
            }
            .frame(height: ResourceEditorLayout.footerHeight)
        }
        .padding(ResourceEditorLayout.cardPadding)
        .background(.quaternary.opacity(0.36), in: .rect(cornerRadius: 16))
        .contextMenu { actions }
        .disabled(busy)
        .onDrop(of: [.fileURL, .image], isTargeted: $targeted) { providers in
            guard !busy, let first = providers.first else { return false }
            receive(.item(first))
            focused = true
            return true
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            do { receive(.file(try result.get())) }
            catch { store.errorMessage = error.localizedDescription }
        }
        .fileExporter(isPresented: $exporting, document: image.map { ResourceExportDocument(data: $0.bytes) },
                      contentType: image?.type ?? .png, defaultFilename: "\(title)-\(tagID)") { result in
            if case .failure(let error) = result { store.errorMessage = error.localizedDescription }
        }
        .confirmationDialog(l.string(.resourceEditRemoveTitle), isPresented: $removing, titleVisibility: .visible) {
            Button(l.string(.remove), role: .destructive) { store.removeImage(kind) }
            Button(l.string(.cancel), role: .cancel) {}
        } message: {
            Text(l.string(.resourceEditRemoveHint))
        }
        .sheet(isPresented: $previewing) {
            if let image {
                VStack(spacing: 14) {
                    Image(decorative: image.original, scale: 1).resizable().scaledToFit()
                    HStack {
                        Text(image.details).foregroundStyle(.secondary)
                        Spacer()
                        Button(l.string(.close)) { previewing = false }.keyboardShortcut(.space, modifiers: [])
                    }
                }
                .padding(20).frame(width: 620, height: 460)
                .onExitCommand { previewing = false }
            }
        }
    }

    private func receive(_ source: ResourceImageInput.Source) {
        guard store.selectedID == tagID, !busy else { return }
        store.importImage(kind: kind) { try await ResourceImageInput(source: source).data() }
    }

    private var canvas: some View {
        let highlighted = targeted || focused
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button {
            focused = true
            if image == nil { choosing = true }
        } label: {
            ZStack {
                if loading {
                    ProgressView().controlSize(.small)
                } else if let image {
                    Image(decorative: image.display, scale: 1).resizable()
                        .scaledToFit().padding(7)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: hasSource ? "exclamationmark.triangle" : "photo.badge.plus")
                            .font(.title2)
                        Text(l.string(hasSource ? .resourceEditImageError : .resourceEditDrop))
                            .font(.callout).multilineTextAlignment(.center)
                    }.foregroundStyle(.secondary).padding(8)
                }
            }
            .frame(maxWidth: .infinity).frame(height: canvasHeight)
            .background(highlighted ? accent.opacity(0.08) : Color(nsColor: .controlBackgroundColor),
                        in: shape)
            .overlay { shape.strokeBorder(highlighted ? accent : .secondary.opacity(hovered ? 0.55 : 0.2),
                                           style: StrokeStyle(lineWidth: highlighted ? 2 : 1, dash: hasSource ? [] : [5, 4])) }
            .contentShape(shape)
        }
        .buttonStyle(.plain).focusable(true, interactions: .edit).focused($focused).focusEffectDisabled()
        .accessibilityIdentifier("resources.\(key).canvas").accessibilityLabel(title)
        .help(l.string(image == nil ? .resourceEditDrop : .resourceEditImageHint))
        .onHover { hovered = $0 }
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
            guard press.modifiers.intersection([.command, .shift, .control, .option]).isEmpty else { return .ignored }
            if press.key == .space {
                guard image != nil else { return .ignored }
                previewing = true
            } else if image != nil { adjust() } else { choosing = true }
            return .handled
        }
        .onPasteCommand(of: [.fileURL, .image]) { providers in
            if let first = providers.first { receive(.item(first)) }
        }
        .overlay(alignment: .bottomTrailing) {
            if image != nil {
                Button { previewing = true } label: {
                    Image(systemName: "eye").frame(width: 27, height: 27)
                        .background(.regularMaterial, in: .circle)
                        .contentShape(.circle)
                }.buttonStyle(.plain)
                    .keyboardShortcut(focused && !previewing ? KeyboardShortcut(.space, modifiers: []) : nil)
                    .accessibilityIdentifier("resources.\(key).preview")
                    .help(l.string(.resourceEditPreview)).accessibilityLabel(l.string(.resourceEditPreview))
                    .padding(5)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button(l.string(.resourceEditChoose), systemImage: "photo") { choosing = true }
        Button(l.string(.resourceEditPaste), systemImage: "doc.on.clipboard") { receive(.clipboard) }
        if image != nil {
            Button(l.string(.resourceEditPreview), systemImage: "eye") { previewing = true }
            Button(l.string(.resourceEditFrame), systemImage: "crop", action: adjust)
            Button(l.string(.resourceEditExport), systemImage: "square.and.arrow.up") { exporting = true }
        }
        if hasSource {
            Divider()
            Button(l.string(.remove), systemImage: "minus.circle", role: .destructive) { removing = true }
        }
    }
}
