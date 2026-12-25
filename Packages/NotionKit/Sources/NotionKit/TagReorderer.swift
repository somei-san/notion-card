import Foundation

/// タグ（マルチセレクトの選択肢）の並びをNotionで変える（docs/spec.md 4.2、issue #64）。
///
/// Notionには並べ替えだけの操作が無く、選択肢の全部を新しい順で送り直す。送らなかった選択肢は
/// ノートからも外れるので、送る直前に取り直し、今ある選択肢を全部入れて送る。
public struct TagReorderer: Sendable {
    public enum Failure: Error, Equatable {
        /// 選択肢が多く、1回で全部を送れない。
        case tooManyOptions
        /// 送ったのに、Notionの並びが送ったとおりになっていない。
        case notApplied
        /// タグの項目がNotionに無い。
        case missingProperty
    }

    private let client: NotionClient

    public init(client: NotionClient) {
        self.client = client
    }

    /// `names` の順に並べ替え、Notionの今のデータソースを返す。
    /// `names` に無い選択肢（Notionで足したばかりのタグなど）は、今の場所に残す。
    public func reorder(_ names: [String], propertyID: String, dataSourceID: String) async throws -> DataSource {
        let latest = try await client.dataSource(id: dataSourceID)
        guard let current = Self.options(propertyID, in: latest) else { throw Failure.missingProperty }
        let target = Self.reordered(current, by: names)
        guard target.map(\.name) != current.map(\.name) else { return latest }
        guard target.count <= TagCleaner.maxOptions else { throw Failure.tooManyOptions }

        let updated = try await client.setMultiSelectOptions(target, propertyID: propertyID, dataSourceID: dataSourceID)
        guard Self.options(propertyID, in: updated)?.map(\.name) == target.map(\.name) else { throw Failure.notApplied }
        return updated
    }

    /// `names` にある選択肢だけを、それらが今ある場所に `names` の順で入れ直す。選択肢は1つも減らない。
    public static func reordered(_ options: [SelectOption], by names: [String]) -> [SelectOption] {
        var byName: [String: SelectOption] = [:]
        for option in options where byName[option.name] == nil { byName[option.name] = option }
        var seen = Set<String>()
        var next = names.filter { seen.insert($0).inserted }.compactMap { byName[$0] }.makeIterator()
        let moved = seen
        return options.map { moved.contains($0.name) ? next.next() ?? $0 : $0 }
    }

    private static func options(_ id: String, in dataSource: DataSource) -> [SelectOption]? {
        dataSource.properties.values.first { $0.id == id && $0.type == "multi_select" }?.multiSelect?.options
    }
}
