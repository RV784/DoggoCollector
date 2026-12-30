//
//  SettingsComponents.swift
//  DoggoCollector
//
//  The pieces Settings is built from: white cards on the living background,
//  with the same tinted icon tiles the dossier uses.
//

import SwiftUI

/// A titled card. Draws the line between its rows itself, so a row that isn't
/// there leaves no stray line.
struct SettingsCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DoggoSpacing.sm) {
            if let title {
                Text(title.uppercased())
                    .font(DoggoTextStyle.eyebrow)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .padding(.leading, DoggoSpacing.lg)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle().fill(DoggoColor.chipCream).frame(height: 1)
                                .padding(.leading, DoggoSpacing.lg + SettingsIcon.size + DoggoSpacing.md)
                        }
                        row
                    }
                }
            }
            .background(DoggoColor.cardWhite)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            if let footer {
                Text(footer)
                    .font(DoggoTextStyle.caption)
                    .foregroundStyle(DoggoColor.inkMuted)
                    .padding(.horizontal, DoggoSpacing.lg)
            }
        }
    }
}

struct SettingsIcon: View {
    static let size: CGFloat = 36

    let name: String
    let fg: Color
    let bg: Color

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(fg)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: Self.size, height: Self.size)
            .background(bg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Icon, title and an optional line under it, with anything at the end.
struct SettingsRow<Trailing: View>: View {
    let icon: SettingsIcon
    let title: String
    var caption: String? = nil
    var titleColor: Color = DoggoColor.ink
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: DoggoSpacing.md) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DoggoTextStyle.bodySemibold)
                    .foregroundStyle(titleColor)
                    .contentTransition(.interpolate)
                if let caption {
                    Text(caption)
                        .font(DoggoTextStyle.caption)
                        .foregroundStyle(DoggoColor.inkMuted)
                        .contentTransition(.interpolate)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, DoggoSpacing.lg)
        .padding(.vertical, DoggoSpacing.md)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(icon: SettingsIcon, title: String, caption: String? = nil, titleColor: Color = DoggoColor.ink) {
        self.init(icon: icon, title: title, caption: caption, titleColor: titleColor) { EmptyView() }
    }
}

struct SettingsToggleRow: View {
    let icon: SettingsIcon
    let title: String
    let caption: String
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(icon: icon, title: title, caption: caption) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(DoggoColor.marigold)
                .accessibilityHint(caption)
        }
    }
}

/// The value and chevron at the end of a row that opens something.
struct SettingsDisclosure: View {
    var value: String? = nil

    var body: some View {
        HStack(spacing: DoggoSpacing.sm) {
            if let value {
                Text(value).font(DoggoTextStyle.bodyRegular)
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
        }
        .foregroundStyle(DoggoColor.inkMuted)
    }
}

/// Tints the row while it's pressed, edge to edge inside its card.
struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? DoggoColor.sheetCream : .clear)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
