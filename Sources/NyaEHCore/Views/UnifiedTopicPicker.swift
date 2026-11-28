import SwiftUI

struct UnifiedTopicPicker: View {
    let tab: TagCategoryTab
    let store: TagDiscoveryStore
    let translatesTags: Bool
    let localizer: AppLocalizer
    let select: (TagDisplaySummary) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let tags = store.catalog.tagSummaries(for: tab, isTagTranslationEnabled: translatesTags)
        let matches = TagSummarySearch.filtered(tags, query: query)
        VStack(alignment: .leading, spacing: 12) {
            Text(localizer.string(tab == .parody ? .unifiedTopicFromWork : .unifiedTopicFromCharacter))
                .font(.title2.bold())
            TextField(localizer.string(.tagCategorySearchPlaceholder), text: $query)
                .accessibilityIdentifier("unified.chooser.search")
                .onSubmit { if matches.count == 1 { select(matches[0]) } }
            List(matches) { tag in
                Button { select(tag) } label: {
                    HStack {
                        Text(tag.displayText)
                        if tag.displayText != tag.name {
                            Text(tag.name).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("unified.pick.\(tag.id)")
            }
            .overlay {
                if matches.isEmpty {
                    if store.catalog.isLoadingTagSummaries(for: .work, isTagTranslationEnabled: translatesTags) {
                        ProgressView()
                    } else if let error = store.catalog.tagSummaryError(for: .work, isTagTranslationEnabled: translatesTags) {
                        VStack {
                            Text(error)
                            Button(localizer.string(.characterTopicRetry)) {
                                store.catalog.reloadTagSummaries(for: .work, isTagTranslationEnabled: translatesTags)
                            }
                        }
                    } else {
                        Text(localizer.string(.tagSearchNoResults)).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Spacer()
                Button(localizer.string(.cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
        .task(id: translatesTags) {
            store.catalog.loadTagSummaries(for: .work, isTagTranslationEnabled: translatesTags)
        }
    }
}
