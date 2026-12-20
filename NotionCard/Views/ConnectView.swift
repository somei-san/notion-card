import SwiftUI

/// S8 初回の接続。内部インテグレーションのトークンを貼り付ける（仕様5.1）。
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var token = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    /// 接続し直すとき（一覧の知らせから）に、つないだあと閉じる。
    private let onConnected: (() -> Void)?

    init(onConnected: (() -> Void)? = nil) {
        self.onConnected = onConnected
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("ntn_…", text: $token)
                        .textContentType(.password)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit(connect)
                } header: {
                    Text("インテグレーションのトークン")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Notionの「インテグレーション」で、自分用の内部インテグレーションを作ります。権限は「コンテンツを読む」と「コンテンツを更新する」だけにします。")
                        Text("2. 見たいデータベースを、そのインテグレーションに共有します。")
                        Text("3. トークンをコピーして、ここに貼り付けます。トークンはこの端末のKeychainにだけ保存します。")
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button(action: connect) {
                        HStack {
                            Text("接続する")
                            if isConnecting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isConnecting || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Notionにつなぐ")
        }
    }

    private func connect() {
        guard !isConnecting else { return }
        isConnecting = true
        errorMessage = nil
        Task {
            defer { isConnecting = false }
            do {
                try await model.connect(token: token)
                token = ""
                onConnected?()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

#Preview {
    ConnectView()
        .environment(AppModel(tokenStore: InMemoryTokenStore(), settingsStore: InMemorySettingsStore()))
}
