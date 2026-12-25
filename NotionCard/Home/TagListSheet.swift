import NotionKit
import SwiftUI

/// S12 タグの一覧（issue #40・#62）。全部のタグを折り返して並べ、押したタグで絞り込む。
/// 「並べ替え」で、Notionのタグの並びも変えられる（issue #64）。
struct TagListSheet: View {
    let options: [SelectOption]
    /// タグごとのノートの数
    let counts: [String: Int]
    let totalCount: Int
    let selected: String?
    /// Notionの並びのタグ。`options` は「最近選んだ順」のことがあるので分ける
    let notionOrder: [SelectOption]
    let onSelect: (String?) -> Void
    let onReorder: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    /// 並べ替えている途中のタグ。nil は並べ替えていないとき
    @State private var reordering: [SelectOption]?

    var body: some View {
        NavigationStack {
            Group {
                if reordering != nil { reorderList } else { chips }
            }
            .background(Palette.ground)
            .navigationTitle(reordering == nil ? "タグ" : "タグを並べる")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents(reordering == nil ? [.medium, .large] : [.large])
        // 並べ替えの途中で、下に払ってうっかり捨てないようにする
        .interactiveDismissDisabled(reordering != nil)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let reordering {
            ToolbarItem(placement: .cancellationAction) {
                Button("キャンセル") { self.reordering = nil }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完了") {
                    if reordering != notionOrder { onReorder(reordering.map(\.name)) }
                    dismiss()
                }
            }
        } else {
            if notionOrder.count > 1 {
                ToolbarItem(placement: .cancellationAction) {
                    Button("並べ替え") { reordering = notionOrder }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
            }
        }
    }

    /// 右の持ち手をつまんで動かす。「完了」でまとめてNotionへ送る。
    private var reorderList: some View {
        List {
            Section {
                ForEach(reordering ?? [], id: \.name) { option in
                    Text("#\(option.name)")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TagColors.of(option.color).foreground)
                        .lineLimit(1)
                        .frame(minHeight: 32)
                }
                .onMove { source, destination in
                    reordering?.move(fromOffsets: source, toOffset: destination)
                }
            } footer: {
                Text("Notionのタグの並びも変わります。")
            }
        }
        .scrollContentBackground(.hidden)
        .modifier(ProbeEditMode())
    }

    private var chips: some View {
        ScrollView {
            FlowLayout(spacing: 10) {
                chip("すべて", count: totalCount, colors: TagColors.of(.default), isSelected: selected == nil) {
                    onSelect(nil)
                }
                ForEach(options, id: \.name) { option in
                    chip(
                        "#\(option.name)", count: counts[option.name] ?? 0,
                        colors: TagColors.of(option.color), isSelected: selected == option.name
                    ) {
                        onSelect(option.name)
                    }
                }
            }
            .padding(20)
        }
    }

    private func chip(
        _ label: String, count: Int, colors: TagColors, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                    // 長い名前でも画面からはみ出さないようにする
                    .frame(maxWidth: 220)
                Text(count.formatted())
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .opacity(0.7)
            }
            .foregroundStyle(isSelected ? Palette.ground : colors.foreground)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(isSelected ? Palette.text : colors.background, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)、\(count)件")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// 試すためだけのもの
private struct ProbeEditMode: ViewModifier {
    @State private var mode = EditMode.active
    func body(content: Content) -> some View {
        switch ProcessInfo.processInfo.environment["PROBE_MODE"] {
        case "binding": content.environment(\.editMode, $mode)
        case "none": content
        default: content.environment(\.editMode, .constant(.active))
        }
    }
}
