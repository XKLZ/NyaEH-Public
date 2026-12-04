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
                if expanded { commit() }
                expanded.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                    Text(localizer.string(.searchDateFilter))
                    Image(systemName: expanded ? "chevron.left" : "chevron.right").imageScale(.small)
                }
                .padding(.horizontal, 10)
                .frame(height: height - 4)
                .background(.primary.opacity(applied == nil ? 0 : 0.14), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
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
            if previous != nil { commit() }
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
            HStack(spacing: 2) {
                TextField("YYYY-MM-DD", text: text)
                    .textFieldStyle(.plain)
                    .font(.caption.monospacedDigit())
                    .frame(width: 78)
                    .focused($focused, equals: end)
                    .onSubmit { commit() }
                    .accessibilityLabel(localizer.string(label))
                    .accessibilityIdentifier("search-date-" + end.rawValue)
                Button {
                    calendar = end
                } label: {
                    Image(systemName: "calendar").frame(width: 20, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localizer.string(label) + " · " + localizer.string(.searchDateFilter))
                .accessibilityIdentifier("search-calendar-" + end.rawValue)
                .popover(isPresented: Binding(get: { calendar == end }, set: { if !$0 { calendar = nil } })) {
                    VStack {
                        DatePicker(localizer.string(label), selection: Binding(
                            get: { SearchDay(input: text.wrappedValue)?.interval()?.start ?? .now },
                            set: { pick($0, into: text) }
                        ), displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        Button(localizer.string(.shelfToday)) { pick(.now, into: text) }
                            .accessibilityIdentifier("search-calendar-today")
                    }
                    .padding(8)
                }
            }
            .padding(.horizontal, 5)
            .background(.primary.opacity(0.07), in: Capsule())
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
