# 開発の手順

## 必要なもの

- Xcode 16 以上（iOS 17 以上が対象）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`

## 動かす

```sh
xcodegen generate          # project.yml から NotionCard.xcodeproj を作る
open NotionCard.xcodeproj
```

- `.xcodeproj` はコミットしない。ターゲットや設定を変えるときは `project.yml` を直して作り直す。
- 実機で動かすときは、下の「iPhoneに入れる」を見る。

## iPhoneに入れる（無料のApple Account）

Apple Developer Program に入らなくても、Xcode から自分のiPhoneに直接入れられる。

1. Xcode の Settings → Accounts で Apple Account を追加する（「Personal Team」ができる）。
2. iPhone をケーブルでつなぎ、iPhone の 設定 → プライバシーとセキュリティ → デベロッパモード をオンにする（再起動あり）。
3. チームIDを調べる：Xcode で一度プロジェクトを開き、Signing & Capabilities の Team で Personal Team を選ぶと、ビルド設定の `DEVELOPMENT_TEAM` に10文字のIDが入る。
4. `NOTION_CARD_TEAM=チームID xcodegen generate` で作り直す（以後、作り直してもチームが消えない）。
5. 実行先に自分のiPhoneを選んで実行（⌘R）。初回は iPhone の 設定 → 一般 → VPNとデバイス管理 で自分の開発元を「信頼」する。
6. バンドルIDが使われていると言われたら、`project.yml` の `PRODUCT_BUNDLE_IDENTIFIER` を自分だけの名前に変える。

無料アカウントの制限：

- 入れたアプリは7日で起動できなくなる。もう一度 Xcode から実行すれば直る（端末の保存データとKeychainのトークンは残る）。下の「Macから自動で入れ直す」を登録しておけば、手で入れ直さなくてよい。
- 同時に入れられる自作アプリは3つまで。
- このアプリが使う機能（Keychain、Face ID、バックグラウンド更新、ネットワーク、共有の拡張、App Group、Keychainの共有）は無料アカウントでも使える。プッシュ通知やiCloudは使っていない。

- 登録できるアプリのIDは10個まで（7日で消える）。共有の拡張があるので、このアプリは2つ使う。

### Macから自動で入れ直す

上の手順で一度 Xcode から入れたあと、`scripts/schedule-install.sh` を登録すると、Mac が GitHub の main の最新をビルドして iPhone に入れ直す。

```sh
NOTION_CARD_TEAM=チームID scripts/schedule-install.sh   # 登録する（登録し直すときも同じ）
scripts/schedule-install.sh --remove                    # 登録を外す
scripts/install-device.sh                               # 今すぐ入れる（チームIDは、登録した値を使う）
```

- launchd が6時間おきに `scripts/install-device.sh --auto` を回す。回すのは手元のブランチではなく main にあるスクリプト。
- 前に入れてから1日たったら、main が変わっていなくても入れる。毎日入れるのは、「最後に入れた日」だけで止まっていないかを見張れるようにするため。署名の期限まで2日を切ったときは、署名のプロファイルを消して Xcode に作り直させてから入れる（Xcode が開く）。
- Mac に失敗を通知するのは、署名の期限が近いときと、前に入れてから5日たったときだけ。それ以外の失敗は iPhone が近くに無いだけのことが多いので、次の回に任せる。
- 止まっていたら知らせる：入れるたびに、入れた時刻・署名の期限・コミットを、非公開リポジトリ `somei-san/device-install-status` に `gh` で書く（Mac で `gh auth login` 済みのこと。日時が公開リポジトリに出ないよう、別の非公開リポジトリにしている）。クラウドの Claude の定期タスクが毎朝これを読み、5日入れられていないか、署名の期限まで2日を切っていたら知らせる。Mac がスリープしたままだと Mac は何も知らせられないので、見張りを Mac の外に置いている。
- iPhone は USB でつなぐか、Xcode の Devices で「Connect via network」を入れて同じ Wi-Fi に置く。ペアリング済みの iPhone が2台以上あるときは、`NOTION_CARD_DEVICE` に名前か UDID を入れる。
- ログは `~/Library/Logs/notion-card-install.log`。ビルドは `~/Library/Caches/notion-card-device`（worktree）で行い、手元の作業ツリーには触らない。

## 構成

| 場所 | 中身 |
|---|---|
| `NotionCard/` | iPhoneアプリ（SwiftUI）。画面と、端末に保存する層 |
| `NotionCardTests/` | アプリのテスト |
| `Packages/NotionKit/` | Swift Package。UIに依存しないので Mac で `swift test` できる。`NotionKit`（APIクライアント）と `NoteStore`（端末の保存と同期） |

### アプリ（NotionCard/）

- `AppModel`：アプリ全体の状態。`phase` で、初回の接続（S8）→ DBの追加（S7）→ 一覧（S1）を切り替える。
- `Auth/TokenStore.swift`：トークンをKeychainに保存（`AfterFirstUnlockThisDeviceOnly`）。接続時は `users/me` で確かめてから保存する。
- `Settings/AppSettings.swift`：登録したDBと、DBごとの「絞り込みに使う項目」。Application Support の JSON に、データ保護をかけて保存する（トークンは入れない）。
- `Views/`：画面。名前は screens.md の画面IDに対応（ConnectView = S8、AddDatabaseView = S7、DatabaseSettingsView = S9 など）。

### NotionKit

- `NotionClient`：APIの呼び出し。`Authorization` と `Notion-Version` を付け、間隔を空けて送る（平均3回/秒）。429は `Retry-After` だけ待って送り直す。401は `NotionError.unauthorized`。
- 共有ボタン（docs/editing.md 2.11）：画面は `ShareExtension/` と `NotionCard/Share/`、受け渡しと送信は NoteStore の `ShareContainer` / `ShareSender`。拡張は受け取ったものを App Group の `Share/Inbox/<ID>/` に置き、その場で送ってみる。残ったものはアプリの同期が送る。SQLiteは共有しない（2つのプロセスから同時に書いたり、二重に送ったりしないため）。共有の画面に出すタグとノートの一覧は、アプリが離れるときと同期のあとに `Share/context.json` に書く。トークンは Keychain の共有のグループに置く。
- `NotionTokenProvider`：トークンを持つ層。M1でKeychainの実装を足す。OAuthに切り替えるときもここを差し替える（仕様5.1）。
- `HTTPTransport`：通信の差し替え口。テストではモックを使う。
- `Models/`：ページ、データソース、ブロック、リッチテキスト。ブロックは仕様4.6の「最初に対応」だけ中身を読み、ほかは `.unsupported`。

### NoteStore

- `NoteStore`（actor）：SQLiteに保存する。表は `pages`（一覧と、本文を取ったときの `last_edited_time`）、`blocks`（本文のブロックをJSONのまま、親と順番つき）、`data_sources`（タグの選択肢と色）。
- `SyncEngine`：同期の手順（仕様4.8）。スキーマ → ページの一覧を全部 → 一覧に無いページを削除 → `last_edited_time` が変わったページだけ新しい順に本文を取る。本文は1ページずつ保存するので、途中で止まっても次の同期で続きから進む。
- 子ページ・子DBの中身は取らない（`Block.shouldFetchChildren`）。
- 保存先は `Application Support/Notes/notes.sqlite`。フォルダーに `completeUntilFirstUserAuthentication` のデータ保護をかける。
- 対応するブロックを増やしたとき（M8など）は、`schemaVersion` を上げてカードの冒頭と検索用の文字列だけ作り直す（本文はJSONのまま保存してあるので取り直さない）。
- `ImageCache` / `ImageLoader`：全文で開いた画像だけを `Application Support/Notes/Images/<ページID>/<ブロックID>-<最終更新>` に保存する。NotionのファイルURLは約1時間で切れるので、期限切れやダウンロード失敗のときは `GET /v1/blocks/{id}` で新しいURLを取り直す。画像の取得にはNotionのトークンを付けない。消えたページの画像は同期のあとに片付け、接続の解除で全部消す。

### アプリアイコン

- 元は `design/app-icon/` の SVG（通常・ダーク・ティンテッドの3つ）。オレンジ地に白いカードの束と黒いN。Nは文字ではなく図形にしてあるので、フォントに左右されない。
- 直したら `python3 scripts/export-app-icon.py`（要 `pip install cairosvg pillow`）で `AppIcon.appiconset` の PNG を書き出し直す。
- 通常とダークは透過なし、ティンテッドは透過ありの白黒（iOSが色を付ける）。角丸はiOSが付けるので、正方形のまま書き出す。
- NotionのロゴやNotionと紛らわしい見た目（白い四角に黒いセリフ体のNなど）は使わない（App Store公開時の商標のため）。

## テスト

```sh
swift test --package-path Packages/NotionKit   # NotionKit だけ（速い）
xcodebuild test -project NotionCard.xcodeproj -scheme NotionCard \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

| テスト | 確かめること | いつ回るか |
|---|---|---|
| NotionKit | 通信、同期、保存、送信 | PRごと |
| NotionCardTests | 画面の裏の処理、入力欄の動き | PRごと |
| NotionCardUITests の CoreFlowTests | よく使う動線3本（読む・書く・チェックする）を、画面を操作して最後まで | PRごと |
| NotionCardUITests の ScreenTests | 各画面の見た目（基準の画像と比べる） | 夜に1回（mainが変わった日だけ） |
| NotionCardUITests の MoreFlowTests | 残りの動線（接続、本文の編集、タグ、日付、検索、切り替え、オフライン、競合） | 夜に1回（mainが変わった日だけ） |

CI（GitHub Actions）は、1台のMacで続けて実行する。PRとmainでは速いiOS 18で、夜はiPhoneと同じiOS 26で回す。`docs/`・`design/`・一番上の `.md` だけのPRでは、Macでのテストは飛ばす。夜の実行が落ちたら「夜の画面のテストが落ちた」というissueができる。

GitHubのMacが足りず、割り当てられないまま打ち切られたCIは、`retry-unassigned.yml` が3回まで自動でやり直す。テストが本当に落ちたときはやり直さない。

- Keychainを使うテストがあるので、`CODE_SIGNING_ALLOWED=NO` にはしない（署名がないとKeychainが -34018 で失敗する）。CIはチームなしのローカル署名でビルドしている。

### 画面を操作するテスト

- 起動引数 `-uiTesting` で、見本のデータを持つ偽のNotion（`NotionCard/Testing/`、Debugビルドだけ）につなぐ。本物のNotion、Keychain、保存済みのノートには触らない。見本のデータに本人のノートを入れない（リポジトリは公開）。
- 新しい動線は MoreFlowTests に足す。CoreFlowTests はPRの待ち時間に直結するので、増やさない。
- 通らない経路：本物のNotion API、Keychain、Face ID、Notionアプリを開くこと、バックグラウンド更新。

### 画面の画像

- 基準の画像は `NotionCardUITests/__Snapshots__/iOS26/`。CIのMac（iPhone 17、iOS 26.2）で撮ったものだけを使う。手元のMacで撮ると画素がずれて合わない。
- 見た目を変えると、マージした日の夜の実行が「基準の画像と違う」で落ちる。先に確かめたいときは、GitHubのActionsの「CI」の「Run workflow」でブランチを選ぶと、全部のテストが回る。`scripts/accept-snapshots.sh <CIの実行の番号>` でCIが撮った画像に入れ替え、**画像を見て、意図した変更だけかを確かめてから**コミットする。違いを赤くした画像（`*.diff.png`）も、CIの成果物 `snapshots` にある。
- 時刻の表示、キーボードのキー、今日の日付など、撮るたびに変わる場所は塗りつぶして比べない。
- 画面を足したら、ScreenTests にも足す。

## Notion APIのバージョン

- `Notion-Version: 2026-03-11` を使う（`NotionClient.defaultVersion`）。
- 2025-09-03 から、DBは「データソース」の入れ物になった。ページを読むのは `POST /v1/data_sources/{id}/query`、スキーマは `GET /v1/data_sources/{id}`。DBの追加画面では `POST /v1/search` でデータソースを探す。
- 2026-03-11 で `archived` は `in_trash` に変わった（古い形も読めるようにしてある）。
- 2026-12-01 はクエリの結果がタイトルしか返さなくなる（`filter_properties` で項目を指定する）。上げるときは同期の実装で項目を指定してから。
- 参考：[Changes by version](https://developers.notion.com/reference/changes-by-version)
