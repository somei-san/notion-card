import NotionKit
import SwiftUI

/// 一覧の上のタグ（仕様4.2）。先頭は「すべて」。1つだけ選べる。
struct TagChipsBar: View {
    let options: [SelectOption]
    let selected: String?
    let onSelect: (String?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(label: "すべて", dot: Palette.text, isSelected: selected == nil) {
                    onSelect(nil)
                }
                ForEach(options, id: \.name) { option in
                    chip(label: "#\(option.name)", dot: TagColors.of(option.color).dot, isSelected: selected == option.name) {
                        // もう一度タップで解除
                        onSelect(selected == option.name ? nil : option.name)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
    }

    private func chip(label: String, dot: Color, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 8, height: 8)
                Text(label)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .foregroundStyle(isSelected ? Palette.ground : Palette.text)
            .background(isSelected ? Palette.text : Palette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Palette.cardBorder))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// オフラインのときだけ出す小さな帯（仕様4.8）。
struct OfflineBanner: View {
    let lastSyncedAt: Date?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 12, weight: .semibold))
            Text(label)
                .font(.system(size: 12))
        }
        .foregroundStyle(Palette.sub)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Palette.banner, in: Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    private var label: String {
        guard let lastSyncedAt else { return "オフライン" }
        let time = lastSyncedAt.formatted(.dateTime.hour().minute())
        return "オフライン・\(NoteListLogic.dateLabel(lastSyncedAt)) \(time) に同期"
    }
}
