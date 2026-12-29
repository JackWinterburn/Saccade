import FormeModel
import Foundation

/// A database in a document. The block says which, and how it's shown there. The items aren't in it.
extension Block {
    static func database(_ id: UUID, shown view: Arrangement?) -> Block {
        var block = Block(.database, props: ["database": .string(id.uuidString)])
        if let view { block.arrangement = view }
        return block
    }

    var arrangement: Arrangement {
        get { Arrangement(props["view"]) }
        set { props["view"] = newValue.stored }
    }
}

extension BlockDocument {
    var databaseIDs: Set<UUID> { Set(blocks.compactMap(\.databaseID)) }
}
