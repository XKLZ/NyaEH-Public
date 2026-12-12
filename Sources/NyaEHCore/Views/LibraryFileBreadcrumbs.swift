import SwiftUI

/// Keep a contiguous suffix so the parent next to the current folder is
/// always its actual parent. The budget includes the separators and padding.
struct LibraryBreadcrumbLayout {
    let hidden: ArraySlice<String>
    let visible: ArraySlice<String>
    let width: CGFloat

    init(paths: [String], available: CGFloat, measure: (String, Bool) -> CGFloat) {
        var start = paths.endIndex
        var used: CGFloat = 20
        for index in paths.indices.reversed() {
            let leaf = index == paths.count - 1
            let next = used + (leaf ? 0 : 18) + ceil(measure(FilePath.name(paths[index]), leaf))
            if !leaf, next + (index > 0 ? 36 : 0) > available { break }
            start = index
            used = next
        }
        hidden = paths[..<start]
        visible = paths[start...]
        width = min(available, max(52, used + (start > 0 ? 36 : 0)))
    }
}

struct LibraryFileBreadcrumbs: View {
    let files: LibraryFileStore
    let width: CGFloat
    let localizer: AppLocalizer

    var body: some View {
        let layout = LibraryBreadcrumbLayout(paths: files.paths, available: width) { name, leaf in
            let font = NSFont.systemFont(ofSize: 13, weight: leaf ? .semibold : .regular)
            return (name as NSString).size(withAttributes: [.font: font]).width
        }
        let labels = (layout.hidden.isEmpty ? [] : ["…"]) + layout.visible.map(FilePath.name)
        HStack(spacing: 0) {
            if !layout.hidden.isEmpty {
                Menu {
                    ForEach(layout.hidden.reversed(), id: \.self) { path in
                        Button { files.go(path) } label: { Label(FilePath.name(path), systemImage: "folder") }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 18, height: 28)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel(localizer.string(.filesAncestors))
                .accessibilityIdentifier("file-ancestors")
                .help(localizer.string(.filesAncestors))
            }
            ForEach(layout.visible, id: \.self) { path in
                if path != files.root {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
                }
                let current = path == files.directory
                Button { files.go(path) } label: {
                    Text(verbatim: FilePath.name(path))
                        .font(.system(size: 13, weight: current ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(height: 28).contentShape(.rect)
                }
                .buttonStyle(.plain).foregroundStyle(current ? .primary : .secondary)
                .help(path)
                .modifier(FileDrop(store: files, destination: path, breadcrumb: true))
            }
            if layout.visible.isEmpty {
                Image(systemName: "folder").foregroundStyle(.secondary)
                    .accessibilityLabel(localizer.string(.libraryNotSelected))
            }
        }
        .padding(.horizontal, width < 82 ? 4 : 10)
        .frame(width: layout.width, height: 36)
        .disabled(files.editingName)
        .modifier(RootToolbarLabelMask())
        .modifier(RegisterToolbarArtwork(item: "file-path", mark: .path(labels, width: layout.width)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("file-path")
    }
}
