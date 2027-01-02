import SwiftUI

/// Only the image moves. The enclosing button owns the stable hit area.
struct DetailArtworkImage: View {
    let tag: TagDisplaySummary
    let catalog: CatalogStore
    let highlighted: Bool
    let failed: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: NSImage?

    var body: some View {
        Group {
            if tag.namespace == "character" {
                illustration
            } else {
                // Fit the hit area and heart to the logo within a fixed column.
                illustration.aspectRatio(image?.size ?? CGSize(width: 2, height: 1), contentMode: .fit)
            }
        }
        .allowsHitTesting(false)
        .task(id: tag.foregroundIdentity) {
            let key = tag.foregroundIdentity
            image = nil
            guard let path = tag.visualProfile?.foregroundAssetPath, let url = catalog.tagVisualAssetURL(relativePath: path) else {
                failed(key)
                return
            }
            let loaded = await TagVisualImageCache.shared.portraitImage(for: url, version: tag.visualProfile?.updatedAt ?? 0)
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded } else { failed(key) }
        }
    }

    private var illustration: some View {
        GeometryReader { proxy in
            if let image {
                let portrait = tag.namespace == "character"
                let placement = CharacterPortraitPlacement(profile: tag.visualProfile)
                let offset = placement.offset(in: proxy.size)
                let raised = highlighted && !reduceMotion
                let artwork = Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(placement.scale)
                    .offset(offset)
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: portrait ? .bottom : .center)
                artwork
                    .overlay {
                        if !portrait && raised {
                            LogoSweep().mask(artwork)
                        }
                    }
                    .compositingGroup()
                    .shadow(color: (scheme == .dark ? Color.white : .black).opacity(portrait ? 0.10 : 0.28),
                            radius: 1.6, y: 0.5)
                    .shadow(color: .black.opacity(raised ? 0.23 : 0.11),
                            radius: raised ? 6 : 3, y: raised ? 5 : 2)
                    .offset(y: raised ? -5 : 0)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.20), value: raised)
            }
        }
    }
}

/// Lives for one hover. Masking with the already loaded image keeps the
/// reflection off transparent pixels, the glass and the separate heart.
private struct LogoSweep: View {
    @State private var passed = false

    var body: some View {
        GeometryReader { proxy in
            LinearGradient(colors: [.clear, .white.opacity(0.56), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: proxy.size.width * 0.36, height: proxy.size.height * 1.5)
                .rotationEffect(.degrees(16))
                .offset(x: proxy.size.width * (passed ? 1.3 : -0.7), y: -proxy.size.height * 0.25)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.62)) { passed = true }
        }
    }
}

/// The book theme stays behind a single native surface, including when
/// this work has its own background in the topic browser.
struct DetailArtworkSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Group {
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Color.clear.glassEffect(.regular, in: shape)
            }
        }
        .overlay { if contrast == .increased { shape.strokeBorder(.primary.opacity(0.4)) } }
        .allowsHitTesting(false)
    }
}
