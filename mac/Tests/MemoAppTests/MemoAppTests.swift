// Memo 파싱·직렬화, Layout 좌표 계산 및 MemoStore 파일 동작을 검증합니다.
import XCTest
@testable import MemoAppCore

final class MemoAppTests: XCTestCase {
    func testFrontMatterRoundTrip() {
        var memo = Memo(
            path: "/tmp/테스트.md",
            title: "한글 # 제목",
            body: "- [ ] 할 일\n본문 내용",
            color: "mint",
            pinned: "top",
            x: 150,
            y: 200,
            width: 340,
            height: 260,
            folded: false,
            hidden: false,
            important: true
        )
        let raw = memo.serialize()
        let parsed = Memo.parse(path: memo.path, text: raw)

        XCTAssertEqual(parsed.title, "한글 # 제목")
        XCTAssertEqual(parsed.body, "- [ ] 할 일\n본문 내용")
        XCTAssertEqual(parsed.color, "mint")
        XCTAssertEqual(parsed.pinned, "top")
        XCTAssertEqual(parsed.x, 150)
        XCTAssertEqual(parsed.y, 200)
        XCTAssertEqual(parsed.width, 340)
        XCTAssertEqual(parsed.height, 260)
        XCTAssertTrue(parsed.important)
    }

    func testPlainMarkdownGetsDefaults() {
        let parsed = Memo.parse(path: "/tmp/plain.md", text: "첫 번째 줄\n두 번째 줄")
        XCTAssertEqual(parsed.displayTitle, "첫 번째 줄")
        XCTAssertEqual(parsed.color, "yellow")
        XCTAssertEqual(parsed.pinned, "normal")
        XCTAssertEqual(parsed.height, 250)
    }

    func testTopDownAppKitCoordinateConversion() {
        let primaryHeight = 1080.0
        let topDown = CGRect(x: 100, y: 120, width: 320, height: 280)
        let appKit = Layout.topDownToAppKit(rect: topDown, primaryHeight: primaryHeight)
        let roundTrip = Layout.appKitToTopDown(rect: appKit, primaryHeight: primaryHeight)

        XCTAssertEqual(roundTrip.minX, topDown.minX, accuracy: 0.001)
        XCTAssertEqual(roundTrip.minY, topDown.minY, accuracy: 0.001)
        XCTAssertEqual(roundTrip.width, topDown.width, accuracy: 0.001)
        XCTAssertEqual(roundTrip.height, topDown.height, accuracy: 0.001)
    }

    func testMemoStoreCreateTrashAndRestore() {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MemoAppTest-\(UUID().uuidString)", isDirectory: true).path
        defer { try? FileManager.default.removeItem(atPath: tempRoot) }

        let store = MemoStore(root: tempRoot, startWatching: false)
        var created = store.create(folder: "업무", template: Memo(title: "테스트 메모", body: "내용"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: created.path))
        XCTAssertEqual(store.folderOf(created), "업무")

        store.trash(&created)
        XCTAssertTrue(store.isTrash(created))

        store.restore(&created)
        XCTAssertFalse(store.isTrash(created))
        XCTAssertEqual(store.folderOf(created), "업무")
    }
}
