import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Local to one development sheet. Only downsampled pixels survive the file access scope.
struct ColorLabInput: Sendable {
    let id = UUID()
    let images: [CGImage]
    let source: ArtworkSource

    static func files(_ urls: [URL]) throws -> Self {
        let images = try urls.prefix(9).map { url in
            try Task.checkCancellation()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = ArtworkColorEngine.displayImage(source, maximumSize: 512)
            else { throw CocoaError(.fileReadCorruptFile) }
            return image
        }
        return Self(images: images, source: images.count > 1 ? .wall : .cover)
    }
}

enum ColorLabSample: Int, CaseIterable, Sendable {
    case cover, white, logo, portrait, scenery, gray, wall
    var title: L10nKey {
        [.artCover, .artWhite, .artLogo, .artPortrait, .artScenery, .artGray, .artWall][rawValue]
    }
    var source: ArtworkSource {
        switch self {
        case .logo: .logo
        case .portrait: .portrait
        case .scenery: .background
        case .wall: .wall
        default: .cover
        }
    }

    func input() -> ColorLabInput {
        let samples: [Self] = self == .wall ? [.cover, .white, .scenery, .gray, .portrait, .cover] : [self]
        return .init(images: samples.compactMap { $0.render() }, source: source)
    }

    private func render() -> CGImage? {
        let wide = self == .scenery || self == .logo
        let width = wide ? 400 : 256, height = wide ? 240 : 352
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func ink(_ rgb: Int) {
            ctx.setFillColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                             blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        func disc(_ x: Int, _ y: Int, _ r: Int, _ color: Int) {
            ink(color)
            ctx.fillEllipse(in: CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r))
        }
        func bar(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Int) {
            ink(color)
            ctx.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        switch self {
        case .logo:
            for i in 0..<4 {
                disc(108+i*62, 120, 54, [0x7D40E8, 0x9354F8, 0xFF5799, 0xFC784A][i])
                disc(108+i*62, 120, 17, 0xFFFFFF)
            }
        case .portrait:
            disc(128, 239, 82, 0x413054)
            disc(132, 230, 64, 0xFFD4B1)
            disc(128, 103, 93, 0x11A593)
            bar(47, 36, 162, 20, 0x193D59)
        case .white:
            bar(0, 0, width, height, 0xFFFFFF)
            disc(128, 178, 69, 0x1776F9)
            disc(142, 195, 47, 0xFFFFFF)
            bar(30, 316, 76, 7, 0xFF1645)
        case .scenery:
            bar(0, 0, width, height, 0xFFA250)
            disc(255, 133, 78, 0xFFF3A0)
            disc(43, -143, 281, 0xB53D74)
            disc(395, -161, 274, 0x503679)
            bar(0, 0, width, 52, 0x362658)
        default:
            let gray = self == .gray
            bar(0, 0, width, height, gray ? 0xBBBBBB : 0x2140B2)
            disc(126, 196, 116, gray ? 0xEEEEEE : 0xFFE578)
            disc(201, 99, 128, gray ? 0x676767 : 0xE93F65)
            for i in 0..<4 { bar(22, 23+i*12, 98+i*12, 5, 0xFFFFFF) }
        }
        return ctx.makeImage()
    }
}

private struct ColorLabResult: Sendable {
    let palette: ArtworkPalette
    let legacyCover: String?
    let legacyTopic: ArtworkPalette?
    let duration: Double

    static func measure(_ input: ColorLabInput, weight: Double) throws -> Self {
        let start = ContinuousClock.now
        guard let palette = ArtworkColorEngine.analyze(input.images, source: input.source, colorWeight: weight)
        else { throw CocoaError(.fileReadCorruptFile) }
        let elapsed = start.duration(to: .now).components
        try Task.checkCancellation()
        let covers = input.images.enumerated().map { index, image in
            LoadedCoverState(image: NSImage(cgImage: image, size: .zero), path: String(index), pixelBucket: 512)
        }
        let first = covers[0].image
        return .init(palette: palette, legacyCover: LegacyArtworkReference.themeColor(from: first)?.nyaehHexString,
                     legacyTopic: input.source == .wall ? LegacyArtworkReference.coverPalette(from: covers)
                         : LegacyArtworkReference.palette(from: first),
                     duration: Double(elapsed.seconds)*1000 + Double(elapsed.attoseconds)/1e15)
    }
}

struct DevelopmentColorLab: View {
    let localizer: AppLocalizer
    @Environment(\.dismiss) private var dismiss
    @State private var input = ColorLabSample.cover.input()
    @State private var style: ArtworkStyle

    // Each presentation intentionally starts a new, independent experiment.
    init(localizer: AppLocalizer, initialStyle: ArtworkStyle = .vivid) {
        self.localizer = localizer
        _style = State(initialValue: initialStyle)
    }
    @State private var usage = ArtworkUsage.topic
    @State private var tuning = ArtworkTuning()
    @State private var result: ColorLabResult?
    @State private var samples: [Double: ColorLabResult] = [:]
    @State private var hit = false
    @State private var failed = false
    @State private var importing = false
    @State private var files: [URL] = []
    @State private var copied = false

    private struct Request: Equatable {
        let id: UUID
        let weight: Double
    }
    private var request: Request { Request(id: input.id, weight: tuning.colorWeight) }
    private func l(_ key: L10nKey) -> String { localizer.string(key) }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Label(l(.artLab), systemImage: "paintpalette").font(.title2.bold())
                Spacer()
                Menu(l(.artSample)) {
                    ForEach(ColorLabSample.allCases, id: \.self) { sample in
                        Button(l(sample.title)) { files = []; select(sample.input()) }
                    }
                }.fixedSize().accessibilityIdentifier("colors.samples")
                Button(l(.artOpen)) { importing = true }
                Button(l(.close)) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    imagePanel
                    if let result {
                        Text(l(.artCandidates)).font(.headline)
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(result.palette.candidates.prefix(5), id: \.hex) { candidate in
                                HStack {
                                    swatch(candidate.hex)
                                    Spacer()
                                    Text(candidate.coverage, format: .percent.precision(.fractionLength(1)))
                                    Text(candidate.score, format: .number.precision(.fractionLength(2)))
                                        .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                                }
                            }
                        }.font(.caption.monospacedDigit())
                        Text(l(hit ? .artHit : .artMiss) + " · " + String(format: "%.2f ms", result.duration))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if failed { Text(l(.artInvalid)).foregroundStyle(.red) }
                    Spacer(minLength: 0)
                }.frame(width: 224)
                VStack(spacing: 12) {
                    HStack {
                        Picker(l(.artStyle), selection: $style) {
                            ForEach(ArtworkStyle.allCases, id: \.self) { Text(l($0.title)).tag($0) }
                        }.fixedSize().accessibilityIdentifier("colors.style")
                        Spacer(minLength: 10)
                        Picker(l(.artTopic), selection: $usage) {
                            Text(l(.home)).tag(ArtworkUsage.home)
                            Text(l(.details)).tag(ArtworkUsage.detail)
                            Text(l(.artTopic)).tag(ArtworkUsage.topic)
                        }.fixedSize().accessibilityIdentifier("colors.usage")
                    }.pickerStyle(.segmented).labelsHidden()
                    if let result {
                        comparison(result, scheme: .light)
                        comparison(result, scheme: .dark)
                        HStack {
                            Text(l(.artFinal)).font(.headline)
                            Spacer()
                            ForEach(Array(result.palette.sourceHexColors.enumerated()), id: \.offset) { _, hex in
                                swatch(hex)
                            }
                        }
                    } else {
                        Spacer()
                        if !failed { ProgressView() }
                        Spacer()
                    }
                }
            }
            Divider()
            Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    slider(.artWeight, value: $tuning.colorWeight, range: 0...2)
                    slider(.artChroma, value: $tuning.chroma, range: 0...2)
                }
                GridRow {
                    slider(.artLightness, value: $tuning.lightness, range: -0.2...0.2)
                    slider(.artStrength, value: $tuning.strength, range: 0...1.3)
                }
            }
            HStack {
                Button(l(.cardRestoreDefaults)) { tuning = .init(); style = .vivid; usage = .topic }
                    .accessibilityIdentifier("colors.reset")
                Spacer()
                Button(l(copied ? .artCopied : .artCopy)) { copyParameters() }
            }
        }
        .padding(22).frame(width: 864, height: 660)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: true) { selection in
            if let urls = try? selection.get() { files = Array(urls.prefix(9)) }
        }
        .task(id: files) {
            guard !files.isEmpty else { return }
            let urls = files
            do {
                let value = try await Task.detached { try ColorLabInput.files(urls) }.cancellableValue
                guard !Task.isCancelled, urls == files else { return }
                select(value)
            } catch { if !Task.isCancelled { failed = true } }
            if !Task.isCancelled { files = [] }
        }
        .task(id: request) { await analyze() }
        .onChange(of: tuning) { copied = false }
        .onChange(of: style) { copied = false }
        .onChange(of: usage) { copied = false }
    }

    private var imagePanel: some View {
        VStack(spacing: 8) {
            if input.images.count == 1 {
                Picker(l(.artSample), selection: Binding(get: { input.source }, set: { source in
                    select(ColorLabInput(images: input.images, source: source))
                })) {
                    Text(l(.artCover)).tag(ArtworkSource.cover)
                    Text(l(.artLogo)).tag(ArtworkSource.logo)
                    Text(l(.artPortrait)).tag(ArtworkSource.portrait)
                    Text(l(.artScenery)).tag(ArtworkSource.background)
                }.labelsHidden()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: input.images.count == 1 ? 1 : 3), spacing: 3) {
                ForEach(input.images.indices, id: \.self) { index in
                    Image(decorative: input.images[index], scale: 1).resizable().scaledToFit()
                        .frame(height: input.images.count == 1 ? 148 : 48)
                }
            }.frame(height: 150)
            Text(l(.artDrop)).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            files = Array(urls.prefix(9))
            return true
        }
    }

    private func select(_ value: ColorLabInput) {
        input = value
        samples.removeAll()
        result = nil
        copied = false
        failed = false
    }

    private func analyze() async {
        let key = request, value = input
        failed = false
        if let existing = samples[key.weight] {
            result = existing
            hit = true
            return
        }
        do {
            if result != nil { try await Task.sleep(for: .milliseconds(80)) }
            let fresh = try await Task.detached(priority: .userInitiated) {
                try ColorLabResult.measure(value, weight: key.weight)
            }.cancellableValue
            guard !Task.isCancelled, key == request else { return }
            samples[key.weight] = fresh
            result = fresh
            hit = false
        } catch {
            guard !Task.isCancelled, key == request else { return }
            result = nil
            failed = true
        }
    }

    private func comparison(_ result: ColorLabResult, scheme: ColorScheme) -> some View {
        let theme = ArtworkThemeResolver.theme(result.palette, style: style, scheme: scheme, usage: usage, tuning: tuning)
        let old = usage == .topic ? result.legacyTopic?.primary : result.legacyCover
        return HStack(spacing: 10) {
            preview(scheme, label: .artPrevious, primary: old) {
                legacy(result, scheme)
            }
            preview(scheme, label: .artCurrent, primary: theme.primary.nyaehHexString, theme: theme) {
                ArtworkBackdrop(theme: theme, usage: usage)
            }
        }
        .environment(\.colorScheme, scheme)
    }

    private func preview(_ scheme: ColorScheme, label: L10nKey, primary: String?, theme: ArtworkTheme? = nil,
                         @ViewBuilder background: () -> some View) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Image(systemName: scheme == .light ? "sun.max.fill" : "moon.fill")
                Text(l(label)).font(.headline)
                Spacer()
                if let theme {
                    HStack(spacing: 5) {
                        ForEach([theme.primary, theme.secondary, theme.accent].indices, id: \.self) { index in
                            let color = [theme.primary, theme.secondary, theme.accent][index]
                            Circle().fill(Color(nsColor: color))
                                .overlay { Circle().strokeBorder(.white.opacity(0.5)) }
                                .frame(width: 18, height: 18)
                                .help(color.nyaehHexString)
                        }
                    }.accessibilityLabel(l(.artTint))
                }
            }
            Spacer()
            Text(primary ?? "—").font(.system(.body, design: .monospaced).bold())
            Text(l(usage == .home ? .home : usage == .detail ? .details : .artTopic)).font(.callout)
        }
        .padding(15).frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(scheme == .light ? Color.black : .white)
        .background { background() }
        .clipShape(.rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.2)) }
    }

    @ViewBuilder
    private func legacy(_ result: ColorLabResult, _ scheme: ColorScheme) -> some View {
        let base = scheme == .light ? Color.white : Color(white: 0.075)
        if usage == .topic, let old = result.legacyTopic {
            let colors = old.sourceHexColors.compactMap(NSColor.nyaehColor(hex:)).map {
                Color(nsColor: LegacyArtworkReference.adaptedColor($0, colorScheme: scheme))
            }
            MeshGradient(width: 3, height: 3, points: [
                .init(0,0), .init(0.48,0), .init(1,0), .init(0,0.46), .init(0.54,0.4), .init(1,0.52),
                .init(0,1), .init(0.52,1), .init(1,1)
            ], colors: [colors[0], colors[1], base, colors[2], colors[0], colors[1], base, colors[2], colors[0]])
        } else {
            let color = Color(nsColor: result.legacyCover.flatMap(NSColor.nyaehColor(hex:)) ?? .controlAccentColor)
            base.overlay {
                LinearGradient(colors: [color.opacity(usage == .home ? (scheme == .dark ? 0.56 : 0.46) : 0.26),
                                        color.opacity(usage == .home ? 0.16 : 0.08), .clear],
                               startPoint: usage == .home ? .leading : .topLeading,
                               endPoint: usage == .home ? .trailing : .bottomTrailing)
            }
        }
    }

    private func swatch(_ hex: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(Color(nsColor: NSColor.nyaehColor(hex: hex) ?? .clear))
                .overlay { Circle().strokeBorder(.secondary.opacity(0.25)) }.frame(width: 18, height: 18)
            Text(hex).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
    }

    private func slider(_ key: L10nKey, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(l(key)).frame(minWidth: 84, alignment: .leading)
            Slider(value: value, in: range, step: 0.01).accessibilityLabel(l(key))
            Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
                .monospacedDigit().frame(width: 45, alignment: .trailing)
        }
    }

    private func copyParameters() {
        let parameters = """
        style=\(style.rawValue) usage=\(usage) source=\(input.source.rawValue)
        colorWeight=\(tuning.colorWeight) chroma=\(tuning.chroma) lightness=\(tuning.lightness) strength=\(tuning.strength)
        \(result?.palette.sourceHexColors.joined(separator: " ") ?? "")
        """
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(parameters, forType: .string)
    }
}
