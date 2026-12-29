import NoteStore
import NotionKit
import SwiftUI

/// 共有ボタンから NotionCard を選ぶと出る小さな画面（docs/editing.md 2.11）。
struct ShareSheetView: View {
    @Bindable var model: ShareModel
    let onCancel: () -> Void
    let onDone: () -> Void

    @State private var isChoosingDestination = false

    var body: some View {
        NavigationStack {
            Group {
                if model.context == nil {
                    ContentUnavailableView(
                        "NotionCard を一度開いてください", systemImage: "arrow.up.forward.app",
                        description: Text("ノートの一覧が出たら、もう一度共有してください。")
                    )
                } else {
                    form
                }
            }
            .background(Palette.page)
            .navigationTitle("NotionCard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BarSymbolButton(model.context == nil ? "閉じる" : "やめる", .close, action: onCancel)
                }
                if model.context != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        BarSymbolButton("完了", .done, action: onDone).disabled(model.isLoading)
                    }
                }
            }
            .navigationDestination(isPresented: $isChoosingDestination) {
                if let context = model.context {
                    ShareDestinationView(context: context) { destination in
                        model.destination = destination
                        isChoosingDestination = false
                    }
                }
            }
        }
        .tint(Palette.text)
        .alert("保存できませんでした", isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                destinationRow
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    content
                }
                TextField("メモを書く", text: $model.memo, axis: .vertical)
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.text)
                    .lineLimit(2...)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { tagBar }
    }

    private var destinationRow: some View {
        Button {
            Task { if await model.unlock() { isChoosingDestination = true } }
        } label: {
            HStack(spacing: 8) {
                Text("入れる先").foregroundStyle(Palette.sub)
                Spacer(minLength: 12)
                Text(destinationTitle)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.faint)
            }
            .font(.system(size: 15))
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Palette.ground, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("入れる先：\(destinationTitle)")
    }

    private var destinationTitle: String {
        switch model.destination {
        case .newNote: "新しいノート"
        case let .existing(_, title): title
        }
    }

    @ViewBuilder
    private var content: some View {
        let received = model.received
        if received.images.count == 1, let image = received.images.first {
            Image(uiImage: image.thumbnail)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, maxHeight: 180, alignment: .leading)
                .accessibilityLabel("写真")
        } else if !received.images.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(received.images) { image in
                        Image(uiImage: image.thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 104, height: 104)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("写真\(received.images.count)枚")
        }
        if received.unreadableImages > 0 {
            Text("読めない写真が\(received.unreadableImages)枚ありました。")
                .font(.system(size: 13))
                .foregroundStyle(Palette.warnAccent)
        }
        if let title = received.content.title {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(Palette.text)
                .lineLimit(3)
        }
        if let quote = received.content.quote {
            Text(quote)
                .font(.system(size: 15))
                .foregroundStyle(Palette.sub)
                .lineLimit(5)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.text).frame(width: 3) }
        }
        if let url = received.content.url {
            Text(url.absoluteString)
                .font(.system(size: 13))
                .foregroundStyle(Palette.sub)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    /// タグは新しいノートにだけ付ける。
    @ViewBuilder
    private var tagBar: some View {
        if let context = model.context, model.destination == .newNote, context.tagPropertyID != nil, !context.tags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(context.tags, id: \.name) { tag in
                        tagChip(tag)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.vertical, 8)
            .background(Palette.page)
        }
    }

    private func tagChip(_ tag: SelectOption) -> some View {
        let isOn = model.tags.contains(tag.name)
        let colors = TagColors.of(tag.color)
        return Button {
            if isOn { model.tags.remove(tag.name) } else { model.tags.insert(tag.name) }
        } label: {
            HStack(spacing: 4) {
                if isOn { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
                Text("#\(tag.name)")
            }
            .font(.system(size: 14, weight: isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? colors.foreground : Palette.sub)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(isOn ? colors.background : Palette.ground, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("#\(tag.name)")
        .accessibilityIdentifier("share-tag-\(tag.name)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 入れる先を選ぶ画面。
private struct ShareDestinationView: View {
    let context: ShareContext
    let onChoose: (SharedNote.Destination) -> Void

    @State private var query = ""

    var body: some View {
        let notes = context.notes(matching: query)
        List {
            if query.isEmpty {
                Button {
                    onChoose(.newNote)
                } label: {
                    Label("新しいノート", systemImage: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(minHeight: 36)
                }
            }
            ForEach(notes) { note in
                Button {
                    onChoose(.existing(pageID: note.id, title: note.title))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Palette.text)
                        if !note.preview.isEmpty {
                            Text(note.preview)
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.sub)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("share-note-\(note.title)")
            }
            if notes.isEmpty {
                Text("ノートが見つかりません")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.sub)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.faint)
                TextField("ノートを探す", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Palette.banner, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Palette.page)
        }
        .background(Palette.page)
        .navigationTitle("入れる先")
        .navigationBarTitleDisplayMode(.inline)
    }
}
