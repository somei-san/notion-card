import Foundation
import NotionKit
@testable import NotionCard

/// パスとメソッドごとにレスポンスを決めておくモック。
final class StubTransport: HTTPTransport, @unchecked Sendable {
    struct Response {
        var status: Int
        var json: String
    }

    private let lock = NSLock()
    private var routes: [String: Response] = [:]
    private var _requests: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { _requests } }

    func stub(_ method: String, _ path: String, status: Int = 200, json: String) {
        lock.withLock { routes["\(method) \(path)"] = Response(status: status, json: json) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url!.path)"
        let response: Response = lock.withLock {
            _requests.append(request)
            return routes[key] ?? Response(
                status: 404,
                json: #"{"object":"error","status":404,"code":"object_not_found","message":"\#(key)"}"#
            )
        }
        let http = HTTPURLResponse(url: request.url!, statusCode: response.status, httpVersion: nil, headerFields: nil)!
        return (Data(response.json.utf8), http)
    }
}

enum Samples {
    static func richText(_ text: String) -> String {
        #"{"type":"text","text":{"content":"\#(text)","link":null},"plain_text":"\#(text)","href":null,"annotations":{"bold":false,"italic":false,"strikethrough":false,"underline":false,"code":false,"color":"default"}}"#
    }

    static func multiSelect(id: String, name: String, options: [String]) -> String {
        let opts = options.enumerated()
            .map { #"{"id":"o\#($0.offset)","name":"\#($0.element)","color":"blue"}"# }
            .joined(separator: ",")
        return #""\#(name)":{"id":"\#(id)","name":"\#(name)","type":"multi_select","multi_select":{"options":[\#(opts)]}}"#
    }

    static func dataSource(id: String, title: String, multiSelects: [String]) -> String {
        let properties = ([#""名前":{"id":"title","name":"名前","type":"title","title":{}}"#] + multiSelects)
            .joined(separator: ",")
        return #"{"object":"data_source","id":"\#(id)","title":[\#(richText(title))],"parent":{"type":"database_id","database_id":"db-\#(id)"},"properties":{\#(properties)}}"#
    }

    static func page(id: String, title: String) -> String {
        #"{"object":"page","id":"\#(id)","created_time":"2026-12-01T00:00:00.000Z","last_edited_time":"2026-12-18T00:00:00.000Z","in_trash":false,"url":"https://www.notion.so/\#(id)","properties":{"名前":{"id":"title","type":"title","title":[\#(richText(title))]}}}"#
    }

    static func paragraph(id: String, text: String) -> String {
        #"{"object":"block","id":"\#(id)","type":"paragraph","has_children":false,"last_edited_time":"2026-12-18T00:00:00.000Z","in_trash":false,"paragraph":{"rich_text":[\#(richText(text))],"color":"default"}}"#
    }

    static func toDo(id: String, text: String, checked: Bool) -> String {
        #"{"object":"block","id":"\#(id)","type":"to_do","has_children":false,"last_edited_time":"2026-12-18T00:00:00.000Z","in_trash":false,"to_do":{"rich_text":[\#(richText(text))],"checked":\#(checked),"color":"default"}}"#
    }

    static let me = #"{"object":"user","id":"bot-1","type":"bot","name":"notion-card"}"#
}
