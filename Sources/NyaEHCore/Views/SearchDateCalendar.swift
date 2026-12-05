import SwiftUI

/// Resolve the field anchor above both header scroll views so the calendar is never clipped by the filter row.
struct SearchCalendarAnchor: PreferenceKey {
    struct Presentation {
        let bounds: Anchor<CGRect>
        let endpoint: String
        let selected: SearchDay?
        let localizer: AppLocalizer
        let pick: (Date) -> Void
        let dismiss: () -> Void
    }

    static var defaultValue: Presentation? { nil }
    static func reduce(value: inout Presentation?, nextValue: () -> Presentation?) {
        value = nextValue() ?? value
    }
}

struct SearchCalendarOverlay: View {
    let presentation: SearchCalendarAnchor.Presentation

    var body: some View {
        GeometryReader { proxy in
            let anchor = proxy[presentation.bounds]
            let width = min(232, proxy.size.width)
            if CGRect(origin: .zero, size: proxy.size).intersects(anchor) {
                SearchMonthCalendar(selection: presentation.selected, localizer: presentation.localizer, pick: presentation.pick)
                    .id(presentation.endpoint)
                    .padding(10)
                    .frame(width: width)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
                    .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
                    .background {
                        CharacterPeerHoverArea(onMove: { _ in }, onOutsideClick: presentation.dismiss,
                                               onResignKey: presentation.dismiss)
                    }
                    .offset(x: min(max(0, anchor.minX), proxy.size.width - width), y: anchor.maxY + 5)
            } else {
                Color.clear.onAppear(perform: presentation.dismiss)
            }
        }
    }
}

private struct SearchMonthCalendar: View {
    let selection: SearchDay?
    let localizer: AppLocalizer
    let pick: (Date) -> Void
    @State private var month: Date

    init(selection: SearchDay?, localizer: AppLocalizer, pick: @escaping (Date) -> Void) {
        self.selection = selection
        self.localizer = localizer
        self.pick = pick
        // The field seeds the visible month when opened. Paging never writes to the date draft.
        _month = State(initialValue: selection?.interval()?.start ?? .now)
    }

    private var locale: Locale {
        localizer.language.localizationIdentifier.map(Locale.init(identifier:)) ?? .current
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    var body: some View {
        let calendar = self.calendar
        let start = calendar.dateInterval(of: .month, for: month)!.start
        let firstColumn = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let length = calendar.range(of: .day, in: .month, for: start)!.count
        VStack(spacing: 5) {
            HStack {
                monthButton(-1, start: start, calendar: calendar)
                Spacer()
                Text(start, format: .dateTime.year().month(.wide).locale(locale))
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("search-calendar-month")
                Spacer()
                monthButton(1, start: start, calendar: calendar)
            }
            Grid(horizontalSpacing: 0, verticalSpacing: 2) {
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + column) % 7])
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).accessibilityHidden(true)
                    }
                }
                ForEach(0..<(firstColumn + length + 6) / 7, id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { column in
                            let number = row * 7 + column - firstColumn + 1
                            if (1...length).contains(number), let day = calendar.date(byAdding: .day, value: number - 1, to: start) {
                                let selected = SearchDay(day) == selection
                                Button { pick(day) } label: {
                                    Text(number, format: .number.locale(locale))
                                        .monospacedDigit().frame(maxWidth: .infinity, minHeight: 24)
                                        .background(.primary.opacity(selected ? 0.14 : 0), in: Capsule())
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel(day.formatted(.dateTime.year().month(.wide).day().weekday(.wide).locale(locale)))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("search-calendar-day-" + SearchDay(day).inputText)
                            } else {
                                Color.clear.frame(height: 24).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            Button(localizer.string(.shelfToday)) { pick(.now) }
                .accessibilityIdentifier("search-calendar-today")
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onChange(of: selection) { _, selected in
            if let date = selected?.interval()?.start { month = date }
        }
    }

    private func monthButton(_ step: Int, start: Date, calendar: Calendar) -> some View {
        let adjacent = calendar.date(byAdding: .month, value: step, to: start)
        return Button {
            if let adjacent { month = adjacent }
        } label: {
            Image(systemName: step < 0 ? "chevron.backward" : "chevron.forward").frame(width: 24, height: 24)
        }
        .accessibilityLabel(adjacent?.formatted(.dateTime.year().month(.wide).locale(locale)) ?? "")
        .accessibilityIdentifier(step < 0 ? "search-calendar-previous" : "search-calendar-next")
    }
}
