import SwiftUI

struct SearchDateFilterButton: View {
    let applied: SearchDateRange?
    let localizer: AppLocalizer
    let height: CGFloat
    let onApply: (SearchDateRange?) -> Void

    @State private var expanded: Bool
    @State private var field: SearchDateField
    @State private var from: String
    @State private var through: String
    @State private var error: L10nKey?
    @State private var calendar: Endpoint?
    @FocusState private var focused: Endpoint?

    private enum Endpoint: String { case from, through }

    // A new navigation or saved-search selection creates a new editor, even for the same dates.
    init(applied: SearchDateRange?, localizer: AppLocalizer, height: CGFloat,
         onApply: @escaping (SearchDateRange?) -> Void) {
        self.applied = applied
        self.localizer = localizer
        self.height = height
        self.onApply = onApply
        _expanded = State(initialValue: applied != nil)
        _field = State(initialValue: applied?.field ?? .posted)
        _from = State(initialValue: applied?.from?.inputText ?? "")
        _through = State(initialValue: applied?.through?.inputText ?? "")
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if expanded { calendar = nil; commit() }
                expanded.toggle()
            } label: {
                Image(systemName: "calendar")
                    .frame(width: height - 4, height: height - 4)
                    .background(.primary.opacity(applied == nil ? 0 : 0.14), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(applied?.summary(localizer) ?? localizer.string(.searchDateFilter))
            .accessibilityLabel(localizer.string(.searchDateFilter))
            .accessibilityValue(applied?.summary(localizer) ?? localizer.string(.searchDateUnbounded))
            .accessibilityIdentifier("search-date-filter")

            if expanded {
                Picker(localizer.string(.searchDateFilter), selection: $field) {
                    ForEach(SearchDateField.allCases, id: \.self) { option in
                        Text(localizer.string(option.titleKey)).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .tint(.primary)
                .fixedSize()
                .accessibilityIdentifier("search-date-type")

                endpoint(.from, text: $from, label: .searchDateFrom)
                endpoint(.through, text: $through, label: .searchDateThrough)
                if let error {
                    Image(systemName: "exclamationmark.circle")
                        .help(localizer.string(error))
                        .accessibilityLabel(localizer.string(error))
                        .accessibilityIdentifier("search-date-error")
                }
            }
        }
        .font(Font(SearchScopeMenuMetrics.font))
        .foregroundStyle(.primary)
        .padding(.leading, 2)
        .padding(.trailing, expanded ? 10 : 2)
        .frame(height: height)
        .glassEffect(.regular.interactive(), in: Capsule())
        .onChange(of: focused) { previous, _ in
            if let previous {
                if calendar == previous { calendar = nil }
                commit()
            }
        }
        .onChange(of: field) { _, _ in commit() }
        .onChange(of: applied) { _, value in
            from = value?.from?.inputText ?? ""
            through = value?.through?.inputText ?? ""
            if let value { field = value.field }
            error = nil
        }
    }

    private func endpoint(_ end: Endpoint, text: Binding<String>, label: L10nKey) -> some View {
        HStack(spacing: 4) {
            Text(localizer.string(label))
            TextField("YYYY-MM-DD", text: text)
                .textFieldStyle(.plain)
                .font(.caption.monospacedDigit())
                .frame(width: 78, height: 24)
                .padding(.horizontal, 5)
                .background(.primary.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
                .focused($focused, equals: end)
                .simultaneousGesture(TapGesture().onEnded { calendar = end })
                .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")], phases: .down) { press in
                    guard press.modifiers.isDisjoint(with: [.control, .option, .command]) else { return .ignored }
                    let backwards = press.modifiers.contains(.shift) || press.key == KeyEquivalent("\u{19}")
                    guard (end == .through && backwards) || (end == .from && !backwards) else { return .ignored }
                    calendar = nil
                    focused = backwards ? .from : .through
                    return .handled
                }
                .onKeyPress(keys: [.downArrow], phases: .down) { press in
                    guard press.modifiers == .option else { return .ignored }
                    calendar = end
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard calendar == end else { return .ignored }
                    calendar = nil
                    return .handled
                }
                .onSubmit { calendar = nil; commit() }
                .accessibilityLabel(localizer.string(label))
                .accessibilityIdentifier("search-date-" + end.rawValue)
                .anchorPreference(key: SearchCalendarAnchor.self, value: .bounds) { bounds in
                    guard calendar == end else { return nil }
                    return SearchCalendarAnchor.Presentation(bounds: bounds, endpoint: end.rawValue,
                        selected: SearchDay(input: text.wrappedValue), localizer: localizer,
                        pick: { pick($0, into: text) }, dismiss: { calendar = nil })
                }
        }
    }

    private func pick(_ date: Date, into text: Binding<String>) {
        text.wrappedValue = SearchDay(date).inputText
        calendar = nil
        commit()
    }

    private func commit() {
        let startText = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let endText = through.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = SearchDay(input: startText)
        let end = SearchDay(input: endText)
        guard (startText.isEmpty || start != nil), (endText.isEmpty || end != nil) else {
            error = .searchDateInvalid
            return
        }
        let draft = SearchDateRange(field: field, from: start, through: end)
        guard draft.isOrdered else {
            error = .searchDateOrderError
            return
        }
        from = start?.inputText ?? ""
        through = end?.inputText ?? ""
        error = nil
        let range = draft.isEmpty ? nil : draft
        if applied != range { onApply(range) }
    }
}
