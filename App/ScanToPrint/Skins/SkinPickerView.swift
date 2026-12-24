// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// One small screen, three real previews, tap to change, remembered
/// (BRIEF.md "Look"). Same layout and words in every skin; only colours,
/// type, corner radius, light and object material differ. A skin is one
/// JSON file in Skins/ - "Make your own skin in 10 minutes" in the README.
struct SkinPickerView: View {
    @Environment(AppModel.self) private var model

    private let letters = ["A", "B", "C"]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForEach(letters, id: \.self) { letter in
                    if let loaded = LoadedSkin.named(letter) {
                        SkinPreviewCard(letter: letter, loaded: loaded,
                                        isCurrent: model.skinChoice == letter)
                            .onTapGesture {
                                withAnimation { model.skinChoice = letter }
                            }
                    }
                }
                Text(t("Tap a skin to use it. A skin that is hard to read is refused, and skin A is shown."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .padding()
        }
        .background(model.skin.backgroundColor)
        .navigationTitle(t("Skins"))
    }
}

/// A real preview: the actual colours, radius and font of that skin
/// painting a miniature of the answer screen.
struct SkinPreviewCard: View {
    let letter: String
    let loaded: LoadedSkin
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: loaded.skin.name)
                    .font(.headline)
                    .foregroundStyle(loaded.textColor)
                Spacer()
                if isCurrent { Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(loaded.accentColor) }
                if !loaded.refusedReasons.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(LoadedSkin.closedByToolAmber)
                }
            }
            // Miniature answer screen in this skin's own colours.
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: loaded.cornerRadius / 2)
                    .fill(loaded.surfaceColor)
                    .frame(width: 72, height: 72)
                    .overlay(Image(systemName: "cube.fill")
                        .font(.title)
                        .foregroundStyle(loaded.textColor.opacity(0.6)))
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("Enough to print"))
                        .font(.subheadline.bold())
                        .foregroundStyle(loaded.textColor)
                    Text(t("%lld usable pictures", 82))
                        .font(.caption2)
                        .foregroundStyle(loaded.textColor.opacity(0.7))
                    Text(t("Print"))
                        .font(.caption.bold())
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(loaded.accentColor, in: Capsule())
                        .foregroundStyle(loaded.accentTextColor)
                }
                Spacer()
            }
            if !loaded.refusedReasons.isEmpty {
                Text(t("This skin cannot be used, so skin A is shown. (%@)", loaded.refusedReasons.joined(separator: "; ")))
                    .font(.caption2)
                    .foregroundStyle(LoadedSkin.closedByToolAmber)
            }
        }
        .padding()
        .background(loaded.backgroundColor,
                    in: RoundedRectangle(cornerRadius: loaded.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: loaded.cornerRadius)
            .strokeBorder(isCurrent ? loaded.accentColor : .clear, lineWidth: 3))
    }
}
