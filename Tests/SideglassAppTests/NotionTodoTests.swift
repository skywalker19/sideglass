import Foundation
import SideglassCore
import XCTest
@testable import Sideglass

final class NotionTodoTests: XCTestCase {
    private static let sourceID = "12345678-1234-4234-8234-123456789abc"
    private static let legacyDatabaseID = "40000000-0000-4000-8000-000000000000"
    private static let pageID = "10000000-0000-4000-8000-000000000000"
    private static let checkedID = "20000000-0000-4000-8000-000000000000"
    private static let checkboxID = "done%3A"

    @MainActor
    func testBoardImportsOnlyUncheckedAndRemovesAfterConfirmedWrite() async throws {
        let fixture = Fixture()
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        XCTAssertEqual(sources.imported.map(\.importedID), [Self.pageID])
        sources.setShowCompleted(true)
        XCTAssertEqual(sources.imported.map(\.importedID), [Self.pageID])
        let task = try XCTUnwrap(sources.imported.first)

        try await sources.update(task, changes: TodoUpdate(isCompleted: true))

        let queriedField = await fixture.queriedField
        let completed = await fixture.completed
        XCTAssertEqual(queriedField, Self.checkboxID)
        XCTAssertTrue(completed)
        XCTAssertTrue(sources.imported.isEmpty)
        XCTAssertNil(sources.updatingNotion)
    }

    @MainActor
    func testRejectedWriteKeepsTaskAndSuccessfulTextEditKeepsIdentity() async throws {
        let fixture = Fixture(rejectCompletion: true)
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        let task = try XCTUnwrap(sources.imported.first)
        do {
            try await sources.update(task, changes: TodoUpdate(isCompleted: true))
            XCTFail("Expected the rejected write to propagate")
        } catch NotionTodoError.writeRejected {}
        XCTAssertEqual(sources.imported.first, task)
        XCTAssertNil(sources.updatingNotion)

        try await sources.update(task, changes: TodoUpdate(title: "修订标题", notes: ""))
        XCTAssertEqual(sources.imported.first?.id, task.id)
        XCTAssertEqual(sources.imported.first?.title, "修订标题")
        XCTAssertEqual(sources.imported.first?.notes, "")
        XCTAssertEqual(sources.imported.first?.isCompleted, false)
    }

    @MainActor
    func testMultipleCheckboxesRequireAnExplicitSelection() async throws {
        let fixture = Fixture(extraCheckbox: true)
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        XCTAssertEqual(Set(sources.notionCheckboxes.map(\.id)), [Self.checkboxID, "review"])
        XCTAssertTrue(sources.imported.isEmpty)
        let queriedBeforeSelection = await fixture.queriedField
        XCTAssertNil(queriedBeforeSelection)

        var config = try XCTUnwrap(sources.notionConfiguration)
        config.completionProperty = Self.checkboxID
        XCTAssertTrue(sources.configureNotion(config, credential: ""))
        await sources.refreshNow()?.value
        XCTAssertEqual(sources.imported.count, 1)
        XCTAssertEqual(sources.notionFields?.completion.id, Self.checkboxID)
    }

    @MainActor
    func testUncheckedWriteResponseDoesNotRemoveTask() async throws {
        let fixture = Fixture(confirmCompletion: false)
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        let task = try XCTUnwrap(sources.imported.first)
        do {
            try await sources.update(task, changes: TodoUpdate(isCompleted: true))
            XCTFail("A successful HTTP response without a checked value is not a confirmed write")
        } catch NotionTodoError.writeRejected {}
        XCTAssertEqual(sources.imported, [task])
    }

    func testSettingsPickerRetainsLegacyFieldNameAndPrefersStableID() {
        let checkboxes = [
            NotionField(id: "a", name: "完成"),
            NotionField(id: "b", name: "a"),
        ]
        XCTAssertEqual(NotionField.selection(for: "完成", in: checkboxes), "a")
        XCTAssertEqual(NotionField.selection(for: "a", in: checkboxes), "a")
        XCTAssertEqual(NotionField.selection(for: "旧状态字段", in: checkboxes), "")
    }

    @MainActor
    func testCreateUsesTheResolvedDataSourceAndStablePropertyIDs() async throws {
        let fixture = Fixture()
        let client = NotionTodoClient { request in try await fixture.load(request) }
        let configuration = NotionTodoConfiguration(dataSourceID: Self.legacyDatabaseID, notesProperty: "描述")
        let snapshot = try await client.fetch(configuration: configuration, token: "fixture-token")

        let task = try await client.create(
            fields: snapshot.fields, title: "  新的任务  ", notes: "  模拟描述  ", token: "fixture-token"
        )

        XCTAssertEqual(task.id, Self.pageID)
        XCTAssertEqual(task.title, "新的任务")
        XCTAssertEqual(task.notes, "模拟描述")
        XCTAssertFalse(task.isCompleted)
    }

    @MainActor
    func testCreateDistinguishesPermissionRejectionAndUncertainWrite() async throws {
        for status in [403, 503] {
            let fixture = Fixture(createStatus: status)
            let client = NotionTodoClient { request in try await fixture.load(request) }
            let configuration = NotionTodoConfiguration(dataSourceID: Self.sourceID, notesProperty: "描述")
            let snapshot = try await client.fetch(configuration: configuration, token: "fixture-token")

            do {
                _ = try await client.create(
                    fields: snapshot.fields, title: "模拟任务", notes: "模拟描述", token: "fixture-token"
                )
                XCTFail("Expected HTTP \(status) to surface as a create error")
            } catch NotionTodoError.creationPermissionDenied {
                XCTAssertEqual(status, 403)
            } catch NotionTodoError.creationUnconfirmed {
                XCTAssertEqual(status, 503)
            }
            let createRequests = await fixture.createRequests
            XCTAssertEqual(createRequests, 1)
        }
    }

    @MainActor
    func testCreateDoesNotDropNotesWhenMappingIsMissing() async throws {
        let fixture = Fixture()
        let client = NotionTodoClient { request in try await fixture.load(request) }
        let configuration = NotionTodoConfiguration(dataSourceID: Self.sourceID)
        let snapshot = try await client.fetch(configuration: configuration, token: "fixture-token")
        do {
            _ = try await client.create(
                fields: snapshot.fields, title: "模拟任务", notes: "模拟描述", token: "fixture-token"
            )
            XCTFail("Expected the unmapped notes to prevent the write")
        } catch NotionTodoError.invalidFieldMapping {}
        let createRequests = await fixture.createRequests
        XCTAssertEqual(createRequests, 0)
    }

    @MainActor
    func testDefaultDestinationAndCreatedNotionTaskReachTheBoard() async throws {
        let fixture = Fixture()
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(sources.defaultTodoDestination, .local)

        sources.setDefaultTodoDestination(.notion)
        XCTAssertEqual(sources.defaultTodoDestination, .local)
        await sources.refreshNow()?.value
        XCTAssertTrue(sources.canCreate(in: .notion))

        sources.setDefaultTodoDestination(.notion)
        XCTAssertEqual(sources.defaultTodoDestination, .notion)
        let created = try await sources.create(in: .notion, title: "新任务", notes: "模拟描述")
        XCTAssertEqual(created.source, .notion)
        XCTAssertEqual(created.importedID, Self.pageID)
        XCTAssertEqual(created.title, "新任务")
        XCTAssertEqual(sources.imported, [created])

        let client = NotionTodoClient { request in try await fixture.load(request) }
        let reopened = TodoSources(defaults: defaults, notion: client, readNotionCredential: { "fixture-token" })
        XCTAssertEqual(reopened.defaultTodoDestination, .notion)
    }

    @MainActor
    func testNotionNativeHyperlinksSurviveLoadingAndKeepPlainEditorValues() async throws {
        let (sources, suite, defaults) = try makeSources(Fixture(includesLinks: true))
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        let task = try XCTUnwrap(sources.imported.first)

        XCTAssertEqual(task.title, "测试任务")
        XCTAssertEqual(task.notes, "原始描述 本机资料")
        XCTAssertEqual(task.displayTitle.runs.compactMap(\.link).map(\.absoluteString), ["https://example.org/task"])
        XCTAssertEqual(task.displayNotes.runs.compactMap(\.link).map(\.absoluteString), ["https://example.org/read"])
        XCTAssertEqual(String(task.displayNotes.characters), task.notes)
    }

    @MainActor
    func testUndoReopensSameNotionPageAfterFilteredRefresh() async throws {
        let fixture = Fixture()
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        let task = try XCTUnwrap(sources.imported.first)
        try await sources.update(task, changes: TodoUpdate(isCompleted: true))
        await sources.refreshNow()?.value
        XCTAssertTrue(sources.imported.isEmpty)
        XCTAssertTrue(sources.canUndoCompletion(of: task))

        try await sources.undoCompletion(of: task)

        let requests = await fixture.checkboxWrites
        XCTAssertEqual(requests, [true, false])
        XCTAssertEqual(sources.imported.first?.id, task.id)
        XCTAssertEqual(sources.imported.first?.isCompleted, false)
        XCTAssertFalse(sources.canUndoCompletion(of: task))
    }

    @MainActor
    func testRejectedNotionUndoStaysAvailableUntilConfigurationChanges() async throws {
        let fixture = Fixture(rejectUndo: true)
        let (sources, suite, defaults) = try makeSources(fixture)
        defer { defaults.removePersistentDomain(forName: suite) }
        await sources.refreshNow()?.value
        let task = try XCTUnwrap(sources.imported.first)
        try await sources.update(task, changes: TodoUpdate(isCompleted: true))

        do {
            try await sources.undoCompletion(of: task)
            XCTFail("Expected Notion to reject undo")
        } catch NotionTodoError.writeRejected {}
        XCTAssertTrue(sources.imported.isEmpty)
        XCTAssertTrue(sources.canUndoCompletion(of: task))

        var config = try XCTUnwrap(sources.notionConfiguration)
        config.notesProperty = ""
        XCTAssertTrue(sources.configureNotion(config, credential: ""))
        await sources.refreshNow()?.value
        XCTAssertFalse(sources.canUndoCompletion(of: task))
    }

    @MainActor
    private func makeSources(_ fixture: Fixture) throws -> (TodoSources, String, UserDefaults) {
        let suite = "SideglassTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        var config = NotionTodoConfiguration()
        config.dataSourceID = Self.sourceID
        config.notesProperty = "描述"
        defaults.set(try JSONEncoder().encode(config), forKey: "sideglass.sources.notion")
        let client = NotionTodoClient { request in try await fixture.load(request) }
        return (TodoSources(defaults: defaults, notion: client, readNotionCredential: { "fixture-token" }), suite, defaults)
    }

    private actor Fixture {
        let rejectCompletion: Bool
        let extraCheckbox: Bool
        let confirmCompletion: Bool
        let includesLinks: Bool
        let rejectUndo: Bool
        let createStatus: Int
        var queriedField: String?
        var checkboxWrites: [Bool] = []
        var createRequests = 0
        var completed = false
        var title = "测试任务"
        var notes = "原始描述"

        init(
            rejectCompletion: Bool = false, extraCheckbox: Bool = false,
            confirmCompletion: Bool = true, includesLinks: Bool = false, rejectUndo: Bool = false,
            createStatus: Int = 200
        ) {
            self.rejectCompletion = rejectCompletion
            self.extraCheckbox = extraCheckbox
            self.confirmCompletion = confirmCompletion
            self.includesLinks = includesLinks
            self.rejectUndo = rejectUndo
            self.createStatus = createStatus
        }

        func load(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
            let url = try XCTUnwrap(request.url)
            let body = try request.httpBody.map { try JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? nil
            switch (request.httpMethod, url.path) {
            case ("GET", "/v1/data_sources/\(legacyDatabaseID)"):
                return try response(url, status: 404, payload: [:])
            case ("GET", "/v1/databases/\(legacyDatabaseID)"):
                return try response(url, payload: ["object": "database", "data_sources": [["id": sourceID]]])
            case ("GET", "/v1/data_sources/\(sourceID)"):
                var schema = [
                    "标题": ["id": "title", "type": "title"],
                    "描述": ["id": "notes", "type": "rich_text"],
                    "完成": ["id": checkboxID, "type": "checkbox"],
                ]
                if extraCheckbox { schema["复核"] = ["id": "review", "type": "checkbox"] }
                return try response(url, payload: ["object": "data_source", "id": sourceID, "properties": schema])
            case ("POST", "/v1/data_sources/\(sourceID)/query"):
                let filter = try XCTUnwrap(body?["filter"] as? [String: Any])
                queriedField = filter["property"] as? String
                XCTAssertEqual(filter["checkbox"] as? [String: Bool], ["equals": false])
                return try response(url, payload: [
                    "results": [
                        record(pageID, checked: completed), record(checkedID, checked: true),
                        record("30000000-0000-4000-8000-000000000000", checked: nil),
                    ],
                    "has_more": false,
                ])
            case ("POST", "/v1/pages"):
                createRequests += 1
                guard createStatus == 200 else { return try response(url, status: createStatus, payload: [:]) }
                XCTAssertEqual(request.value(forHTTPHeaderField: "Notion-Version"), "2025-09-03")
                XCTAssertEqual(body?["parent"] as? [String: String], ["type": "data_source_id", "data_source_id": sourceID])
                let properties = try XCTUnwrap(body?["properties"] as? [String: [String: Any]])
                XCTAssertEqual(Set(properties.keys), ["title", "notes", checkboxID])
                XCTAssertEqual(properties[checkboxID]?["checkbox"] as? Bool, false)
                title = try textContent(properties["title"]?["title"])
                notes = try textContent(properties["notes"]?["rich_text"])
                return try response(url, payload: record(pageID, checked: false))
            case ("PATCH", "/v1/pages/\(pageID)"):
                let properties = try XCTUnwrap(body?["properties"] as? [String: [String: Any]])
                if let checkbox = properties[checkboxID] {
                    XCTAssertEqual(Set(properties.keys), [checkboxID])
                    let requested = try XCTUnwrap(checkbox["checkbox"] as? Bool)
                    checkboxWrites.append(requested)
                    if requested ? rejectCompletion : rejectUndo {
                        return try response(url, status: 403, payload: [:])
                    }
                    completed = requested && confirmCompletion
                } else {
                    XCTAssertEqual(Set(properties.keys), ["title", "notes"])
                    let fragments = try XCTUnwrap(properties["title"]?["title"] as? [[String: Any]])
                    title = try XCTUnwrap((fragments.first?["text"] as? [String: String])?["content"])
                    XCTAssertEqual((properties["notes"]?["rich_text"] as? [Any])?.count, 0)
                    notes = ""
                }
                return try response(url, payload: record(pageID, checked: completed))
            default:
                XCTFail("Unexpected Notion request \(request.httpMethod ?? "") \(url.path)")
                return try response(url, status: 404, payload: [:])
            }
        }

        private func record(_ id: String, checked: Bool?) -> [String: Any] {
            let headline = includesLinks ? ["plain_text": " \(title)  ", "href": "https://example.org/task"] : ["plain_text": title]
            let description = includesLinks
                ? [["plain_text": " \(notes)", "href": "https://example.org/read"], ["plain_text": " 本机资料 ", "href": "file:///tmp/sample"]]
                : [["plain_text": notes]]
            var properties: [String: [String: Any]] = [
                "标题": ["id": "title", "type": "title", "title": [headline]],
                "描述": ["id": "notes", "type": "rich_text", "rich_text": description],
            ]
            if let checked { properties["完成"] = ["id": checkboxID, "type": "checkbox", "checkbox": checked] }
            return ["object": "page", "id": id, "properties": properties]
        }

        private func response(_ url: URL, status: Int = 200, payload: [String: Any]) throws -> (Data, HTTPURLResponse) {
            (try JSONSerialization.data(withJSONObject: payload),
             try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
        }

        private func textContent(_ value: Any?) throws -> String {
            let fragments = try XCTUnwrap(value as? [[String: Any]])
            XCTAssertEqual(fragments.count, 1)
            return try XCTUnwrap((fragments.first?["text"] as? [String: String])?["content"])
        }
    }
}
