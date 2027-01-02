import Foundation

/// タグ（マルチセレクトの選択肢）の並びと色をNotionで変える（docs/spec.md 4.2、issue #64）。
///
/// Notionには並べ替えや色だけの操作が無く、選択肢の全部を新しい順で送り直す。送らなかった選択肢は
/// ノートからも外れるので、送る直前に取り直し、今ある選択肢を全部入れて送る。
public struct TagReorderer: Sendable {
    public enum Failure: Error, Equatable {
        /// 選択肢が多く、1回で全部を送れない。
        case tooManyOptions
        /// 送ったのに、Notionの並びや色が送ったとおりになっていない。
        case notApplied
        /// タグの項目がNotionに無い。
        case missingProperty
    }

    private let client: NotionClient

    public init(client: NotionClient) {
        self.client = client
    }

    /// `names` の順に並べ替え、Notionの今のデータソースを返す。
    /// `names` に無い選択肢（Notionで足したばかりのタグなど）は、今の場所に残す。空なら並びは変えない。
    /// - Parameter colors: 色を変えるタグの名前と、新しい色
    public func reorder(
        _ names: [String], colors: [String: NotionColor] = [:], propertyID: String, dataSourceID: String
    ) async throws -> DataSource {
        let latest = try await client.dataSource(id: dataSourceID)
        guard let current = Self.options(propertyID, in: latest) else { throw Failure.missingProperty }
        let target = Self.recolored(Self.reordered(current, by: names), colors)
        guard target != current else { return latest }
        guard target.count <= TagCleaner.maxOptions else { throw Failure.tooManyOptions }

        let updated = try await client.setMultiSelectOptions(
            target, recoloring: Set(colors.keys), propertyID: propertyID, dataSourceID: dataSourceID
        )
        guard let applied = Self.options(propertyID, in: updated), applied.map(\.name) == target.map(\.name),
              applied.allSatisfy({ colors[$0.name] == nil || colors[$0.name] == $0.color })
        else { throw Failure.notApplied }
        return updated
    }

    /// `colors` にあるタグだけ色を変える。
    public static func recolored(_ options: [SelectOption], _ colors: [String: NotionColor]) -> [SelectOption] {
        options.map { option in
            colors[option.name].map { SelectOption(id: option.id, name: option.name, color: $0) } ?? option
        }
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
