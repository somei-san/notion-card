import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// ファイルのアップロード（写真をノートに入れるため。docs/editing.md 2.11）。
extension NotionClient {
    /// Notionの無料プランで送れる、1ファイルの大きさの上限。
    public static let maxUploadBytes = 5 * 1024 * 1024

    private struct FileUpload: Decodable {
        let id: String
    }

    /// ファイルを送り、ブロックに付けるためのIDを返す。1時間以内にブロックへ付けないと、Notionが捨てる。
    /// `POST /v1/file_uploads` → `POST /v1/file_uploads/{id}/send`
    public func uploadFile(_ data: Data, filename: String, contentType: String) async throws -> String {
        let create = try JSONSerialization.data(
            withJSONObject: ["mode": "single_part", "filename": filename, "content_type": contentType],
            options: [.sortedKeys]
        )
        let upload: FileUpload = try await send(Endpoint(method: "POST", path: "file_uploads", body: create))

        let boundary = "notion-card-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        _ = try await sendData(Endpoint(
            method: "POST",
            path: "file_uploads/\(upload.id)/send",
            body: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        ))
        return upload.id
    }
}
