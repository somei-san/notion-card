import NoteStore
import NotionKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// S3 全文（仕様4.6）兼 S10 編集（docs/editing.md 2.2）。
///
/// 読む画面と書く画面を分けない（モードレス）。書けるブロックは文字をタップすればそのまま書ける。
/// 書いた内容はすぐ端末に残し、書くのが3秒止まったら裏でNotionへ送る。
/// 書けないブロック（装飾つき、画像、表など）は今まで通りの表示のまま。
struct NoteDetailView: View {
    let note: NoteSummary
    let tagPropertyID: String?
    /// タグを押したとき：この画面を閉じて、そのタグの一覧を出す
    var onOpenTag: (String) -> Void = { _ in }
    /// 一覧の＋から開いたとき：本文の1行目にカーソルを置いて始める（docs/editing.md 2.1）
    var startsWriting = false

    @Environment(AppModel.self) private var model
    @Environment(NetworkMonitor.self) private var network
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var blocks: [StoredBlock]?
    @State private var lines: [EditLine] = []
    @State private var pendingIDs: Set<String> = []
    @State private var notice: String?
    @State private var titleDraft = ""
    @State private var focusedID: String?
    @State private var cursorRequest: LineTextView.CursorRequest?
    /// 書いている間に同期などで本文が変わったら、キーボードを閉じてから読み直す（docs/editing.md 3.4）
    @State private var reloadWhenDone = false
    @State private var chain = EditChain()
    @State private var resolvedPageID: String?
    @State private var didStartWriting = false
    /// Notionを優先したときに残した自分の文章（docs/editing.md 3.3）
    @State private var kept: [KeptEdit] = []
    @State private var isShowingKept = false
    /// 打っている途中の `#タグ`（行のID と範囲）
    @State private var tagQuery: (lineID: String, query: HashtagQuery)?
    @State private var isShowingTagPicker = false
    /// チェック済みを下にまとめるか。本文を読み直したときと、チェックを押したときに決め直す（文字を打っている間に行が飛ばないように）
    @State private var groupsChecked = false
    /// チェックリスト専用の表示にするか（issue #55）。書いている間は決め直さない
    @State private var isChecklist = false
    /// 専用の表示で見せない空の行。書いている間に空になった行は入れない（書いている行が消えないように）
    @State private var hiddenIDs: Set<String> = []
    /// 「＋」や本文の下を押して出した、まだ何も書いていない行の種類（ToDoか段落）。出していなければ nil。キーボードを閉じたら消す
    @State private var blankKind: EditableBlock.Kind?
    /// その行のID。文字を書いたら、そのまま本文の行のIDになる
    @State private var blankID = NoteStore.newLocalID()
    /// 押したばかりのチェック（書けない行のToDo用）。端末から読み直すまで、押した後の値を見せる
    @State private var justToggled: [String: Bool] = [:]
    /// 開いてからチェックを変えた項目。閉じるときにNotionの本文でも移す（issue #59）。元に戻したら外す
    @State private var toggledIDs: Set<String> = []
    @State private var isCheckedExpanded = true
    /// つまんで動かしている途中（issue #58）
    @State private var reorder: LineReorder?
    @State private var rowHeights = RowHeights()
    /// 動かしている間、行ごとに、どの行と一緒によけるか（中の行は、並んでいる親と一緒に動く）
    @State private var reorderOwners: [String: String] = [:]
    /// 動かしてよいか確認している並び替え。画面ではもう動かしてある
    @State private var moveToConfirm: LineMove?
    /// 動かし終わって収まるまで、中の行をまとめて動かす行（docs/editing.md 2.6）
    @State private var groupedID: String?
    /// 動かしてよいか確認している字下げ（issue #150）
    @State private var indentToConfirm: PendingIndent?
    /// キーボードを出さずに、日付のカレンダーだけを開いている（docs/editing.md 2.5）
    @State private var isCalendarOnly = false

    /// 書けない所を押したときの案内（docs/editing.md 2.9）
    @State private var guide: EditGuide?
    /// 選んだ文字に付けるリンクの開く先を聞いている（docs/editing.md 2.10）
    @State private var linkEdit: LinkEdit?
    /// 絵文字と色を選んでいるコールアウト（docs/editing.md 2.16）
    @State private var lookTarget: LookTarget?
    /// リンクや字下げの窓を出してから、元の行に戻るまで。書いている途中として扱い、行を読み直さない（送り終えて行のIDが替わると、付ける先を見失う）
    @State private var isAsking = false

    /// 「Aa」の「画像」で写真を選んでいる（docs/editing.md 2.14）
    @State private var isPickingImages = false
    @State private var pickedImages: [PhotosPickerItem] = []
    /// 写真を選び始めたときに書いていた所
    @State private var imagePlace: ImagePlace?

    /// 選んだばかりで、まだ読み込んでいる画像の行。場所だけ取って灰色の枠を出し、端末にはまだ無い
    @State private var preparingIDs: Set<String> = []
    @State private var imageTask: Task<Void, Never>?

    /// 「戻す」で戻す分（issue #149）
    @State private var history = LineHistory()

    private static let titleID = "title"

    /// 並び替え1回分。
    private struct LineMove: Equatable {
        let move: LineIndent.Move
        /// 元の場所（やめたときと、「戻す」で使う）
        let back: LineIndent.Move
    }

    /// 確認している字下げと、終わったら戻るカーソルの位置。
    private struct PendingIndent {
        let lineID: String
        let indent: LineIndent
        let cursor: Int
    }

    /// 画像を足す所と、足し終わったら戻るカーソルの位置。
    private struct ImagePlace {
        let lineID: String
        let cursor: Int
        /// この行のすぐ下に足す。nil なら本文の先頭
        let after: String?
    }

    /// 同期で更新されていれば新しい方。
    private var current: NoteSummary {
        model.note(id: pageID) ?? note
    }

    /// 送ったあとは本当のID。新しいノートは仮のID（local-…）で開き、Notionで作られたら付け替わる。
    private var pageID: String {
        resolvedPageID ?? note.id
    }

    private var canEdit: Bool {
        current.isBodyStored
    }

    var body: some View {
        NoteScrollView(onTapBelow: canEdit && blocks != nil ? { appendLine() } : nil) {
            VStack(alignment: .leading, spacing: 0) {
                header
                if !kept.isEmpty {
                    keptBanner
                } else if let notice {
                    Label(notice, systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.sub)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 14)
                }
                if let failure = model.editFailure, model.pendingEditPageIDs.contains(pageID) {
                    Label("送れませんでした：\(failure)", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.sub)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 14)
                }
                if blocks != nil {
                    if lines.isEmpty && !canEdit {
                        emptyBody
                    } else {
                        progress
                        lineList
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            // iPadで行が長くなりすぎないように、幅を抑えて中央に置く（issue #34）
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, ToDoLayout.pageMargin)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            // カレンダーの外を押すか、下へスワイプで閉じる。押した先のチェックや行には触らない
            if isCalendarOnly {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { focusedID = nil }
                    .gesture(DragGesture().onEnded { if $0.translation.height > 40 { focusedID = nil } })
                    .accessibilityElement()
                    .accessibilityLabel("カレンダーを閉じる")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { focusedID = nil }
            }
        }
        // 書いている行に重ならないよう、本文の見える範囲を帯の分だけ狭める。
        // カレンダーだけを開いているときも帯の「Notionで開く」を押せるよう、上の覆いの外に置く
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let guide {
                EditGuideBar(guide: guide, pageURL: current.url) { self.guide = nil }
                    .transition(.opacity)
            }
        }
        // 絵文字と色を選んでいる間は、いちばん下のコールアウトも、選ぶ画面の上まで持ち上げられるようにする
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let lookTarget { Color.clear.frame(height: lookTarget.pickerHeight) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: guide)
        // 下に出す案内もキーボードの上に来るように、案内より外側に付ける
        .modifier(KeyboardInset())
        // キーボードの後ろまで塗る（角の丸いキーボードの隅に黒い下地が見えないように）
        .background { Palette.page.ignoresSafeArea() }
        .foregroundStyle(Palette.text)
        .toolbar {
            undoItem
            #if compiler(>=6.2)
            // 「Notionで開く」と1つの丸にまとめない
            if #available(iOS 26, *), !history.isEmpty { ToolbarSpacer(.fixed, placement: .topBarTrailing) }
            #endif
            ToolbarItem(placement: .topBarTrailing) {
                // 書いている間も位置を変えない。キーボードはバーの右端か、下へスクロールで閉じる（issue #24）
                if let url = current.url {
                    Link(destination: url) {
                        Label("Notionで開く", systemImage: "arrow.up.right.square")
                            .labelStyle(.titleAndIcon)
                            .font(.system(size: 14, weight: .medium))
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $isShowingTagPicker) {
            TagPickerView(options: tagOptions, initiallyAttached: attachedTagNames) { option, on in
                history.record(on ? .detachTag(option) : .attachTag(option))
                setTag(option, on: on)
            }
        }
        // タグ画面で付け外しを終えてから、0件になったタグを削除するかすぐ聞く（issue #19）
        .onChange(of: isShowingTagPicker) { _, isShowing in
            if !isShowing { chain.enqueue { [model, network] in await model.askAboutEmptiedTags(isOnline: network.isOnline) } }
        }
        // 開いたとき、同期で本文が変わったとき、送信が済んだときに読み直す
        .task(id: ReloadKey(edited: current.lastEditedTime, revision: model.pendingRevision)) {
            await reload()
            kept = await model.keptEdits(pageID: pageID)
            if let message = await model.notice(pageID: pageID) {
                notice = message
                await model.clearNotice(pageID: pageID)
            }
        }
        .onChange(of: focusedID) { old, new in
            if let new, !model.settings.toldAboutReminder, let reminder = lines.line(new).flatMap(EditGuide.reminder(for:)) {
                try? model.setToldAboutReminder()
                guide = reminder
            }
            if new != nil, old == nil {
                chain.enqueue { [model, pageID = pageID] in await model.beginEditing(pageID: pageID) }
            } else if new == nil, old != nil {
                chain.enqueue { [model] in
                    await model.endEditing()
                    model.sendPendingEdits(after: .seconds(1))
                }
                if isReordering || isAsking {
                    // 終わってから読み直す
                    reloadWhenDone = true
                } else if reloadWhenDone {
                    reloadWhenDone = false
                    Task { await reload() }
                } else {
                    updateLines(lines)
                }
            }
        }
        .alert("この行を動かしますか？", isPresented: isConfirmingMove, presenting: moveToConfirm) { move in
            Button("動かす") { commitMove(move) }
            Button("動かして、今後は表示しない") {
                try? model.setSkipsMoveWarning(true)
                commitMove(move)
            }
            Button("キャンセル", role: .cancel) { cancelMove(move) }
        } message: { _ in
            Text("動かした" + MovedLine.explanation)
        }
        .alert("この行を動かしますか？", isPresented: Binding(get: { indentToConfirm != nil }, set: { _ in }), presenting: indentToConfirm) { pending in
            Button("動かす") { finishIndent(pending, moves: true) }
            Button("動かして、今後は表示しない") {
                try? model.setSkipsMoveWarning(true)
                finishIndent(pending, moves: true)
            }
            Button("キャンセル", role: .cancel) { finishIndent(pending, moves: false) }
        } message: { _ in
            Text("動かした" + MovedLine.explanation)
        }
        .modifier(LinkAlert(edit: $linkEdit, onSave: { finishLink($0, url: $1) }, onCancel: { resumeWriting($0.lineID, offset: $0.range.upperBound) }))
        .photosPicker(isPresented: $isPickingImages, selection: $pickedImages, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images)
        .onChange(of: isPickingImages) { _, isPicking in
            if !isPicking { finishPicking() }
        }
        .sheet(item: $lookTarget, onDismiss: finishLook) { target in
            CalloutLookPicker(look: lines.line(target.id)?.draft?.box ?? .init()) { pickLook($0, for: target.id) }
                .presentationDetents([.height(target.pickerHeight)])
                .presentationDragIndicator(.visible)
                // 後ろが透けると、薄い色の見本が違う色に見える
                .presentationBackground(Palette.page)
        }
        .sheet(isPresented: $isShowingKept) {
            KeptEditsSheet(
                edits: kept,
                onAppend: { text in
                    Task { await model.appendToBody(pageID: pageID, text: text) }
                }
            )
        }
        // 閉じずにNotionへ切り替えて確かめることがあるので、離れたときにも移して、すぐ送る
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                chain.enqueue { [model] in
                    await model.sendHeldImageDeletes()
                    model.sendPendingEdits(after: .zero)
                }
                groupToggledInBackground()
            }
        }
        .onDisappear {
            chain.enqueue { [model] in await model.endEditing() }
            if !isShowingTagPicker { groupToggled() }
            // タグ画面へ移っただけのときは、まだ書いている途中
            let finishes = startsWriting && !isShowingTagPicker
            let releases = !isShowingTagPicker
            let finish: @MainActor () -> Void = { [model, chain, pageID = pageID] in
                // 何も書いていなければ作らない。タイトルが空なら本文の1行目をタイトルにする
                if finishes { chain.enqueue { await model.finishNewNote(pageID: pageID) } }
                chain.enqueue {
                    if releases { await model.sendHeldImageDeletes() }
                    model.sendPendingEdits(after: .zero)
                }
            }
            if let imageTask, !preparingIDs.isEmpty {
                // 選んだ画像を足し終えてから。先に閉じると、画像だけの新しいノートが空とみなされて消える
                Task { @MainActor in
                    await imageTask.value
                    finish()
                }
            } else {
                finish()
            }
        }
    }

    /// 「戻す」。何か変えたときだけ、「Notionで開く」の左に出す（docs/editing.md 2.13）。
    @ToolbarContentBuilder
    private var undoItem: some ToolbarContent {
        if !history.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: undo) {
                    Label("元に戻す", systemImage: "arrow.uturn.backward")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 14, weight: .medium))
                }
            }
        }
    }

    private struct ReloadKey: Equatable {
        let edited: Date
        let revision: Int
    }

    private func reload() async {
        // 書いている間に送られてIDが付け替わっても、「送信待ち」や「Notionで開く」が今のノートを見るように
        let sent = await model.resolvedID(note.id)
        if sent != pageID { resolvedPageID = sent }
        // 書いている間も「送信待ち」の印だけは新しくする（送り終えたのに残って見えないように）
        pendingIDs = await model.pendingBlockIDs(pageID: pageID)
        guard focusedID == nil, !isReordering, !isAsking, preparingIDs.isEmpty else {
            reloadWhenDone = true
            return
        }
        var loaded: [StoredBlock] = []
        var loadedTitle: String?
        var readRevision: Int
        /// 読み直して替わった行のID。Notionで書き換わっていたら nil（もう戻せない）
        var renames: [String: String]?
        repeat {
            // 書いた内容が端末に書き込み終わってから読む。
            // 読んでいる間に次のチェックを押していたら読み直す（古い内容で上書きすると、押したチェックが一瞬戻る）
            readRevision = chain.revision
            await chain.drain()
            let resolved = await model.resolvedID(note.id)
            if resolved != resolvedPageID { resolvedPageID = resolved }
            loaded = await model.blocks(pageID: pageID)
            loadedTitle = await model.title(pageID: pageID)
            renames = history.isEmpty || loadedTitle ?? titleDraft != titleDraft ? nil
                : LineHistory.renames(from: lines, to: loaded.map { EditLine(stored: $0, editable: canEdit) })
            for (old, new) in renames ?? [:] {
                let resolved = await model.resolvedID(old)
                if resolved != new { renames = nil }
            }
        } while chain.revision != readRevision
        guard focusedID == nil, !isReordering, !isAsking, preparingIDs.isEmpty else {
            reloadWhenDone = true
            return
        }
        // 開いている間に専用の表示へ切り替わるときは、行が移るのが分かるように動かす
        let isOpen = blocks != nil
        blocks = loaded
        if let renames { history.rename(renames) } else { history.removeAll() }
        justToggled = [:]
        updateLines(loaded.map { EditLine(stored: $0, editable: canEdit) }, animated: isOpen)
        // 一覧（current）は送信のあとに読み直すので、書いたばかりのタイトルは端末の保存データから読む
        titleDraft = loadedTitle ?? current.title
        pendingIDs = await model.pendingBlockIDs(pageID: pageID)
        if startsWriting, !didStartWriting {
            didStartWriting = true
            if lines.isEmpty, canEdit { appendLine() }
        }
    }

    /// 本文の行を入れ替え、専用の表示にするかを決め直す。書いている間は呼ばない（行が飛ばないように）。
    private func updateLines(_ newLines: [EditLine], animated: Bool = true) {
        let items = newLines.map(\.groupingItem)
        let checklist = CheckedGrouping.isChecklist(items)
        let groups = model.settings.groupCheckedToDos && CheckedGrouping.applies(items)
        let hidden = checklist ? Set(newLines.filter { $0.groupingItem == .blank }.map(\.id)) : []
        let changes = checklist != isChecklist || groups != groupsChecked
        withAnimation(animated && changes && !reduceMotion ? .easeInOut(duration: 0.25) : nil) {
            lines = newLines
            isChecklist = checklist
            groupsChecked = groups
            hiddenIDs = hidden
        }
    }

    // MARK: - Notionに合わせた知らせ（docs/editing.md 3.3）

    /// 「Notionの内容に合わせました（2か所）」。タップで合わせる前の自分の文章、×で閉じる（残した文章も消す）。
    private var keptBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Button { isShowingKept = true } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Notion側で変更されていたので、Notionの内容に合わせました（\(kept.count)か所）",
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.sub)
                    Text("合わせる前の自分の文章を見る")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .padding(.leading, 26)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                kept = []
                notice = nil
                Task { await model.dismissKeptEdits(pageID: pageID) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.faint)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("知らせを閉じる（残した文章も消す）")
        }
        .padding(12)
        .background(Palette.banner, in: RoundedRectangle(cornerRadius: 10))
        .padding(.bottom, 14)
    }

    // MARK: - 見出し部分

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            let tags = tagPropertyID.map { current.tags(propertyID: $0) } ?? []
            if canEdit, tagPropertyID != nil {
                tagRow(tags)
            } else if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.name) { tagChip($0) }
                }
            }
            Group {
                if canEdit {
                    LineTextView(
                        id: Self.titleID,
                        text: Binding(get: { titleDraft }, set: { titleChanged($0) }),
                        fontSize: BodyText.title,
                        bold: true,
                        placeholder: "タイトル",
                        verticalInsets: .init(top: 14, bottom: 4),
                        focusedID: $focusedID,
                        cursorRequest: $cursorRequest,
                        toolbar: toolbar,
                        onReturn: { _ in titleReturn() },
                        tagInput: tagInput(for: Self.titleID),
                        onPasteImages: { pasteImages($0) }
                    )
                    .accessibilityLabel("タイトル")
                } else {
                    Text(current.title.isEmpty ? "無題" : current.title)
                        .font(.system(size: BodyText.title, weight: .bold))
                        .lineSpacing(1)
                        .textSelection(.enabled)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                }
            }
            NoteDateLineView(line: dateLine)
                .padding(.bottom, 16)
        }
    }

    /// 同期できていない（オフライン・最後の同期の失敗・接続切れ）。一覧の「最終同期」と同じ条件に、接続切れを足したもの。
    /// 接続切れは一覧では説明カードが出るが、全文には無いのでここで見せる。
    private var cannotSync: Bool {
        model.cannotSync(isOnline: network.isOnline)
    }

    private var dateLine: NoteDateLine {
        .make(
            editedAt: current.lastEditedTime,
            cannotSync: cannotSync,
            sendFailing: model.isSendFailing,
            lastSyncedAt: model.currentDatabase.flatMap { model.syncStatuses[$0.dataSourceID]?.lastSyncedAt },
            hasUnsent: model.pendingEditPageIDs.contains(pageID) || !pendingIDs.isEmpty
        )
    }

    /// 行の「未送信」の印を出すToDo。送っている途中の数秒は出さない（issue #30）。
    private var unsentIDs: Set<String> {
        model.showsUnsent(isOnline: network.isOnline) ? pendingIDs : []
    }

    // MARK: - 本文

    /// チェックリスト専用の表示にしているか。書いている間は切り替えない。
    /// 新しいノートだけは、書きながらチェックリストになった時点で切り替える。
    private var showsAsChecklist: Bool {
        isChecklist || (startsWriting && CheckedGrouping.isChecklist(lines.map(\.groupingItem)))
    }

    /// 「＋」の行を出すか。
    private var showsAddItem: Bool { canEdit && showsAsChecklist }

    /// 足した項目が入る位置（本文の行の並びで）。
    private var addPosition: Int {
        CheckedGrouping.addPosition(lines.map(\.groupingItem), grouped: groupsChecked)
    }

    /// まだ何も書いていない行を出す位置。ToDoは「＋」の所、段落は本文のいちばん下。
    private var blankPosition: Int {
        blankKind == .toDo ? addPosition : lines.count
    }

    /// 画面に並べる行。本文の行に、まだ何も書いていない行を足したもの。
    /// その行は画面に出すだけで、文字を書くまで本文には入れない（件数にも数えない）。
    private var shownLines: [EditLine] {
        guard let blankKind else { return lines }
        var shown = lines
        shown.insert(EditLine(id: blankID, draft: EditableBlock(kind: blankKind, text: "")), at: blankPosition)
        return shown
    }

    private var lineList: some View {
        let shown = shownLines
        let numbers = BlockNumbering.numbers(kinds: shown.map(\.numberingKind))
        let context = BlockContext(
            pageID: pageID,
            pageURL: current.url,
            pendingIDs: unsentIDs,
            justToggled: justToggled,
            onToggle: { blockID, checked in toggle(blockID, checked) },
            loadImage: { [model, pageID = pageID] block in
                try await model.imageFile(pageID: pageID, block: block)
            }
        )
        let checkedRows = CheckedGrouping.rows(
            ids: shown.map(\.id), checked: shown.map(\.isCheckedToDo),
            grouped: groupsChecked, expanded: isCheckedExpanded,
            addAt: showsAddItem ? addPosition + (blankKind == .toDo ? 1 : 0) : nil,
            hidden: hiddenIDs
        )
        let movable = movableIDs(checkedRows)
        let checkedStart = checkedRows.firstIndex(where: \.isCheckedHeader).map { $0 + 1 } ?? checkedRows.count
        let rows = checkedRows.enumerated().flatMap { position, row -> [ShownRow] in
            guard case let .line(index, _) = row else { return [ShownRow(position: position, content: .other(row))] }
            let line = shown[index]
            let next = nextRow(checkedRows, after: position, in: shown)
            let flat = FlatLine.flatten(line, number: numbers[index], next: next)
            // つまんで動かしている行は、中の行とまとめて1枚の板に載せる
            return FlatLine.grouping(flat, under: groupedID).map {
                ShownRow(position: position, content: .line($0.row, grouped: $0.inner))
            }
        }
        // 1つの ForEach に並べる。上下のまとまりや、字下げした行を別の ForEach に分けると、チェックや字下げで移るたびに
        // 入力欄が作り直されて、反応が遅れ、キーボードも閉じる
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                switch row.content {
                case let .line(flat, grouped):
                    reorderable(flat.line.id) {
                        flatRow(flat, context: context,
                                handle: movable.contains(flat.line.id) ? handle(flat.line, movable: movable) : nil,
                                grip: showsAddItem ? nil : listGrip(flat.line, rows: checkedRows))
                        if !grouped.isEmpty { flatRows(grouped, context: context).transition(.identity) }
                    }
                    // 付ける・付けないを行ごとに分けると、チェックで移るときに入力欄が作り直されるので、全部の行に付ける
                    .transition(.unroll(index: max(row.position - checkedStart, 0), count: max(checkedRows.count - checkedStart, 1)))
                case .other(.addItem):
                    addItemRow.padding(.leading, handleInset)
                case let .other(.checkedHeader(count)):
                    checkedHeader(count: count)
                case .other(.line):
                    EmptyView()
                }
            }
        }
    }

    /// 画面に並べる1行分。字下げした行も、外側の行と同じ並びに入れる。
    private struct ShownRow: Identifiable {
        enum Content {
            /// - `grouped`: まとめて動かすために、この行と一緒に出す中の行
            case line(FlatLine, grouped: [FlatLine])
            case other(CheckedGrouping.Row)
        }

        /// いちばん外側の行の並びでの位置
        let position: Int
        let content: Content

        var id: String {
            switch content {
            case let .line(flat, _): return flat.line.id
            case let .other(row): return row.id
            }
        }
    }

    private func nextRow(_ rows: [CheckedGrouping.Row], after position: Int, in shown: [EditLine]) -> BodyText.Next {
        guard position + 1 < rows.count, case let .line(index, _) = rows[position + 1] else { return .text }
        return shown[index].asNext
    }

    // MARK: - つまんで並び替える（docs/editing.md 2.6、issue #58）

    /// つまみを出す表示のとき、行を右へずらす幅。
    private var handleInset: CGFloat { showsAddItem ? ToDoLayout.handleInset : 0 }

    private var isReordering: Bool { reorder != nil || moveToConfirm != nil }

    private var isConfirmingMove: Binding<Bool> {
        Binding(get: { moveToConfirm != nil }, set: { _ in })
    }

    /// 動かせる行（見えている順）：チェックリスト専用の表示のToDo。チェック済みをまとめているときは、まだの項目だけ。
    /// 書いている途中は普通の行も混ざるが、それには出さない。
    private func movableIDs(_ rows: [CheckedGrouping.Row]) -> [String] {
        guard showsAddItem else { return [] }
        return rows.compactMap { row in
            guard case let .line(_, id) = row, let line = lines.first(where: { $0.id == id }),
                  line.isToDo, !(groupsChecked && line.isCheckedToDo)
            else { return nil }
            return id
        }
    }

    /// 動かしているときの、浮いた見た目とずれを付ける。
    private func reorderable(_ id: String, @ViewBuilder content: () -> some View) -> some View {
        let isLifted = reorder?.id == id
        return VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.leading, handleInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [rowHeights] height in
                rowHeights.values[id] = height
            }
            .lifted(isLifted, inset: -12, reduceMotion: reduceMotion)
            // 中の文字とボックスが別々に動いて見えないよう、行を1つのまとまりとして動かす
            .geometryGroup()
            .offset(y: reorder?.offset(of: reorderOwners[id] ?? id) ?? 0)
            // つまんだ行は指にぴったりつける。よける行だけ動きをつける
            .animation(isLifted || reduceMotion ? nil : ReorderMotion.settle, value: reorder?.target)
            .zIndex(isLifted ? 1 : 0)
    }

    /// つまみ。行のチェックボックスの左（画面の左の余白まで使う）に重ねる。
    private func handle(_ line: EditLine, movable: [String]) -> AnyView {
        AnyView(GripDots(isLifted: reorder?.id == line.id)
            .frame(height: 48)
            .overlay(alignment: .leading) {
                DragHandle(
                    label: handleLabel(line),
                    onBegin: { _ in beginReorder(line.id, movable: movable) },
                    onMove: { moveReorder($0) },
                    onEnd: { endReorder(commits: $0) },
                    onStep: { step in
                        guard let index = movable.firstIndex(of: line.id), !isReordering else { return }
                        finishMove(line.id, LineReorder.destination(
                            of: line.id, to: index + step, movable: movable, lineIDs: siblings(of: line.id).map(\.id)
                        ))
                    }
                )
                .frame(width: ToDoLayout.handleWidth, height: 48)
                .offset(x: -ToDoLayout.pageMargin)
            }
            .offset(x: -ToDoLayout.handleInset))
    }

    /// 箇条書きの「•」や番号、ToDoの四角に重ねる、見えないつまみ（issue #143）。少し押すとつかめる。
    /// すぐ離すと、「•」や番号は行の先頭から書け、四角はチェックが変わる。
    /// 同じ字下げの行の中で動かす。いちばん外側なら、ほかの種類の行の間へも動かせる。
    private func listGrip(_ line: EditLine, rows: [CheckedGrouping.Row]) -> AnyView? {
        guard canEdit, line.isListItem || line.isToDo, let place = lines.place(of: line.id) else { return nil }
        let movable: [String]
        if place.parentID == nil {
            movable = rows.compactMap { if case let .line(_, id) = $0, id != blankID { return id } else { return nil } }
        } else {
            movable = siblings(of: line.id).map(\.id)
        }
        // ToDoでは、チェックを押せる範囲とぴったり重ねる
        let size = line.isToDo
            ? CGSize(width: ToDoLayout.tapWidth, height: ToDoLayout.boxHeight)
            : CGSize(width: ListLayout.textOffset + ListLayout.gripOutset, height: ListLayout.gripHeight)
        return AnyView(
            DragHandle(
                label: handleLabel(line),
                pressDuration: ReorderListLayout.rowPressDuration,
                onBegin: { _ in beginReorder(line.id, movable: movable) },
                onMove: { moveReorder($0) },
                onEnd: { endReorder(commits: $0) },
                onStep: { step in
                    guard let index = movable.firstIndex(of: line.id), !isReordering else { return }
                    finishMove(line.id, LineReorder.destination(
                        of: line.id, to: index + step, movable: movable, lineIDs: siblings(of: line.id).map(\.id)
                    ))
                },
                onTap: {
                    if line.isToDo {
                        toggle(line.id, !line.isCheckedToDo)
                    } else if line.draft != nil {
                        cursorRequest = .init(id: line.id, offset: 0)
                        focusedID = line.id
                    } else if let block = line.stored?.block, let message = EditGuide.message(for: block) {
                        guide = EditGuide(message)
                    }
                }
            )
            .frame(width: size.width, height: size.height)
            .offset(x: line.isToDo ? -ToDoLayout.tapOutset : -ListLayout.gripOutset)
        )
    }

    /// 同じ親の中の行（その行も含む）。
    private func siblings(of id: String) -> [EditLine] {
        guard let parentID = lines.place(of: id)?.parentID else { return lines }
        return lines.line(parentID)?.children ?? []
    }

    /// 読み上げに使う、行の文字（日付の印は日付にする）。
    private func handleLabel(_ line: EditLine) -> String {
        let text = line.draft.map { draft in
            DateMention.segments(of: draft.text).map { segment in
                switch segment {
                case let .text(text): return text
                case let .date(date): return date.notionPlainText
                }
            }.joined()
        } ?? line.stored?.block.plainText ?? ""
        return text.isEmpty ? "空の項目" : text
    }

    private func beginReorder(_ id: String, movable: [String]) {
        guard !isReordering else { return }
        // 変換中の文字は、ここで確定して本文に入れる
        LineUITextView.commitMarkedTextInFocus()
        // 行の高さは、中の行も合わせたもの
        var heights: [String: CGFloat] = [:]
        var owners: [String: String] = [:]
        for line in siblings(of: id) {
            heights[line.id] = line.shownIDs.compactMap { rowHeights.values[$0] }.reduce(0, +)
            for inner in line.shownIDs { owners[inner] = line.id }
        }
        reorderOwners = owners
        groupedID = id
        reorder = LineReorder(id: id, ids: movable, heights: heights)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func moveReorder(_ translation: CGFloat) {
        guard var next = reorder else { return }
        let old = next.target
        next.translation = translation
        reorder = next
        if next.target != old { UISelectionFeedbackGenerator().selectionChanged() }
    }

    private func endReorder(commits: Bool) {
        guard let finished = reorder else { return }
        finishMove(finished.id, commits ? finished.destination(in: siblings(of: finished.id).map(\.id)) : .unchanged)
    }

    /// 画面の行を動かし、確認が要るなら出す。
    private func finishMove(_ id: String, _ destination: LineReorder.Destination) {
        var move: LineMove?
        Task {
            // 板が収まってから、中の行を元の並びに戻す
            try? await Task.sleep(for: .milliseconds(500))
            if reorder == nil { groupedID = nil }
        }
        withAnimation(reduceMotion ? nil : ReorderMotion.settle) {
            reorder = nil
            if case let .after(after) = destination, let back = lines.moveBack(id) {
                let forward = LineIndent.Move(id: id, parentID: back.parentID, after: after)
                move = LineMove(move: forward, back: back)
                lines.apply(forward)
            }
        }
        guard let move else {
            reloadAfterReorder()
            return
        }
        if model.settings.skipsMoveWarning {
            commitMove(move)
        } else {
            moveToConfirm = move
        }
    }

    private func commitMove(_ move: LineMove) {
        moveToConfirm = nil
        history.record(.move(move.back))
        let after = savedAnchor(move.move.after)
        chain.enqueue { [model, pageID = pageID] in
            await model.moveBlock(pageID: pageID, blockID: move.move.id, under: move.move.parentID, after: after)
        }
        reloadAfterReorder()
    }

    private func cancelMove(_ move: LineMove) {
        moveToConfirm = nil
        withAnimation(reduceMotion ? nil : ReorderMotion.settle) {
            lines.apply(move.back)
        }
        reloadAfterReorder()
    }

    /// 動かしている間に本文が変わっていたら、終わってから読み直す。書いている途中なら、キーボードを閉じてから。
    private func reloadAfterReorder() {
        guard reloadWhenDone, focusedID == nil else { return }
        reloadWhenDone = false
        Task { await reload() }
    }

    private func flatRow(_ flat: FlatLine, context: BlockContext, handle: AnyView? = nil, grip: AnyView? = nil) -> some View {
        let line = flat.line
        let number = flat.number
        let depth = flat.depth
        let below = flat.next
        return Group {
            if let draft = line.draft {
                EditableLineRow(
                    id: line.id,
                    block: draft,
                    number: number,
                    depth: depth,
                    text: Binding(get: { lines.line(line.id)?.draft?.text ?? "" },
                                  set: { textChanged(line.id, $0) }),
                    focusedID: $focusedID,
                    cursorRequest: $cursorRequest,
                    toolbar: toolbar,
                    isPending: unsentIDs.contains(line.id),
                    next: line.showsChildrenInside ? line.children.first?.asNext ?? below : below,
                    inner: line.showsChildrenInside && !line.children.isEmpty
                        ? flatRows(FlatLine.flatten(line.children, depth: depth, next: .end), context: context) : nil,
                    tapOutset: depth == 0 && showsAddItem ? ToDoLayout.tapOutsetBesideHandle : ToDoLayout.tapOutset,
                    onToggle: { toggle(line.id, !draft.checked) },
                    onReturn: { cursor in returnPressed(line.id, cursor: cursor) },
                    onWriteBelow: { writeBelow(line.id) },
                    onLook: { openLook(line.id) },
                    onBackspaceAtStart: { backspaceAtStart(line.id) },
                    onEndEditing: { if line.id == blankID { blankKind = nil } },
                    tagInput: tagInput(for: line.id),
                    currentBlock: { lines.line(line.id)?.draft },
                    onStyle: { styleChanged(line.id, $0) },
                    onLink: { range, url in
                        isAsking = true
                        linkEdit = LinkEdit(lineID: line.id, block: draft, range: range, url: url)
                    },
                    onPasteImages: { pasteImages($0) },
                    onCalendarOnly: { isCalendarOnly = $0 }
                )
            } else if line.isColumnList {
                columnRows(line, context: context, depth: depth)
            } else if preparingIDs.contains(line.id) {
                ImagePlaceholder(label: "画像を準備しています").padding(.bottom, BodyText.boxGap)
            } else if let stored = line.stored, line.isImage, canEdit {
                imageRow(line.id, stored: stored, context: context, next: below)
            } else if let stored = line.stored {
                // 字下げした行は下で1行ずつ出すので、ここでは親の行だけ
                BlockView(stored: line.children.isEmpty ? stored : StoredBlock(block: stored.block, children: []),
                          number: number, context: context, depth: depth, next: below)
                    .contentShape(Rectangle())
                    // 中のボタンやリンク（チェック、トグルの開閉など）は、そちらが先に受け取る
                    .onTapGesture {
                        if canEdit, let message = EditGuide.message(for: stored.block) { guide = EditGuide(message) }
                    }
            }
        }
        .overlay(alignment: .leading) { handle }
        .overlay(alignment: .topLeading) { grip }
        .padding(.leading, flat.indent)
    }

    /// 書けるノートの画像。長く押すと消せて、下のすき間を押すと、そこに書ける（docs/editing.md 2.14）。
    private func imageRow(_ id: String, stored: StoredBlock, context: BlockContext, next: BodyText.Next) -> some View {
        var context = context
        context.imageActions = .init(
            writeBelow: {
                Task {
                    // メニューが閉じ終わる前だと、キーボードが出ない
                    try? await Task.sleep(for: .milliseconds(400))
                    writeBelow(id)
                }
            },
            delete: { removeImage(id) }
        )
        return BlockView(stored: stored, number: nil, context: context, depth: 0, next: next)
            .overlay(alignment: .bottom) {
                // すき間は細いので、画像の下の端も少し含める
                Color.clear
                    .frame(height: BodyText.boxGap + 6)
                    .contentShape(Rectangle())
                    .onTapGesture { writeBelow(id) }
                    .accessibilityElement()
                    .accessibilityLabel("画像の下に書く")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { writeBelow(id) }
            }
    }

    /// 段組み：左の列から順に縦に並べる。中の行は、外の行と同じように書ける。
    private func columnRows(_ line: EditLine, context: BlockContext, depth: Int) -> some View {
        ColumnStack(columns: line.children.filter { !$0.children.isEmpty }) { column in
            flatRows(FlatLine.flatten(column.children, depth: depth), context: context)
        }
    }

    /// 段組みの列の中の行と、まとめて動かしている中の行。外側の行と同じように、文字をタップしてそのまま書ける。
    private func flatRows(_ rows: [FlatLine], context: BlockContext) -> AnyView {
        // 行の中に行が入る形なので、型を消さないと書けない
        AnyView(
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { flatRow($0, context: context) }
            }
        )
    }

    /// 「＋」：未チェックの項目のすぐ下にいつも出し、行のどこを押しても項目を足せる（Google Keepと同じ場所。文字は出さない）。
    private var addItemRow: some View {
        Button(action: startAddingItem) {
            Image(systemName: "plus")
                .font(.system(size: 20))
                .foregroundStyle(Palette.faint)
                // チェックボックスの真下に来るよう、四角と同じくらいの幅の中央に置く
                .frame(width: 26)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("項目を追加")
    }

    /// 「チェック済み 3件」：押すと折りたたむ・開く（Google Keepと同じ。issue #32）。
    private func checkedHeader(count: Int) -> some View {
        Button {
            withAnimation(switchAnimation) { isCheckedExpanded.toggle() }
            // 書いている行が畳まれて見えなくなるなら、キーボードも閉じる
            if !isCheckedExpanded, let id = focusedID, lines.outermost(containing: id)?.isCheckedToDo == true {
                focusedID = nil
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(isCheckedExpanded ? 0 : -90))
                Text("チェック済み \(count)件")
                    .listFont(14)
                Spacer()
            }
            .foregroundStyle(Palette.sub)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.line).frame(height: 0.5).padding(.top, 4)
        }
        // 無いと、件数が変わった文字だけが先に移り先へ出て、すべっている矢印と離れる
        .geometryGroup()
        .accessibilityLabel("チェック済み \(count)件")
        .accessibilityValue(isCheckedExpanded ? "開いている" : "閉じている")
    }

    /// 「3 / 7 完了」（仕様4.7）。ToDoだけのページでだけ出す。文章の中にToDoが混ざるページでは出さない（issue #96）。
    @ViewBuilder
    private var progress: some View {
        let count = lines.toDoCount
        if showsAsChecklist, count.total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(count.done) / \(count.total) 完了")
                    .listFont(13, weight: .medium)
                    .foregroundStyle(Palette.sub)
                    .monospacedDigit()
                ProgressView(value: Double(count.done), total: Double(count.total))
                    .tint(Palette.text)
            }
            .padding(.bottom, 14)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var emptyBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("本文を保存しています。少し待つと読めるようになります。", systemImage: "arrow.down.circle")
                .font(.system(size: 14))
                .foregroundStyle(Palette.sub)
            if let url = current.url {
                Link("Notionで開く", destination: url)
                    .font(.system(size: 14, weight: .medium))
            }
        }
    }

    // MARK: - キーボードの上の道具の行

    private var toolbar: KeyboardToolbar {
        let kind = isWritingBlank ? blankKind : focusedID.flatMap { lines.line($0) }?.draft?.kind
        return KeyboardToolbar(
            current: kind,
            onPick: { changeKind(to: $0) },
            onDone: { focusedID = nil },
            onPickImages: canEdit ? { pickImages() } : nil,
            onLook: kind == .callout ? { if let focusedID { openLook(focusedID) } } : nil,
            tagSuggestions: tagSuggestions,
            indent: indentButtons
        )
    }

    // MARK: - タグ（docs/editing.md 2.3）

    /// このDBのタグの選択肢（Notionの順。ノートにだけあるものは後ろ）。
    private var tagOptions: [SelectOption] {
        NoteListLogic.tagOptions(snapshot: model.snapshot, propertyID: tagPropertyID, notes: model.notes)
    }

    private var attachedTagNames: Set<String> {
        Set((tagPropertyID.map { current.tags(propertyID: $0) } ?? []).map(\.name))
    }

    private func tagInput(for lineID: String) -> LineTextView.TagInputCallbacks? {
        guard tagPropertyID != nil else { return nil }
        return .init(
            onQuery: { query in
                if let query {
                    tagQuery = (lineID, query)
                } else if tagQuery?.lineID == lineID {
                    tagQuery = nil
                }
            },
            onCommit: { query in
                commitTag(TagInput.option(named: query.name, in: tagOptions), lineID: lineID, query: query)
            }
        )
    }

    private var tagSuggestions: KeyboardToolbar.TagSuggestions? {
        guard let active = tagQuery, active.lineID == focusedID else { return nil }
        let options = tagOptions
        return .init(
            options: TagInput.candidates(options, matching: active.query.name, excluding: attachedTagNames),
            newName: TagInput.newTagName(active.query, options: options),
            onPick: { option in commitTag(option, lineID: active.lineID, query: active.query) }
        )
    }

    /// 本文から `#タグ` の文字を消して、タグの行にチップを足す。
    private func commitTag(_ option: SelectOption, lineID: String, query: HashtagQuery) {
        tagQuery = nil
        history.beginGroup()
        defer { history.endGroup() }
        if !attachedTagNames.contains(option.name) { history.record(.detachTag(option)) }
        if lineID == Self.titleID {
            let result = TagInput.removing(query, from: titleDraft)
            titleChanged(result.text)
            cursorRequest = .init(id: lineID, offset: result.cursor)
        } else if let text = lines.line(lineID)?.draft?.text {
            let result = TagInput.removing(query, from: text)
            textChanged(lineID, result.text)
            cursorRequest = .init(id: lineID, offset: result.cursor)
        }
        setTag(option, on: true)
    }

    private func setTag(_ option: SelectOption, on: Bool) {
        guard let propertyID = tagPropertyID else { return }
        chain.enqueue { [model, pageID = pageID] in
            await model.setTag(pageID: pageID, propertyID: propertyID, option: option, on: on)
        }
    }

    /// タイトルの上のタグの行：チップを押すとそのタグの一覧へ、右の「＋」でタグ画面（Keepの「ラベル」）へ。
    /// タグが無ければ薄く「# タグ」と出し、押すとタグ画面へ（タイトルの「タイトル」と同じ書き方）。issue #29、12/31 決定
    @ViewBuilder
    private func tagRow(_ tags: [SelectOption]) -> some View {
        let showPicker = {
            focusedID = nil
            isShowingTagPicker = true
        }
        Group {
            if tags.isEmpty {
                Button(action: showPicker) {
                    Text("# タグ")
                        .listFont(13)
                        .foregroundStyle(Palette.faint)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("タグ：なし")
                .accessibilityHint("タグを付ける・外す画面を開きます")
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.name) { tagChip($0) }
                    Button(action: showPicker) {
                        SmallPlusChip().tapArea(Self.plusTapArea)
                    }
                    .padding(Self.plusTapArea.negated)
                    .accessibilityLabel("タグ：" + tags.map(\.name).joined(separator: "、"))
                    .accessibilityHint("タグを付ける・外す画面を開きます")
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
    }

    /// 「＋」は小さいので、押せる所を何も無い右と上下へ広げる
    private static let plusTapArea = EdgeInsets(top: 8, leading: 3, bottom: 8, trailing: 21)
    private static let chipTapArea = EdgeInsets(top: 6, leading: 3, bottom: 6, trailing: 3)

    private func tagChip(_ tag: SelectOption) -> some View {
        Button {
            focusedID = nil
            onOpenTag(tag.name)
        } label: {
            SmallTagChip(option: tag).tapArea(Self.chipTapArea)
        }
        .buttonStyle(.plain)
        .padding(Self.chipTapArea.negated)
        .accessibilityLabel("#\(tag.name) の一覧を開く")
        .accessibilityHint("ノートを閉じます")
    }

    // MARK: - 書く

    private func titleChanged(_ title: String) {
        guard title != titleDraft else { return }
        history.record(.title(titleDraft), typing: Self.titleID)
        writeTitle(title)
    }

    private func writeTitle(_ title: String) {
        titleDraft = title
        chain.enqueue { [model, pageID = pageID] in await model.setTitle(pageID: pageID, title: title) }
    }

    /// タイトルで改行したら、本文の最初の行へ（無ければ作る）。
    private func titleReturn() {
        if let first = lines.first(where: { !hiddenIDs.contains($0.id) }), first.draft != nil {
            cursorRequest = .init(id: first.id, offset: 0)
            focusedID = first.id
        } else if lines.isEmpty {
            appendLine()
        } else {
            insertLine(EditableBlock(kind: .paragraph, text: ""), after: nil)
        }
    }

    private func textChanged(_ id: String, _ text: String) {
        if id == blankID {
            writeBlank(text)
            return
        }
        guard let line = lines.line(id), let draft = line.draft, draft.text != text else { return }
        let typed = LineEditing.typing(text, in: draft, canChangeKind: line.canChangeKind)
        save(typed, to: id, typing: typed.kind == draft.kind)
    }

    /// まだ本文に入れていない、何も書いていない行にカーソルがあるか。
    private var isWritingBlank: Bool { blankKind != nil && focusedID == blankID }

    /// 何も書いていない行に文字を書いたら、本文の行にする。
    private func writeBlank(_ text: String) {
        guard !text.isEmpty, let blankKind else { return }
        let blank = EditableBlock(kind: blankKind, text: "")
        // まとめて入った「- 牛乳」なども、ふつうの行と同じく種類を変える
        insertBlank(as: LineEditing.typing(text, in: blank, canChangeKind: blankKind == .paragraph), typing: true)
    }

    /// 何も書いていない行を、本文の行にする。IDはそのまま使う（入力欄が作り直されず、続けて打てる）。
    /// - Parameter typing: 文字を打って入れた（続けて打った分と一緒に戻す）
    private func insertBlank(as block: EditableBlock, typing: Bool = false) {
        let position = blankPosition
        let id = blankID
        let afterID = savedAnchor(position > 0 ? lines[position - 1].id : nil)
        history.record(.remove(id: id), typing: typing ? id : nil)
        lines.insert(EditLine(id: id, draft: block), at: position)
        blankID = NoteStore.newLocalID()
        blankKind = nil
        chain.enqueue { [model, pageID = pageID] in
            await model.insertBlock(pageID: pageID, after: afterID, block: block, id: id)
        }
    }

    /// 選んだ文字の装飾を変えた。文字は変わらない（docs/editing.md 2.10）。
    private func styleChanged(_ id: String, _ block: EditableBlock) {
        guard let draft = lines.line(id)?.draft, draft.text == block.text, draft != block else { return }
        save(block, to: id)
    }

    /// 絵文字を押したとき、「Aa」の「絵文字と色」を選んだとき。
    private func openLook(_ id: String) {
        guard !isReordering, !isAsking else { return }
        // 変換中の文字は、ここで確定して本文に入れる
        LineUITextView.commitMarkedTextInFocus()
        guard let look = lines.line(id)?.draft?.box else { return }
        // 開いている間に行を読み直すと、選んだ先を見失う
        isAsking = true
        focusedID = nil
        lookTarget = LookTarget(id: id, pickerHeight: CalloutLookPicker.height(showsEmoji: look.emoji != nil))
        LineUITextView.reveal(id)
    }

    private func pickLook(_ look: EditableBlock.Box, for id: String) {
        guard let draft = lines.line(id)?.draft, draft.kind == .callout, draft.box != look else { return }
        withAnimation(switchAnimation) { save(draft.with(box: look), to: id) }
    }

    private func finishLook() {
        isAsking = false
        // キーボードを出さずに変えたときも送る
        model.sendPendingEdits(after: .seconds(1))
        if reloadWhenDone {
            reloadWhenDone = false
            Task { await reload() }
        }
    }

    /// リンクを付ける・直す・外す（`url` が nil なら外す）。終わったら、選んでいた文字の後ろから書き続けられるようにする。
    private func finishLink(_ edit: LinkEdit, url: String?) {
        // 開く先を入れている間に、同期などで文字が変わっていたら付けない（別の文字に付いてしまうため）
        if let draft = lines.line(edit.lineID)?.draft, draft.text == edit.block.text {
            styleChanged(edit.lineID, draft.restyled(in: edit.range) { $0.link = url })
        }
        resumeWriting(edit.lineID, offset: edit.range.upperBound, movesCursor: true)
    }

    /// 窓が閉じると、iOSが元の行に戻して文字を選び直すことがある。そのまま打つと選んだ文字が消えるので、付けたあとは後ろへカーソルを動かす。
    private func resumeWriting(_ lineID: String, offset: Int, movesCursor: Bool = false) {
        Task {
            // 窓が閉じ終わる前だと、キーボードが出ない
            try? await Task.sleep(for: .milliseconds(400))
            isAsking = false
            let isBack = movesCursor && focusedID == lineID
            if focusedID == nil || isBack, lines.line(lineID)?.draft != nil {
                cursorRequest = .init(id: lineID, offset: offset)
                focusedID = lineID
            } else if focusedID == nil, reloadWhenDone {
                reloadWhenDone = false
                await reload()
            }
        }
    }

    private var switchAnimation: Animation? { SwitchMotion.animation(reduceMotion: reduceMotion) }

    /// - Parameter typing: 文字を打っただけ（続けて打った分は、まとめて戻す）
    private func save(_ draft: EditableBlock, to id: String, typing: Bool = false) {
        if let before = lines.line(id)?.draft, before != draft {
            history.record(.draft(id: id, before), typing: typing ? id : nil)
        }
        write(draft, to: id)
    }

    private func write(_ draft: EditableBlock, to id: String) {
        lines.updateLine(id) { $0.draft = draft }
        chain.enqueue { [model, pageID = pageID] in await model.editBlock(pageID: pageID, blockID: id, to: draft) }
    }

    private func returnPressed(_ id: String, cursor: Int) {
        if id == blankID {
            // 空の項目で改行したら、ほかの空のToDoと同じく普通の行に戻す。段落なら、空の行を残して次の行へ
            let addsLine = blankKind == .paragraph
            insertBlank(as: EditableBlock(kind: .paragraph, text: ""))
            if !addsLine { return }
        }
        guard let line = lines.line(id), let draft = line.draft else { return }
        if let calloutID = lines.calloutToLeave(from: id) {
            // コールアウトの中の、最後の空の行：その行を消して、枠の下へ出る
            history.beginGroup()
            history.record(.remove(id: insertLine(EditableBlock(kind: .paragraph, text: ""), after: calloutID)))
            if let place = lines.moveBack(id) {
                history.record(.restore(id: id, draft, parentID: place.parentID, after: place.after))
            }
            history.endGroup()
            Task {
                // 新しい行へ移る前に消すと、キーボードが一度隠れる
                try? await Task.sleep(for: .milliseconds(300))
                if lines.line(id)?.draft?.text.isEmpty == true { deleteLine(id) }
            }
            return
        }
        switch LineEditing.onReturn(draft, cursor: cursor, hasInner: !line.children.isEmpty) {
        case .newLine:
            break
        case let .convert(block):
            if line.canChangeKind { save(block, to: id) } else { guide = EditGuide(EditGuide.kind(of: line)) }
        case let .split(current, next):
            history.beginGroup()
            save(current, to: id)
            history.record(.remove(id: insertLine(next, after: id)))
            history.endGroup()
        }
    }

    private func backspaceAtStart(_ id: String) {
        if id == blankID {
            // 空のままの行は消して、上の行の末尾へ
            let position = blankPosition
            if position > 0, let previous = lines[position - 1].draft {
                moveCursor(to: lines[position - 1].id, offset: previous.text.count)
            } else {
                focusedID = nil
            }
            return
        }
        // 子ブロックのある行は、つなげたり、消したり、種類を変えたりしない（子ごと消えてしまうため）
        guard let line = lines.line(id), let draft = line.draft, let place = lines.place(of: id) else { return }
        guard line.canChangeKind else {
            guide = EditGuide(draft.kind == .paragraph ? EditGuide.removingParent : EditGuide.kind(of: line))
            return
        }
        let previous: EditLine?
        let previousEditable: EditableBlock?
        if let parentID = place.parentID, let parent = lines.line(parentID) {
            // 字下げした行：同じ字下げの1つ前。先頭の行なら、すぐ上に見えている親の行。
            // 段組みの列の先頭では、前の列とつなげない（列の最後の1行も消えずに残る）
            previous = place.index > 0 ? parent.children[place.index - 1] : parent.isColumn ? nil : parent
            previousEditable = place.index == 0 || previous?.children.isEmpty == true ? previous?.draft : nil
        } else {
            // チェック済みを下にまとめているときは、見えている並び（同じまとまり）の1つ前
            let previousIndex = lines[..<place.index].lastIndex {
                !hiddenIDs.contains($0.id) && (!groupsChecked || $0.isCheckedToDo == line.isCheckedToDo)
            }
            previous = previousIndex.map { lines[$0] }
            previousEditable = previous?.children.isEmpty == true ? previous?.draft : nil
        }
        switch LineEditing.onBackspaceAtStart(draft, previous: previousEditable, hasPrevious: previous != nil) {
        case let .convert(block):
            save(block, to: id)
        case let .merge(merged, cursor):
            guard let previous else { return }
            moveCursor(to: previous.id, offset: cursor)
            history.beginGroup()
            save(merged, to: previous.id)
            removeLine(id)
            history.endGroup()
        case .delete:
            if let previous, let draft = previous.draft {
                moveCursor(to: previous.id, offset: draft.text.count)
            } else {
                focusedID = nil
            }
            removeLine(id)
        case .none:
            break
        }
    }

    /// 今の行を消して、前の行へ移るとき。行を消す前に呼ぶ（消えてから移ると、キーボードが一度隠れる）。
    private func moveCursor(to id: String, offset: Int) {
        LineUITextView.moveFocus(to: id, offset: offset)
        cursorRequest = .init(id: id, offset: offset)
        focusedID = id
    }

    private func removeLine(_ id: String) {
        if let draft = lines.line(id)?.draft, let place = lines.moveBack(id) {
            history.record(.restore(id: id, draft, parentID: place.parentID, after: place.after))
        }
        deleteLine(id)
    }

    private func deleteLine(_ id: String) {
        lines.removeLine(id)
        chain.enqueue { [model, pageID = pageID] in await model.deleteBlock(pageID: pageID, blockID: id) }
    }

    /// `afterID` の行と同じ字下げで、すぐ後ろに行を足して書き始める。nil ならいちばん上。足した行のIDを返す。
    @discardableResult
    private func insertLine(_ block: EditableBlock, after afterID: String?) -> String {
        let id = NoteStore.newLocalID()
        lines.insertLine(EditLine(id: id, draft: block), after: afterID)
        let saved = savedAnchor(afterID)
        chain.enqueue { [model, pageID = pageID] in
            await model.insertBlock(pageID: pageID, after: saved, block: block, id: id)
        }
        cursorRequest = .init(id: id, offset: 0)
        focusedID = id
        return id
    }

    // MARK: - 画像（docs/editing.md 2.14、issue #144）

    /// 書いている行のすぐ下に画像を足す。タイトルなら本文の先頭、まだ何も書いていない行なら、その上の行の下。
    private var currentImagePlace: ImagePlace? {
        guard let id = focusedID else { return nil }
        let after: String?
        if id == Self.titleID {
            after = nil
        } else if id == blankID {
            after = blankPosition > 0 ? lines[blankPosition - 1].id : nil
        } else {
            after = id
        }
        return ImagePlace(lineID: id, cursor: LineUITextView.cursorInFocus ?? 0, after: after)
    }

    private func pickImages() {
        // 変換中の文字は、ここで確定して本文に入れる
        LineUITextView.commitMarkedTextInFocus()
        guard let place = currentImagePlace else { return }
        imagePlace = place
        isAsking = true
        isPickingImages = true
    }

    private func finishPicking() {
        guard let place = imagePlace else { return }
        imagePlace = nil
        let items = pickedImages
        pickedImages = []
        resumeWriting(place.lineID, offset: place.cursor)
        guard !items.isEmpty else { return }
        addImages(count: items.count, at: place) { index, directory in
            guard let data = try? await items[index].loadTransferable(type: Data.self) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                let source = directory.appendingPathComponent("source-\(index)")
                guard (try? data.write(to: source)) != nil else { return nil }
                return try? ShareImage.prepare(source, in: directory, name: "photo-\(index + 1)")
            }.value
        }
    }

    private func pasteImages(_ providers: [NSItemProvider]) {
        guard canEdit, let place = currentImagePlace else { return }
        let images = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        addImages(count: images.count, at: place) { index, directory in
            await ShareImage.load(images[index], in: directory, name: "photo-\(index + 1)")
        }
    }

    /// 先に場所を取って灰色の枠を出し、画像を1枚ずつ読んで送れる大きさにして、できた順に差し替える（「戻す」では1回で全部戻る）。
    private func addImages(
        count: Int, at place: ImagePlace, load: @escaping @MainActor (Int, URL) async -> ShareImage?
    ) {
        guard count > 0 else { return }
        let ids = (0 ..< count).map { _ in NoteStore.newLocalID() }
        var after = place.after
        if let id = after, lines.line(id) == nil { after = lines.last?.id }
        history.beginGroup()
        withAnimation(switchAnimation) {
            for id in ids {
                guard let stored = try? NoteStore.imageBlock(id: id) else { continue }
                history.record(.remove(id: id))
                preparingIDs.insert(id)
                lines.insertLine(EditLine(stored: stored, editable: true), after: after)
                after = id
            }
        }
        history.endGroup()

        let previous = imageTask
        imageTask = Task { @MainActor in
            await previous?.value
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("images-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            var failed = false
            for (index, id) in ids.enumerated() {
                // 待っている間に「戻す」で消していたら、読まない
                guard lines.line(id) != nil else {
                    preparingIDs.remove(id)
                    continue
                }
                if let photo = await load(index, directory), let data = try? Data(contentsOf: photo.file) {
                    failed = !finishPreparing(id, image: photo.image, data: data) || failed
                } else {
                    failed = true
                    dropPreparing(id)
                }
            }
            if failed { guide = EditGuide("読み込めない画像がありました") }
            reloadAfterReorder()
        }
    }

    /// 灰色の枠を画像に替え、端末に書き込む。置けなければ枠を消して false。
    private func finishPreparing(_ id: String, image: SharedNote.Image, data: Data) -> Bool {
        guard lines.line(id) != nil else {
            preparingIDs.remove(id)
            return true
        }
        // 画像を出すとすぐ読みに来るので、先に置く
        guard (try? model.keepImage(data, id: id)) != nil else {
            dropPreparing(id)
            return false
        }
        let after = savedAnchor(id)
        preparingIDs.remove(id)
        chain.enqueue { [model, pageID = pageID] in
            await model.insertImage(pageID: pageID, after: after, image: image, data: data, id: id)
        }
        return true
    }

    private func dropPreparing(_ id: String) {
        preparingIDs.remove(id)
        history.forgetInsertion(of: id)
        withAnimation(switchAnimation) { lines.removeLine(id) }
    }

    /// 端末に書き込むときの、すぐ前の行。準備中の画像は端末に無いので、とばす。
    private func savedAnchor(_ id: String?) -> String? {
        lines.savedAnchor(id, preparing: preparingIDs)
    }

    /// 画像のすぐ下に書く。すぐ下が書ける行なら、足さずにそこへ移る。
    private func writeBelow(_ id: String) {
        guard !isReordering, !isAsking, let place = lines.place(of: id) else { return }
        // 変換中の文字は、ここで確定して本文に入れる
        LineUITextView.commitMarkedTextInFocus()
        let siblings = self.siblings(of: id)
        // 下が別の枠なら、間に行を足す
        if place.index + 1 < siblings.count, let next = siblings[place.index + 1].draft, !next.kind.isBox {
            cursorRequest = .init(id: siblings[place.index + 1].id, offset: 0)
            focusedID = siblings[place.index + 1].id
            return
        }
        withAnimation(switchAnimation) {
            history.record(.remove(id: insertLine(EditableBlock(kind: .paragraph, text: ""), after: id)))
        }
    }

    /// 画像を消す。Notionに送るのはノートを閉じてから（それまでは「戻す」で、Notionに触らずに戻せる）。
    private func removeImage(_ id: String) {
        guard let image = lines.line(id)?.stored, let back = lines.moveBack(id) else { return }
        history.beginGroup()
        withAnimation(switchAnimation) {
            // 段組みの列は空にしない（docs/editing.md 2.2）
            if let parentID = back.parentID, let parent = lines.line(parentID), parent.isColumn, parent.children.count == 1 {
                let blank = NoteStore.newLocalID()
                let block = EditableBlock(kind: .paragraph, text: "")
                history.record(.remove(id: blank))
                lines.insertLine(EditLine(id: blank, draft: block), after: id)
                chain.enqueue { [model, pageID = pageID] in
                    await model.insertBlock(pageID: pageID, after: id, block: block, id: blank)
                }
            }
            history.record(.restoreImage(image, parentID: back.parentID, after: back.after))
            lines.removeLine(id)
        }
        history.endGroup()
        chain.enqueue { [model, pageID = pageID] in await model.deleteImage(pageID: pageID, blockID: id) }
    }

    // MARK: - 戻す（docs/editing.md 2.13、issue #149）

    private func undo() {
        guard !isReordering, !isAsking else { return }
        if isCalendarOnly { focusedID = nil }
        // 変換中の文字は確定してから戻す（戻すのは、その変換した文字）
        LineUITextView.commitMarkedTextInFocus()
        guard let step = history.popLast() else { return }
        tagQuery = nil
        guide = nil
        let isWriting = focusedID != nil
        let cursor = isWriting ? cursorAfterUndo(step) : nil
        if let cursor, cursor.id != focusedID {
            // 書いている行が消える前に移る（消えてから移ると、キーボードが一度隠れる）
            LineUITextView.moveFocus(to: cursor.id, offset: cursor.offset)
        }
        var restoredID: String?
        withAnimation(switchAnimation) {
            var changes = step.changes
            while !changes.isEmpty {
                let change = changes.removeFirst()
                guard case let .restore(oldID, block, parentID, after) = change else {
                    revert(change)
                    continue
                }
                let newID = NoteStore.newLocalID()
                lines.restore(EditLine(id: newID, draft: block), parentID: parentID, after: after)
                let saved = savedAnchor(after)
                chain.enqueue { [model, pageID = pageID] in
                    await model.restoreBlock(pageID: pageID, deletedID: oldID, as: newID, block: block, under: parentID, after: saved)
                }
                history.rename([oldID: newID])
                changes = changes.map { $0.renamed([oldID: newID]) }
                restoredID = newID
            }
        }
        guard isWriting else { return }
        if let restoredID {
            cursorRequest = .init(id: restoredID, offset: 0)
            focusedID = restoredID
        } else if let cursor {
            cursorRequest = .init(id: cursor.id, offset: cursor.offset)
            focusedID = cursor.id
        } else if let id = focusedID, id != Self.titleID, id != blankID, lines.line(id) == nil {
            // 本文が空に戻ったら、そのまま書き直せるようにする
            if lines.isEmpty { appendLine() } else { focusedID = nil }
        }
    }

    /// 書いている途中で戻したとき、カーソルを移す行と位置。今の行のままでよければ nil。
    private func cursorAfterUndo(_ step: LineHistory.Step) -> LineTextView.CursorRequest? {
        for change in step.changes {
            switch change {
            case let .draft(id, block):
                guard let current = lines.line(id)?.draft else { continue }
                return .init(id: id, offset: LineHistory.cursor(from: current.text, to: block.text))
            case let .title(title):
                return .init(id: Self.titleID, offset: LineHistory.cursor(from: titleDraft, to: title))
            default:
                continue
            }
        }
        // 足した行だけを消すとき：すぐ上の行の末尾へ
        guard case let .remove(id)? = step.changes.first, id == focusedID,
              let previousID = lines.moveBack(id)?.after, let previous = lines.line(previousID)?.draft
        else { return nil }
        return .init(id: previousID, offset: previous.text.count)
    }

    private func revert(_ change: LineHistory.Change) {
        switch change {
        case let .draft(id, block):
            if lines.line(id)?.draft != nil { write(block, to: id) }
        case let .checked(id, checked):
            if let line = lines.line(id), line.isCheckedToDo != checked { toggle(id, checked, records: false) }
        case let .remove(id):
            // 中に行があれば残す（一緒に消えてしまうため）
            if lines.line(id)?.children.isEmpty == true { deleteLine(id) }
        case let .move(move):
            lines.apply(move)
            let after = savedAnchor(move.after)
            chain.enqueue { [model, pageID = pageID] in
                await model.moveBlock(pageID: pageID, blockID: move.id, under: move.parentID, after: after)
            }
        case let .title(title):
            writeTitle(title)
        case let .detachTag(option):
            setTag(option, on: false)
        case let .attachTag(option):
            setTag(option, on: true)
        case let .restoreImage(image, parentID, after):
            let id = image.block.id
            guard lines.line(id) == nil else { return }
            lines.restore(EditLine(stored: image, editable: true), parentID: parentID, after: after)
            let saved = savedAnchor(after)
            chain.enqueue { [model, pageID = pageID] in
                await model.restoreImage(pageID: pageID, blockID: id, under: parentID, after: saved)
            }
        case .restore:
            break
        }
    }

    /// 「＋」を押したとき：空の項目を1つ出して書き始める。未チェックの最後がもう空の項目なら、そこへ移る。
    private func startAddingItem() {
        // 変換中の文字は、ここで確定して本文に入れる（続けて次の項目を足せるように）
        LineUITextView.commitMarkedTextInFocus()
        let position = addPosition
        if position > 0, let draft = lines[position - 1].draft, draft.text.isEmpty, !draft.checked,
           lines[position - 1].children.isEmpty {
            cursorRequest = .init(id: lines[position - 1].id, offset: 0)
            focusedID = lines[position - 1].id
            return
        }
        blankKind = .toDo
        cursorRequest = .init(id: blankID, offset: 0)
        focusedID = blankID
    }

    /// いちばん下に空の行を出して書き始める。文字を書くまで本文には入れない（issue #160）。
    /// ToDoだけのノートでは「＋」と同じ。最後の行が空なら、足さずにそこへ移る。
    private func appendLine() {
        if showsAddItem {
            startAddingItem()
            return
        }
        // 変換中の文字は、ここで確定して本文に入れる（続けて次の行を足せるように）
        LineUITextView.commitMarkedTextInFocus()
        if let last = lines.last, let draft = last.draft, draft.text.isEmpty, !draft.kind.isBox, last.children.isEmpty {
            cursorRequest = .init(id: last.id, offset: 0)
            focusedID = last.id
            return
        }
        blankKind = .paragraph
        cursorRequest = .init(id: blankID, offset: 0)
        focusedID = blankID
    }

    private func changeKind(to kind: EditableBlock.Kind) {
        // 変換中の文字は、ここで確定して本文に入れる
        LineUITextView.commitMarkedTextInFocus()
        if isWritingBlank {
            if kind != blankKind { insertBlank(as: EditableBlock(kind: kind, text: "")) }
            return
        }
        guard let id = focusedID, let line = lines.line(id), let draft = line.draft, draft.kind != kind else { return }
        guard line.canChangeKind else {
            guide = EditGuide(EditGuide.kind(of: line))
            return
        }
        withAnimation(switchAnimation) { save(draft.converted(to: kind), to: id) }
    }

    // MARK: - 字下げ（docs/editing.md 2.12、issue #150）

    /// 書いている行の字下げを、上げる・下げるときの動き。できなければ nil。
    private func indent(_ direction: LineIndent.Direction) -> LineIndent? {
        guard let id = focusedID, let line = lines.outermost(containing: id) else { return nil }
        // すぐ上に見えている行（「チェック済み」のまとまりはまたがない）
        let previous = lines.prefix { $0.id != line.id }.last {
            !hiddenIDs.contains($0.id) && (!groupsChecked || $0.isCheckedToDo == line.isCheckedToDo)
        }
        return LineIndent(direction, of: id, in: lines, previous: previous?.id)
    }

    private var indentButtons: KeyboardToolbar.IndentButtons? {
        guard let id = focusedID, (isWritingBlank && blankKind == .toDo) || lines.line(id).map(LineIndent.canShift) == true else { return nil }
        return .init(
            onShallower: indent(.shallower).map { _ in { shiftIndent(.shallower) } },
            onDeeper: indent(.deeper).map { _ in { shiftIndent(.deeper) } }
        )
    }

    private func shiftIndent(_ direction: LineIndent.Direction) {
        // 変換中の文字は、ここで確定して本文に入れる
        LineUITextView.commitMarkedTextInFocus()
        guard let id = focusedID, let indent = indent(direction) else { return }
        // 開いてから足した行だけなら、消えるもの（リマインドやコメント）はまだ無い
        if model.settings.skipsMoveWarning || indent.moves.allSatisfy({ PendingEdit.isLocalID($0.id) }) {
            apply(indent)
        } else {
            isAsking = true
            indentToConfirm = PendingIndent(lineID: id, indent: indent, cursor: LineUITextView.cursorInFocus ?? 0)
        }
    }

    private func apply(_ indent: LineIndent) {
        history.beginGroup()
        var saved: [LineIndent.Move] = []
        withAnimation(switchAnimation) {
            for move in indent.moves {
                if let back = lines.moveBack(move.id) { history.record(.move(back)) }
                lines.apply(move)
                saved.append(.init(id: move.id, parentID: move.parentID, after: savedAnchor(move.after)))
            }
        }
        history.endGroup()
        chain.enqueue { [model, pageID = pageID, saved] in
            for move in saved {
                await model.moveBlock(pageID: pageID, blockID: move.id, under: move.parentID, after: move.after)
            }
        }
    }

    private func finishIndent(_ pending: PendingIndent, moves: Bool) {
        indentToConfirm = nil
        if moves { apply(pending.indent) }
        resumeWriting(pending.lineID, offset: pending.cursor)
    }

    private func toggle(_ blockID: String, _ checked: Bool, records: Bool = true) {
        // 空の項目の四角を押したら、チェックせずに書き始める
        if blockID == blankID {
            focusedID = blankID
            return
        }
        if records { history.record(.checked(id: blockID, !checked)) }
        // チェックが付くのと同時に、「チェック済み」へ移る
        withAnimation(switchAnimation) {
            if lines.line(blockID)?.draft != nil {
                lines.updateLine(blockID) { $0.draft?.checked = checked }
            } else {
                justToggled[blockID] = checked
                lines.updateLine(blockID) { $0.storedChecked = checked }
            }
            // 新しいノートはキーボードが出たまま使うので、ここでも決め直す
            if model.settings.groupCheckedToDos, CheckedGrouping.applies(lines.map(\.groupingItem)) {
                groupsChecked = true
                isChecklist = true
            }
        }
        if groupsChecked, checked, !isCheckedExpanded, let focusedID,
           lines.outermost(containing: focusedID)?.id == blockID { self.focusedID = nil }
        if lines.contains(where: { $0.id == blockID }) {
            toggledIDs.formSymmetricDifference([blockID])
        }
        // 端末に書き込み終わると pendingRevision が変わり、.task で本文を読み直す
        chain.enqueue { [model, pageID = pageID] in
            await model.toggleToDo(pageID: pageID, blockID: blockID, checked: checked)
        }
        if checked, isChecklist, toggledIDs.contains(blockID) {
            chain.enqueue { [model, pageID = pageID] in await model.askToSink(pageID: pageID, blockID: blockID) }
        }
    }

    /// チェックを変えた項目を、Notionの本文でも移す。ToDoだけのノートで、設定がオンのときだけ（issue #59）。
    private func groupToggled() {
        let ids = toggledIDs
        toggledIDs = []
        guard isChecklist, !ids.isEmpty else { return }
        chain.enqueue { [model, pageID = pageID] in await model.groupToggled(pageID: pageID, blockIDs: ids) }
    }

    /// アプリを離れたとき。送り終わるまで、少しだけ止めないでもらう。時間が足りなければ、残りは戻ってきたときに送る。
    /// 移してよいかに答えていないときは、ここでは何もしない。
    private func groupToggledInBackground() {
        guard model.settings.groupCheckedToDos, model.settings.sinksCheckedInNotion, !toggledIDs.isEmpty else { return }
        let time = BackgroundTime(name: "groupToggled")
        groupToggled()
        chain.enqueue { [model] in
            // 画面の書き込みを待たせないよう、送るのは列の外で待つ
            Task {
                await model.sendAllNow()
                time.end()
            }
        }
    }
}

/// 全文の1行。書けるブロックなら中身（draft）を持ち、書けないブロックなら保存したブロックを表示する。
struct EditLine: Identifiable, Equatable {
    let id: String
    var draft: EditableBlock?
    var stored: StoredBlock?
    /// 字下げした行。段組みでは列で、その `children` が列の中の行。書けるコールアウトでは、枠の中の行。
    /// トグルや表のように自分の中に子を出すブロックでは空（`stored` の中にある）
    var children: [EditLine] = []

    /// 種類を変えられるか。Notionでは新しいブロックを足して古い方を消すことになり、
    /// 字下げした行も一緒に消えるので、字下げした行を持つ行は変えない。
    var canChangeKind: Bool { children.isEmpty }

    /// 段組み（中身のある列が1つも無ければ、今までどおり `stored` を表示する）
    var isColumnList: Bool {
        stored?.block.content == .columnList && children.contains { !$0.children.isEmpty }
    }

    /// 中の行を、この行の枠の中に出す（下に1行ずつ並べない）
    var showsChildrenInside: Bool { isColumnList || draft?.kind == .callout }

    var isImage: Bool { stored?.block.type == "image" }

    /// 段組みの列
    var isColumn: Bool { stored?.block.content == .column }

    /// 書けないToDo（人へのメンションなどを含む）のチェック。ToDoでなければ nil
    var storedChecked: Bool?

    /// ToDo（書けない行も含む）
    var isToDo: Bool {
        if case .toDo = groupingItem { return true }
        return false
    }

    /// チェック済みのToDo（書けない行も含む）
    var isCheckedToDo: Bool {
        groupingItem == .toDo(checked: true)
    }

    var groupingItem: CheckedGrouping.Item {
        if let draft {
            if draft.kind == .toDo { return .toDo(checked: draft.checked) }
            // 空の枠も見えているので、隠さない
            if draft.kind.isBox { return .other }
            return Self.isBlank(draft.text) && children.isEmpty ? .blank : .other
        }
        if let storedChecked { return .toDo(checked: storedChecked) }
        return .other
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy(\.isWhitespace)
    }

    init(id: String, draft: EditableBlock) {
        self.id = id
        self.draft = draft
    }

    init(stored: StoredBlock, editable: Bool) {
        id = stored.block.id
        self.stored = stored
        draft = editable ? EditableBlock(stored.block) : nil
        if BlockView.showsChildrenBelow(stored.block) || draft?.kind == .callout || [.columnList, .column].contains(stored.block.content) {
            children = stored.children.map { EditLine(stored: $0, editable: editable) }
        }
        if draft == nil, case let .toDo(toDo) = stored.block.content { storedChecked = toDo.checked }
    }

    /// 箇条書きか番号付きリスト
    var isListItem: Bool {
        if let draft { return draft.kind == .bulletedListItem || draft.kind == .numberedListItem }
        return stored?.block.isListItem ?? false
    }

    /// 前の行から見た、この行の種類
    var asNext: BodyText.Next {
        if isListItem { return .list }
        if let draft { return draft.kind == .toDo ? .toDo : draft.kind.isBox ? .box : .text }
        return stored?.block.asNext ?? .text
    }

    /// 番号付きリストの番号を数えるための種類。
    var numberingKind: Bool {
        if let draft { return draft.kind == .numberedListItem }
        if let stored, case .numberedListItem = stored.block.content { return true }
        return false
    }
}

/// 字下げした行も外側の行と同じ1つの並びにしたもの。段組みの中の行は、段組みの行がまとめて出す。
struct FlatLine: Identifiable {
    let line: EditLine
    /// 番号付きリストの番号
    let number: Int?
    let depth: Int
    /// 字下げの幅
    let indent: CGFloat
    /// すぐ下に来るもの
    let next: BodyText.Next

    var id: String { line.id }

    static func flatten(_ lines: [EditLine], depth: Int = 0, indent: CGFloat = 0, next: BodyText.Next = .text) -> [FlatLine] {
        let numbers = BlockNumbering.numbers(kinds: lines.map(\.numberingKind))
        return lines.indices.flatMap { index in
            flatten(lines[index], number: numbers[index], depth: depth, indent: indent,
                    next: index + 1 < lines.count ? lines[index + 1].asNext : next)
        }
    }

    static func flatten(_ line: EditLine, number: Int?, depth: Int = 0, indent: CGFloat = 0, next: BodyText.Next) -> [FlatLine] {
        let children = line.showsChildrenInside ? [] : line.children
        // 中に行があれば、その先頭がすぐ下の行になる
        let row = FlatLine(line: line, number: number, depth: depth, indent: indent, next: children.first?.asNext ?? next)
        let childIndent = line.isListItem ? ListLayout.childIndent : ListLayout.otherChildIndent
        return [row] + flatten(children, depth: depth + 1, indent: indent + childIndent, next: next)
    }
}

extension FlatLine {
    /// `id` の行と、その中の行を、1つにまとめる。ほかの行はそのまま。
    static func grouping(_ rows: [FlatLine], under id: String?) -> [(row: FlatLine, inner: [FlatLine])] {
        guard let id, let index = rows.firstIndex(where: { $0.id == id }) else { return rows.map { ($0, []) } }
        let inner = rows[(index + 1)...].prefix { $0.depth > rows[index].depth }
        return rows[..<index].map { ($0, []) } + [(rows[index], Array(inner))] + rows[(index + 1 + inner.count)...].map { ($0, []) }
    }
}

extension EditLine {
    /// この行と、下に1行ずつ出す中の行のID
    var shownIDs: [String] { [id] + (showsChildrenInside ? [] : children.flatMap(\.shownIDs)) }
}

/// 絵文字と色を選んでいるコールアウト。
struct LookTarget: Identifiable, Equatable {
    let id: String
    let pickerHeight: CGFloat
}

/// 端末への書き込みを、打った順に1つずつ行う（足した行をすぐ書き換えても順番が入れ替わらないように）。
@MainActor
final class EditChain {
    private var last: Task<Void, Never>?
    /// 積んだ回数。読んでいる間に次の書き込みが積まれたかを見るのに使う。
    private(set) var revision = 0

    func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        revision += 1
        let previous = last
        last = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    /// ここまでに積んだ書き込みが終わるのを待つ。
    func drain() async {
        await last?.value
    }
}

/// 書ける1行（docs/editing.md 2.2）。種類ごとに、表示のときと同じ見た目にする。
struct EditableLineRow: View {
    let id: String
    let block: EditableBlock
    let number: Int?
    var depth = 0
    @Binding var text: String
    @Binding var focusedID: String?
    @Binding var cursorRequest: LineTextView.CursorRequest?
    let toolbar: KeyboardToolbar
    var isPending = false
    /// すぐ下に来るもの
    var next = BodyText.Next.text
    /// 枠の中の、文字の下に続く行（コールアウト）
    var inner: AnyView?
    /// チェックを押せる範囲を、行の左端より外へ広げる幅
    var tapOutset = ToDoLayout.tapOutset
    var onToggle: () -> Void
    var onReturn: (Int) -> Void
    /// 枠の下のすき間を押した
    var onWriteBelow: (() -> Void)?
    /// コールアウトの絵文字を押した
    var onLook: (() -> Void)?
    var onBackspaceAtStart: () -> Void
    var onEndEditing: (() -> Void)?
    var tagInput: LineTextView.TagInputCallbacks?
    /// 書いている行の今の中身（文字の装飾を出すのに使う）
    var currentBlock: (() -> EditableBlock?)?
    var onStyle: ((EditableBlock) -> Void)?
    var onLink: ((Range<Int>, String?) -> Void)?
    var onPasteImages: (([NSItemProvider]) -> Void)?
    var onCalendarOnly: ((Bool) -> Void)?

    /// 種類が変わっても入力欄は同じものを使い続けるよう、どの種類も同じ形に並べる。
    /// 種類ごとに `switch` で分けると入力欄が作り直されて、書いている間はキーボードが一度隠れる（issue #95）。
    var body: some View {
        HStack(alignment: isList || block.kind.isBox ? .top : .center, spacing: spacing) {
            leading
            VStack(alignment: .leading, spacing: 0) {
                field
                if let inner { inner.padding(.bottom, BoxLayout.calloutVertical) }
            }
            if block.kind == .toDo, isPending {
                Text("未送信")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.sub)
            }
        }
        // 引用の縦線は、文字の高さに合わせる
        .fixedSize(horizontal: false, vertical: block.kind == .quote)
        .frame(minHeight: block.kind == .toDo ? 48 : nil)
        .padding(.horizontal, side)
        .background {
            // 入力欄が行の高さより少し小さい分も、押したら書き始める
            if block.kind == .toDo {
                Color.clear.contentShape(Rectangle()).onTapGesture { startWriting(at: block.text.count) }
            } else if block.kind.isBox {
                RoundedRectangle(cornerRadius: BoxLayout.radius)
                    .fill(block.kind == .callout ? CalloutBlockView.background(block.box.color) : Palette.codeBackground)
                    .onTapGesture { startWriting(at: block.text.count) }
            }
        }
        .padding(.bottom, block.kind.isBox ? BodyText.boxGap : 0)
        .overlay(alignment: .bottom) {
            if block.kind.isBox, let onWriteBelow {
                Color.clear
                    .frame(height: BodyText.boxGap)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onWriteBelow)
                    .accessibilityElement()
                    .accessibilityLabel("枠の下に書く")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, onWriteBelow)
            }
        }
    }

    /// 枠の左右の余白
    private var side: CGFloat {
        switch block.kind {
        case .callout: BoxLayout.calloutSide
        case .code: BoxLayout.codeSide
        default: 0
        }
    }

    private var isList: Bool { block.kind == .bulletedListItem || block.kind == .numberedListItem }

    private var spacing: CGFloat {
        switch block.kind {
        case .quote: ListLayout.quoteSpacing
        case .callout: BoxLayout.emojiSpacing
        default: 0
        }
    }

    /// 文字の左に置くもの
    @ViewBuilder
    private var leading: some View {
        switch block.kind {
        case .bulletedListItem:
            marker(ListMarker(number: nil, depth: depth))
        case .numberedListItem:
            marker(ListMarker(number: number ?? 1))
        case .toDo:
            // チェックは左の四角で。文字のタップは書き換え（docs/editing.md 2.2）
            Button(action: onToggle) {
                Image(systemName: block.checked ? "checkmark.square.fill" : "square")
                    .contentTransition(.opacity)
                    .font(.system(size: 22))
                    .foregroundStyle(block.checked ? Palette.faint : Palette.sub)
                    .padding(.leading, tapOutset)
                    .frame(width: tapOutset + ToDoLayout.textOffset, height: ToDoLayout.boxHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, -tapOutset)
            .sensoryFeedback(.selection, trigger: block.checked)
            .accessibilityLabel(block.text.isEmpty ? "空の項目" : DateLabel.display(block.text))
            .accessibilityValue(block.checked ? "完了" : "未完了")
        case .quote:
            Rectangle().fill(Palette.text).frame(width: ListLayout.quoteBar).padding(.bottom, style.bottom)
        case .callout:
            if let emoji = block.box.emoji {
                // 絵文字は小さいので、枠の左の余白も押せるようにする
                Button { onLook?() } label: {
                    Text(emoji)
                        .font(.system(size: BoxLayout.emojiSize))
                        .padding(.leading, side)
                        .padding(.top, BoxLayout.calloutVertical)
                        .padding(.bottom, BoxLayout.calloutVertical - 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -side)
                .accessibilityLabel("コールアウトの絵文字と色")
                .accessibilityValue(emoji)
            }
        case .paragraph, .heading1, .heading2, .heading3, .code:
            EmptyView()
        }
    }

    /// 種類ごとの文字の見た目。
    private struct Style {
        var size: CGFloat
        var bold = false
        /// 行の上下の余白。そこを押しても書き始められるよう、入力欄の中に入れる
        var top: CGFloat = 0
        var bottom: CGFloat = 0
    }

    private var style: Style {
        let bottom = BodyText.gap(isList: isList, next: next)
        return switch block.kind {
        case .paragraph, .bulletedListItem, .numberedListItem, .quote: Style(size: BodyText.size, bottom: bottom)
        case .heading1: Style(size: BodyText.heading1, bold: true, top: BodyText.heading1Top, bottom: bottom)
        case .heading2: Style(size: BodyText.heading2, bold: true, top: BodyText.heading2Top, bottom: bottom)
        case .heading3: Style(size: BodyText.heading3, bold: true, top: BodyText.heading3Top, bottom: bottom)
        // 1行のとき、行の高さ48ptをほぼ埋める余白
        case .toDo: Style(size: BodyText.size, top: 12, bottom: 12)
        case .callout:
            Style(size: BodyText.size, top: BoxLayout.calloutVertical, bottom: inner == nil ? BoxLayout.calloutVertical : bottom)
        case .code: Style(size: BodyText.code, top: BoxLayout.codeVertical, bottom: BoxLayout.codeVertical)
        }
    }

    /// 「•」や番号。押したら行の先頭から書く
    private func marker(_ marker: ListMarker) -> some View {
        marker
            // 項目の下の余白でも、押したら書き始める
            .padding(.bottom, style.bottom)
            .contentShape(Rectangle())
            .onTapGesture { startWriting(at: 0) }
    }

    private func startWriting(at offset: Int) {
        cursorRequest = .init(id: id, offset: offset)
        focusedID = id
    }

    private var field: some View {
        let style = self.style
        let isDone = block.kind == .toDo && block.checked
        let isCode = block.kind == .code
        return LineTextView(
            id: id,
            text: $text,
            fontSize: style.size,
            bold: style.bold,
            struck: isDone,
            dimmed: isDone,
            isCode: isCode,
            verticalInsets: .init(top: style.top, bottom: style.bottom),
            focusedID: $focusedID,
            cursorRequest: $cursorRequest,
            toolbar: toolbar,
            onReturn: onReturn,
            insertsNewline: block.kind.isBox ? { text, cursor in
                LineEditing.onReturn(block.replacingText(with: text), cursor: cursor, hasInner: inner != nil) == .newLine
            } : nil,
            onBackspaceAtStart: onBackspaceAtStart,
            onEndEditing: onEndEditing,
            // コードの `#` や `@` は、ただの文字
            tagInput: isCode ? nil : tagInput,
            currentBlock: currentBlock,
            onStyle: isCode ? nil : onStyle,
            onLink: onLink,
            allowsDates: !isCode,
            onPasteImages: onPasteImages,
            onCalendarOnly: onCalendarOnly
        )
        .accessibilityAddTraits([.heading1, .heading2, .heading3].contains(block.kind) ? .isHeader : [])
    }
}

/// ToDoの行の寸法。文字はチェックボックスのすぐ右に置き、押せる幅は左の余白へ広げて56ptを保つ。
enum ToDoLayout {
    static let tapWidth: CGFloat = 56
    /// 押せる範囲の高さ。1行だけの行の高さと同じ
    static let boxHeight: CGFloat = 48
    /// 押せる範囲を、行の左端より外（画面の余白）へ広げる幅
    static let tapOutset: CGFloat = 20
    /// 行の左端から文字までの幅
    static let textOffset = tapWidth - tapOutset

    // 並び替えのつまみがある表示（チェックリスト専用の表示。issue #58）
    /// 本文の左右の余白
    static let pageMargin: CGFloat = 26
    /// つまみの分だけ、チェックボックスを右へずらす幅
    static let handleInset: CGFloat = 25
    /// つまめる幅：画面の左端から、チェックボックスの押せる範囲の手前まで
    static let handleWidth = pageMargin + handleInset - tapOutsetBesideHandle
    /// つまみの隣では、チェックを押せる幅は43pt
    static let tapOutsetBesideHandle: CGFloat = 7
}

/// チェック済みのToDoを下にまとめるか（issue #32）。画面から切り離してテストできるようにしている。
enum CheckedGrouping {
    enum Item: Equatable {
        case toDo(checked: Bool)
        /// 文字も子ブロックも無い行（段落・見出し・箇条書き・引用など）
        case blank
        case other
    }

    /// ToDoだけのページ（空の行は数えない）で、チェック済みが1つ以上あるとき。
    static func applies(_ items: [Item]) -> Bool {
        guard !items.contains(.other) else { return false }
        return items.contains(.toDo(checked: true))
    }

    /// ToDoだけのノートか（空の行は数えない）。
    static func isChecklist(_ items: [Item]) -> Bool {
        !items.contains(.other) && items.contains { $0 != .blank }
    }

    /// 「＋」で足した項目が入る位置：未チェックの最後の項目の次（無ければ先頭）。まとめていないときは最後のToDoの次。
    static func addPosition(_ items: [Item], grouped: Bool) -> Int {
        let last = items.lastIndex { grouped ? $0 == .toDo(checked: false) : $0 != .blank && $0 != .other }
        return last.map { $0 + 1 } ?? 0
    }

    /// 画面に並べるもの。
    enum Row: Identifiable, Equatable {
        /// 本文の行（元の並びでの位置とID）
        case line(index: Int, id: String)
        /// 「＋」
        case addItem
        /// 「チェック済み n件」
        case checkedHeader(count: Int)

        var isCheckedHeader: Bool {
            if case .checkedHeader = self { return true }
            return false
        }

        var id: String {
            switch self {
            case let .line(_, id): return id
            case .addItem: return "add-item"
            case .checkedHeader: return "checked-header"
            }
        }
    }

    /// まとめるときは、まだの行、「チェック済み n件」、チェック済みの行の順（折りたたんでいれば件数まで）。
    /// - Parameters:
    ///   - addAt: 「＋」を出す位置（`ids` の並びで、この位置より前のまだの行のすぐ下）。出さないなら nil
    ///   - hidden: 見せない行（専用の表示での空の行）
    static func rows(
        ids: [String], checked: [Bool], grouped: Bool, expanded: Bool,
        addAt: Int? = nil, hidden: Set<String> = []
    ) -> [Row] {
        let doneCount = checked.filter { $0 }.count
        let splits = grouped && doneCount > 0
        let line = { (index: Int) in Row.line(index: index, id: ids[index]) }
        let open = ids.indices.filter { !hidden.contains(ids[$0]) && (!splits || !checked[$0]) }
        var rows = open.map(line)
        if let addAt { rows.insert(.addItem, at: open.filter { $0 < addAt }.count) }
        guard splits else { return rows }
        rows.append(.checkedHeader(count: doneCount))
        return expanded ? rows + ids.indices.filter { checked[$0] }.map(line) : rows
    }
}
