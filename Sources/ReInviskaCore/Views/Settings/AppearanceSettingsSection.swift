import SwiftUI

struct AppearanceSettingsSection: View {
    @Bindable var model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section(localized("Appearance")) {
            Picker(localized("Theme"), selection: $model.preferences.appearance) {
                ForEach(AppAppearance.allCases) { appearance in
                    Text(appearance.displayName).tag(appearance)
                }
            }
            .pickerStyle(.segmented)

            Picker(localized("Track Info"), selection: $model.preferences.trackDisplayDensity) {
                Text(localized("Compact")).tag(TrackDisplayDensity.compact)
                Text(localized("Detailed")).tag(TrackDisplayDensity.detailed)
            }
            .pickerStyle(.segmented)

            LabeledContent(localized("Accent color")) {
                AccentColorSwatchPicker(selection: $model.preferences.accentColor)
            }

            VStack(alignment: .leading, spacing: 10) {
                Picker(localized("Progress Style"), selection: $model.preferences.progressBarStyle) {
                    ForEach(ProgressBarStyle.allCases) { style in
                        Text(style == .modern ? localized("Modern") : localized("Classic")).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.isExtracting)

                if model.isExtracting {
                    Text(localized("You can change the progress style when extraction finishes."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if model.preferences.progressBarStyle == .modern {
                    ModernDismissOptions(model: model)
                        .transition(reduceMotion ? .opacity : .offset(y: -6).combined(with: .opacity))
                }
            }
            .animation(ThemeMotion.progressTray(reduceMotion: reduceMotion), value: model.preferences.progressBarStyle)
        }
    }
}

private struct ModernDismissOptions: View {
    let model: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            // Swift 6.3.3 crashes in IRGen when these Binding setters use direct method references.
            Toggle(localized("Manual dismiss only"), isOn: Binding(
                get: { model.preferences.modernProgressManualDismissOnly },
                set: { model.setModernProgressManualDismissOnly($0) }
            ))

            VStack(alignment: .leading, spacing: 10) {
                delayRow
                Toggle(localized("Dismiss when clicking outside progress area"), isOn: Binding(
                    get: { model.preferences.modernProgressDismissOnClickOutside },
                    set: { model.setModernProgressDismissOnClickOutside($0) }
                ))
                Toggle(localized("Dismiss when adding new files"), isOn: Binding(
                    get: { model.preferences.modernProgressDismissOnAddFiles },
                    set: { model.setModernProgressDismissOnAddFiles($0) }
                ))
            }
            .disabled(model.preferences.modernProgressManualDismissOnly)
            .opacity(model.preferences.modernProgressManualDismissOnly ? 0.6 : 1)

            Text(localized("Hover over the tray to pause the timer. Errors and cancellations stay visible until you dismiss them."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.switch)
    }

    private var delayRow: some View {
        let range = ExtractionPreferences.modernProgressDismissDelayRange
        let seconds = model.preferences.modernProgressDismissDelaySeconds
        return HStack(spacing: 8) {
            Text(localized("Dismiss after delay")).font(.body)
            Spacer()
            Slider(value: Binding(
                get: { Double(model.preferences.modernProgressDismissDelaySeconds) },
                set: { model.setModernProgressDismissDelaySeconds(Int($0.rounded())) }
            ), in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                Text(localized("Dismissal delay"))
            }
            .labelsHidden()
            .frame(maxWidth: 180)
            .accessibilityValue("\(seconds) seconds")
            .disabled(!model.preferences.modernProgressDismissAfterDelay)

            Text("\(seconds)s")
                .font(.body)
                .monospacedDigit()
                .frame(minWidth: 30, alignment: .trailing)
                .foregroundStyle(.secondary)
            Toggle(localized("Dismiss after delay"), isOn: Binding(
                get: { model.preferences.modernProgressDismissAfterDelay },
                set: { model.setModernProgressDismissAfterDelay($0) }
            ))
            .labelsHidden()
        }
    }
}

// MARK: - Accent Color Swatches

/// System Settings-style row of accent swatches; the selected one carries a ring and its name.
private struct AccentColorSwatchPicker: View {
    @Binding var selection: AppAccentColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppAccentColor.allCases) { accent in
                swatch(for: accent)
            }

            Text(selection.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 56, alignment: .leading)
        }
        .animation(ThemeMotion.valueChange(reduceMotion: reduceMotion), value: selection)
    }

    private func swatch(for accent: AppAccentColor) -> some View {
        let isSelected = accent == selection
        return Button {
            selection = accent
        } label: {
            Circle()
                .fill(accent.swatchStyle)
                .frame(width: 16, height: 16)
                .overlay {
                    Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5)
                }
                .padding(3)
                .overlay {
                    Circle()
                        .strokeBorder(accent.swatchStyle, lineWidth: 2)
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(accent.displayName)
        .accessibilityLabel(accent.displayName)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
