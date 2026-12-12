import SwiftUI

struct CoverPrivacySettings: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer
    @State private var scope = CoverPrivacyPage.home

    var body: some View {
        Section(localizer.string(.coverPrivacyGlobal)) {
            PrivacyRuleEditor(preferences: preferences, localizer: localizer, page: nil)
        }
        Section(localizer.string(.settingsPageOverrides)) {
            Picker(localizer.string(.coverPrivacyScope), selection: $scope) {
                ForEach(CoverPrivacyPage.allCases, id: \.self) { page in
                    Text(localizer.string(page.titleKey)).tag(page)
                }
            }
            .pickerStyle(.segmented)
            .setting(.settingsPageOverrides)
            PrivacyRuleEditor(preferences: preferences, localizer: localizer, page: scope)
                .id(scope)
        }
    }
}

private struct PrivacyRuleEditor: View {
    @Bindable var preferences: AppPreferences
    let localizer: AppLocalizer
    let page: CoverPrivacyPage?
    private var effective: CoverPrivacyRule { preferences.coverPrivacy.rule(for: page) }

    var body: some View {
        Picker(localizer.string(.coverPrivacyMode), selection: modeBinding) {
            if page != nil { Text(localizer.string(.coverPrivacyInherit)).tag(CoverPrivacyMode?.none) }
            ForEach(CoverPrivacyMode.allCases, id: \.self) { mode in
                Text(localizer.string(mode.titleKey)).tag(Optional(mode))
            }
        }.privacySetting(.coverPrivacyMode, page: page)
        if effective.mode == .blur || page == nil {
            let inherited = page.map { preferences.coverPrivacy[$0].strength == nil } ?? false
            if let page {
                Toggle(localizer.string(.coverPrivacyInheritStrength), isOn: Binding {
                    preferences.coverPrivacy[page].strength == nil
                } set: { inherit in
                    preferences.coverPrivacy[page].strength = inherit ? nil : effective.strength
                })
            }
            LabeledContent(localizer.string(.coverPrivacyStrength)) {
                Slider(value: Binding {
                    Double(effective.strength)
                } set: { value in
                    if let page { preferences.coverPrivacy[page].strength = Int(value.rounded()) }
                    else { preferences.coverPrivacy.global.strength = Int(value.rounded()) }
                }, in: 1...100, step: 1)
                .frame(maxWidth: 150)
                .accessibilityLabel(localizer.string(.coverPrivacyStrength))
                .disabled(inherited || effective.mode != .blur)
                Text(effective.strength, format: .number).monospacedDigit()
            }.privacySetting(.coverPrivacyStrength, page: page)
        }
        Picker(localizer.string(.coverPrivacyReveal), selection: delayChoice) {
            if page != nil { Text(localizer.string(.coverPrivacyInherit)).tag(DelayChoice.inherit) }
            Text(localizer.string(.coverPrivacyAfter)).tag(DelayChoice.after)
            Text(localizer.string(.coverPrivacyNever)).tag(DelayChoice.never)
        }.privacySetting(.coverPrivacyReveal, page: page)
        if effective.revealDelay >= 0 {
            HStack {
                Text(localizer.string(.coverPrivacySeconds))
                Spacer()
                TextField(localizer.string(.coverPrivacySeconds), value: Binding {
                    effective.revealDelay
                } set: { value in
                    guard value.isFinite, value == -1 || value >= 0,
                          value < Double(Int64.max) / 1_000_000_000 else { return }
                    setDelay(value)
                }, format: .number)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(localizer.string(.coverPrivacySeconds))
                .accessibilityIdentifier(page == nil ? "coverPrivacy.seconds" : "coverPrivacy.override.seconds")
                .multilineTextAlignment(.trailing)
                .frame(width: 72)
                .disabled(delayChoice.wrappedValue == .inherit)
            }
        }
        if let page {
            Button(localizer.string(.coverPrivacyResetPage)) {
                preferences.coverPrivacy[page] = CoverPrivacyOverride()
            }
            .disabled(preferences.coverPrivacy[page] == CoverPrivacyOverride())
        }
        LabeledContent(localizer.string(.coverPrivacyPreview)) {
            HStack(alignment: .bottom, spacing: 12) {
                ForEach([48, 100], id: \.self) { width in
                    sample(width: CGFloat(width))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(localizer.string(.coverPrivacyPreview))
                        .accessibilityIdentifier("coverPrivacy.\(page == nil ? "" : "override.")sample.\(width)")
                }
            }
        }.privacySetting(.coverPrivacyPreview, page: page)
    }

    private var modeBinding: Binding<CoverPrivacyMode?> {
        Binding {
            if let page { return preferences.coverPrivacy[page].mode }
            return preferences.coverPrivacy.global.mode
        } set: { mode in
            if let page { preferences.coverPrivacy[page].mode = mode }
            else if let mode { preferences.coverPrivacy.global.mode = mode }
        }
    }

    private enum DelayChoice: Hashable { case inherit, after, never }

    private var delayChoice: Binding<DelayChoice> {
        Binding {
            if let page, preferences.coverPrivacy[page].revealDelay == nil { return .inherit }
            return effective.revealDelay == CoverPrivacyRule.never ? .never : .after
        } set: { choice in
            switch choice {
            case .inherit:
                if let page { preferences.coverPrivacy[page].revealDelay = nil }
            case .after: setDelay(effective.revealDelay < 0 ? 1 : effective.revealDelay)
            case .never: setDelay(CoverPrivacyRule.never)
            }
        }
    }

    private func setDelay(_ value: Double) {
        if let page { preferences.coverPrivacy[page].revealDelay = value }
        else { preferences.coverPrivacy.global.revealDelay = value }
    }

    @ViewBuilder
    private func sample(width: CGFloat) -> some View {
        let height = width * 1.3
        let rule = effective
        let illustration = SettingsSampleCover()
            .frame(width: width, height: height)
            .clipShape(.rect(cornerRadius: 5))
        if rule.mode == .off {
            illustration
        } else {
            CoverPrivacySurface(context: CoverRevealContext(bookID: page?.rawValue ?? "global", path: nil, rule: rule),
                                width: width, height: height, cornerRadius: 5) { illustration }
        }
    }
}


private extension View {
    @ViewBuilder
    func privacySetting(_ key: L10nKey, page: CoverPrivacyPage?) -> some View {
        if page == nil { setting(key) } else { self }
    }
}
