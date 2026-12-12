import SwiftUI

struct ReadingSettingsPane: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer

    var body: some View {
        Section {
            Picker(localizer.string(.readerLayoutMode), selection: $preferences.readerDisplayPreferences.layoutMode) {
                Text(localizer.string(.readerSinglePage)).tag(ReaderLayoutMode.singlePage)
                Text(localizer.string(.readerDoublePage)).tag(ReaderLayoutMode.doublePage)
                Text(localizer.string(.readerContinuous)).tag(ReaderLayoutMode.continuous)
            }.setting(.readerLayoutMode)

            Picker(localizer.string(.readerFitMode), selection: $preferences.readerDisplayPreferences.fitMode) {
                Text(localizer.string(.readerFitHeight)).tag(ReaderFitMode.fitHeight)
                Text(localizer.string(.readerFitWidth)).tag(ReaderFitMode.fitWidth)
                Text(localizer.string(.readerActualSize)).tag(ReaderFitMode.actualSize)
                Text(localizer.string(.readerCustomZoom)).tag(ReaderFitMode.custom)
            }.setting(.readerFitMode)

            LabeledContent(localizer.string(.readerCustomZoom)) {
                Slider(value: $preferences.readerDisplayPreferences.zoom,
                       in: ReaderDisplayPreferences.minimumZoom...ReaderDisplayPreferences.maximumZoom,
                       step: 0.05)
                    .accessibilityLabel(localizer.string(.readerCustomZoom))
                    .frame(maxWidth: 180)
                Text(preferences.readerDisplayPreferences.zoom, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(minWidth: 48)
            }
            .disabled(preferences.readerDisplayPreferences.fitMode != .custom)
            .setting(.readerCustomZoom)
            Toggle(localizer.string(.readerShowThumbnails), isOn: $preferences.readerDisplayPreferences.showsThumbnails)
                .setting(.readerShowThumbnails)
        } header: {
            Text(localizer.string(.settingsReader))
        } footer: {
            Text(localizer.string(.settingsNextWindow))
        }
        Section(localizer.string(.settingsDetailPreview)) {
            Picker(localizer.string(.readerInitialLoadLimit), selection: $preferences.readerInitialLoadLimit) {
                ForEach(AppPreferences.readerInitialLoadLimitValues, id: \.self) { n in
                    Text(n == 0 ? localizer.string(.unlimited) : localizer.bookPageCount(n)).tag(n)
                }
            }.setting(.readerInitialLoadLimit)
            Picker(localizer.string(.readerHoverPreviewDelay), selection: $preferences.readerHoverPreviewDelayMilliseconds) {
                ForEach(AppPreferences.readerHoverPreviewDelayValues, id: \.self) { n in
                    Text("\(n) ms").tag(n)
                }
            }.setting(.readerHoverPreviewDelay)
        }
    }
}
