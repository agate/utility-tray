import XCTest
@testable import UtilityTrayCore

final class MenuLinesTests: XCTestCase {
    func testPlainTitleAndSeparator() {
        let ls = parseMenuLines("Hello\n---\nWorld\n")
        XCTAssertEqual(ls.map(\.title), ["Hello", "", "World"])
        XCTAssertEqual(ls.map(\.isSeparator), [false, true, false])
        XCTAssertNil(ls[0].run)
    }

    func testParamsWithQuotes() {
        let l = parseMenuLines(#"node 42% | run="kill -TERM 123" confirm='Quit "node"?' refresh=true tooltip=pid123 color=#ff0000 sfimage=bolt"#)[0]
        XCTAssertEqual(l.title, "node 42%")
        XCTAssertEqual(l.run, "kill -TERM 123")
        XCTAssertEqual(l.confirm, "Quit \"node\"?")
        XCTAssertTrue(l.refresh)
        XCTAssertFalse(l.terminal)
        XCTAssertEqual(l.tooltip, "pid123")
        XCTAssertEqual(l.color, "#ff0000")
        XCTAssertEqual(l.sfimage, "bolt")
    }

    func testDepthAndNestedSeparator() {
        let ls = parseMenuLines("Top CPU\n--node | run=x\n-----\n--chrome | disabled=true\n")
        XCTAssertEqual(ls.map(\.depth), [0, 1, 1, 1])
        XCTAssertTrue(ls[2].isSeparator)
        XCTAssertEqual(ls[1].title, "node")
        XCTAssertTrue(ls[3].disabled)
    }

    func testTitleWithPipeButNoParamsKeepsText() {
        XCTAssertEqual(parseMenuLines("a | b")[0].title, "a | b")
        XCTAssertEqual(parseMenuLines("cat x | wc -l | run=y")[0].title, "cat x | wc -l")
    }

    func testSkipsBlankLinesAndStatusMarker() {
        XCTAssertEqual(parseMenuLines("\n  \nA\nUTILITY_TRAY_STATUS: x\n").map(\.title), ["A"])
    }

    func testTree() {
        let t = menuTree(parseMenuLines("A\n--A1\n----A1a\n--A2\nB\n"))
        XCTAssertEqual(t.map(\.line.title), ["A", "B"])
        XCTAssertEqual(t[0].children.map(\.line.title), ["A1", "A2"])
        XCTAssertEqual(t[0].children[0].children.map(\.line.title), ["A1a"])
    }
}
