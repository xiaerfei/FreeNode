import AppKit

final class BoardDocument: NSDocument {
    static let typeName = "com.xiaerfei.freenode.board"

    private struct File: Codable {
        static let currentVersion = 2
        var version: Int
        var elements: [Element]

        /// 版本 2 增加图片。没有图片的画板仍写成版本 1，旧版应用可以继续打开。
        init(elements: [Element]) {
            version = elements.contains { $0.kind == .image } ? 2 : 1
            self.elements = elements
        }
    }

    let board = Board()

    override init() {
        super.init()
        board.undoManager = undoManager
    }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        addWindowController(BoardWindowController(board: board))
    }

    override func data(ofType typeName: String) throws -> Data {
        let scene = board.pendingScene?() ?? board.scene
        return try JSONEncoder().encode(File(elements: scene.elements))
    }

    override func read(from data: Data, ofType typeName: String) throws {
        struct Header: Decodable { var version: Int }
        let header = try JSONDecoder().decode(Header.self, from: data)
        guard header.version <= File.currentVersion else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError, userInfo: [
                NSLocalizedDescriptionKey: "这个画板由更新版本的 FreeNode 创建",
                NSLocalizedRecoverySuggestionErrorKey: "请升级 FreeNode 后再打开。",
            ])
        }
        board.scene = BoardScene(elements: try JSONDecoder().decode(File.self, from: data).elements)
        board.selection = []
    }
}
