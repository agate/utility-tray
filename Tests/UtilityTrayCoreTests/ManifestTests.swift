import XCTest
@testable import UtilityTrayCore

final class ManifestTests: XCTestCase {
    private func parse(_ json: String, folder: String = "bluetooth-restart") -> Result<PluginManifest, ManifestError> {
        parseManifest(Data(json.utf8), folderName: folder)
    }

    private let bluetooth = """
    {
      "id": "bluetooth-restart",
      "name": "Restart Bluetooth",
      "description": "Turn Bluetooth off and on, for when the keyboard will not connect.",
      "author": "agate",
      "version": "1.0.0",
      "icon": "keyboard",
      "permissions": ["bluetooth"],
      "requires": ["blueutil"],
      "actions": [
        { "title": "Restart Bluetooth", "run": "./restart.sh", "timeout": "30s" }
      ]
    }
    """

    func testParseDuration() {
        XCTAssertEqual(parseDuration("30s"), 30)
        XCTAssertEqual(parseDuration("5m"), 300)
        XCTAssertEqual(parseDuration("1h"), 3600)
        for bad in ["0s", "5", "-1m", "1.5h", "", "m"] { XCTAssertNil(parseDuration(bad), bad) }
    }

    func testParsesBluetoothManifest() throws {
        let m = try parse(bluetooth).get()
        XCTAssertEqual(m.id, "bluetooth-restart")
        XCTAssertEqual(m.name, "Restart Bluetooth")
        XCTAssertEqual(m.permissions, ["bluetooth"])
        XCTAssertEqual(m.requires, ["blueutil"])
        XCTAssertEqual(m.actions.count, 1)
        XCTAssertEqual(m.actions[0].run, "./restart.sh")
        XCTAssertEqual(m.actions[0].timeoutSeconds, 30)
    }

    func testDefaultsTimeoutTo60Seconds() throws {
        let m = try parse(#"{"id":"a","name":"A","actions":[{"title":"T","run":"true"}]}"#, folder: "a").get()
        XCTAssertEqual(m.actions[0].timeoutSeconds, 60)
    }

    func testIgnoresUnknownKeys() throws {
        let m = try parse(#"{"id":"a","name":"A","settings":{},"future":[1],"actions":[{"title":"T","run":"true"}]}"#, folder: "a").get()
        XCTAssertEqual(m.name, "A")
    }

    func testRejectsIdNotMatchingFolder() {
        XCTAssertEqual(parse(#"{"id":"a","name":"A","actions":[{"title":"T","run":"true"}]}"#, folder: "b"),
                       .failure(.idMismatch(id: "a", folder: "b")))
    }

    func testRejectsBadId() {
        for bad in ["Bad_Id", "-x", String(repeating: "a", count: 65)] {
            XCTAssertEqual(parse(#"{"id":"\#(bad)","name":"A","actions":[{"title":"T","run":"true"}]}"#, folder: bad),
                           .failure(.badId(bad)), bad)
        }
    }

    func testRejectsEmptyTitleOrRun() {
        XCTAssertEqual(parse(#"{"id":"a","name":"A","actions":[{"title":"T","run":" "}]}"#, folder: "a"),
                       .failure(.emptyField("actions[0].run")))
        XCTAssertEqual(parse(#"{"id":"a","name":"A","actions":[{"title":"","run":"x"}]}"#, folder: "a"),
                       .failure(.emptyField("actions[0].title")))
        XCTAssertEqual(parse(#"{"id":"a","name":"","actions":[{"title":"T","run":"x"}]}"#, folder: "a"),
                       .failure(.emptyField("name")))
    }

    func testRejectsBadTimeout() {
        XCTAssertEqual(parse(#"{"id":"a","name":"A","actions":[{"title":"Restart Bluetooth","run":"x","timeout":"soon"}]}"#, folder: "a"),
                       .failure(.badTimeout(action: "Restart Bluetooth", value: "soon")))
    }

    func testRejectsNoActions() {
        XCTAssertEqual(parse(#"{"id":"a","name":"A","actions":[]}"#, folder: "a"), .failure(.noActions))
        XCTAssertEqual(parse(#"{"id":"a","name":"A"}"#, folder: "a"), .failure(.noActions))
    }

    func testRejectsInvalidJSON() {
        guard case .failure(.invalidJSON) = parse("{", folder: "a") else { return XCTFail("expected invalidJSON") }
    }

    func testMissingNameIsMissingField() {
        XCTAssertEqual(parse(#"{"id":"a","actions":[{"title":"T","run":"x"}]}"#, folder: "a"), .failure(.missingField("name")))
    }

    func testErrorsDescribeThemselves() {
        XCTAssertEqual(ManifestError.idMismatch(id: "a", folder: "b").description, "id \"a\" does not match folder \"b\"")
        XCTAssertEqual(ManifestError.missingField("name").description, "missing field \"name\"")
    }

    func testParsesJobsAndMenu() throws {
        let m = try parse(#"{"id":"a","name":"A","jobs":[{"id":"sync","title":"Sync","run":"./s.sh","schedule":"daily 03:17","skipExitCodes":[2]}],"menu":{"run":"./menu.sh","refresh":"5m"}}"#, folder: "a").get()
        XCTAssertEqual(m.actions, [])
        XCTAssertEqual(m.jobs[0].id, "sync")
        XCTAssertEqual(m.jobs[0].timeoutSeconds, 1800)
        XCTAssertEqual(m.jobs[0].skipExitCodes, [2])
        XCTAssertEqual(m.menu?.run, "./menu.sh")
        XCTAssertEqual(m.menu?.refreshSeconds, 300)
    }

    func testMenuRefreshDefaultsToOnOpen() throws {
        let m = try parse(#"{"id":"a","name":"A","menu":{"run":"./menu.sh"}}"#, folder: "a").get()
        XCTAssertNil(m.menu?.refreshSeconds)
        let n = try parse(#"{"id":"a","name":"A","menu":{"run":"./menu.sh","refresh":"on-open"}}"#, folder: "a").get()
        XCTAssertNil(n.menu?.refreshSeconds)
    }

    func testRejectsBadJobs() {
        XCTAssertEqual(parse(#"{"id":"a","name":"A","jobs":[{"id":"j","title":"J","run":"x","schedule":"sometimes"}]}"#, folder: "a"),
                       .failure(.badSchedule(job: "J", value: "sometimes")))
        XCTAssertEqual(parse(#"{"id":"a","name":"A","jobs":[{"id":"Bad Id","title":"J","run":"x","schedule":"every 1h"}]}"#, folder: "a"),
                       .failure(.badId("Bad Id")))
        XCTAssertEqual(parse(#"{"id":"a","name":"A","jobs":[{"id":"j","title":"J","run":"x","schedule":"every 1h"},{"id":"j","title":"K","run":"x","schedule":"every 1h"}]}"#, folder: "a"),
                       .failure(.duplicateJob("j")))
        XCTAssertEqual(parse(#"{"id":"a","name":"A","jobs":[{"id":"j","title":"J","run":"x","schedule":"every 1h","timeout":"x"}]}"#, folder: "a"),
                       .failure(.badTimeout(action: "J", value: "x")))
        XCTAssertEqual(parse(#"{"id":"a","name":"A","menu":{"run":"x","refresh":"often"}}"#, folder: "a"),
                       .failure(.badRefresh("often")))
        XCTAssertEqual(parse(#"{"id":"a","name":"A","menu":{"run":" "}}"#, folder: "a"), .failure(.emptyField("menu.run")))
    }

    func testEncodesBackWithoutEmptyParts() throws {
        var m = try parse(#"{"id":"a","name":"A","actions":[{"title":"T","run":"true"}]}"#, folder: "a").get()
        m.description = "d"
        let data = try encodeManifest(m)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("jobs"), text)
        XCTAssertFalse(text.contains("menu"), text)
        XCTAssertFalse(text.contains("null"), text)
        XCTAssertEqual(try parseManifest(data, folderName: "a").get(), m)
    }

    func testActionAndJobIconsAreRead() throws {
        let json = """
        {"id":"x","name":"X","icon":"tray",
         "actions":[{"title":"A","run":"true","icon":"pencil"}],
         "jobs":[{"id":"j","title":"J","run":"true","schedule":"daily 03:17","icon":"clock"}]}
        """
        let m = try parseManifest(Data(json.utf8), folderName: "x").get()
        XCTAssertEqual(m.icon, "tray")
        XCTAssertEqual(m.actions[0].icon, "pencil")
        XCTAssertEqual(m.jobs[0].icon, "clock")
        let again = try parseManifest(encodeManifest(m), folderName: "x").get()
        XCTAssertEqual(again, m)
    }

    func testBlankIconIsRejected() {
        for json in [
            #"{"id":"x","name":"X","icon":" ","actions":[{"title":"A","run":"true"}]}"#,
            #"{"id":"x","name":"X","actions":[{"title":"A","run":"true","icon":""}]}"#,
            #"{"id":"x","name":"X","jobs":[{"id":"j","title":"J","run":"true","schedule":"daily 03:17","icon":""}]}"#,
        ] {
            guard case .failure(.emptyField(let f)) = parseManifest(Data(json.utf8), folderName: "x") else {
                return XCTFail("accepted: \(json)")
            }
            XCTAssertTrue(f.hasSuffix("icon"), f)
        }
    }
}
