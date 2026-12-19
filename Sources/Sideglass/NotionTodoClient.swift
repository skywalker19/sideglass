import Foundation
import Security
import SideglassCore

struct NotionTodoConfiguration: Codable, Equatable, Sendable {
    var dataSourceID = ""
    var dueProperty = ""
    var notesProperty = ""
    var completionProperty = ""
}

enum NotionTodoError: LocalizedError {
    case invalidDataSource
    case invalidFieldMapping
    case chooseCheckbox([NotionField])
    case writeRejected
    case creationRejected
    case creationPermissionDenied
    case creationUnconfirmed
    case invalidCredential
    case permissionDenied
    case dataSourceNotFound
    case multipleDataSources
    case rateLimited(TimeInterval?)
    case unavailable(TimeInterval?)
    case timedOut
    case invalidResponse
    case responseTooLarge
    case paginationLimit
    case keychainUnavailable

    var invalidatesCache: Bool {
        switch self {
        case .invalidCredential, .permissionDenied, .dataSourceNotFound, .multipleDataSources, .chooseCheckbox, .invalidFieldMapping: true
        default: false
        }
    }

    var retryAfter: TimeInterval? {
        switch self {
        case .rateLimited(let seconds), .unavailable(let seconds): seconds
        default: nil
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidDataSource: "请检查 Notion 数据源 ID。"
        case .invalidFieldMapping: "请检查 Notion 字段映射的属性名和类型。"
        case .chooseCheckbox(let fields):
            fields.isEmpty ? "数据源里没有复选框属性，请先在 Notion 添加一个。" : "请选择用于完成待办的 Notion 复选框。"
        case .writeRejected: "Notion 未保存这次改动，请检查字段及集成的更新内容权限。"
        case .creationRejected: "Notion 拒绝新增待办，请检查数据源的字段映射。"
        case .creationPermissionDenied: "Notion 未授权新增待办，请给集成开启插入内容权限，并确认任务库已共享。"
        case .creationUnconfirmed: "暂时无法确认 Notion 是否已新增待办。请先在 Notion 核对，再决定是否重试。"
        case .invalidCredential: "Notion 连接凭据缺失、无效或已过期。"
        case .permissionDenied: "Notion 未授权读取此数据源。请检查连接的访问权限。"
        case .dataSourceNotFound: "找不到可读取的 Notion 数据源。请在「管理数据源」中核对 ID，并确认任务库已共享给当前集成。"
        case .multipleDataSources: "此 Notion 数据库包含多个数据源。请在「管理数据源」中复制所需数据源的 ID。"
        case .rateLimited: "Notion 请求过于频繁，请稍后再试。"
        case .unavailable: "暂时无法连接 Notion。"
        case .timedOut: "Notion 请求超时。"
        case .invalidResponse: "无法读取 Notion 的响应。"
        case .responseTooLarge: "Notion 返回的单页数据量过大。"
        case .paginationLimit: "Notion 待办超过单次同步上限。"
        case .keychainUnavailable: "无法访问 macOS 钥匙串中的 Notion 凭据。"
        }
    }
}

struct NotionField: Equatable, Identifiable, Sendable {
    let id: String
    let name: String

    static func selection(for value: String, in options: [Self]) -> String {
        if options.contains(where: { $0.id == value }) { return value }
        return options.first(where: { $0.name == value })?.id ?? ""
    }
}

struct NotionTaskFields: Equatable, Sendable {
    let dataSourceID: String
    let checkboxes: [NotionField]
    let completion: NotionField
    let title: NotionField
    let notes: NotionField?
    let due: NotionField?
}

struct NotionSnapshot: Sendable {
    let fields: NotionTaskFields
    let tasks: [ImportedTodo]
}

struct NotionTodoClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private static let host = "api.notion.com"
    private static let pagesPath = "/v1/pages"
    private static let apiVersion = "2025-09-03"
    private static let pageSize = 50
    private static let maxPages = 20
    private static let maxResponseBytes = 2 * 1_024 * 1_024
    private let transport: Transport?

    init(transport: Transport? = nil) {
        self.transport = transport
    }

    func fetch(configuration: NotionTodoConfiguration, token: String) async throws -> NotionSnapshot {
        try await withTransport { load in
            try await fetch(configuration: configuration, token: token, loadPage: load)
        }
    }

    func update(pageID: String, fields: NotionTaskFields, changes: TodoUpdate, token: String) async throws -> ImportedTodo {
        try await withTransport { load in
            try await update(pageID: pageID, fields: fields, changes: changes, token: token, loadPage: load)
        }
    }

    func create(fields: NotionTaskFields, title: String, notes: String, token: String) async throws -> ImportedTodo {
        guard let dataSourceID = Self.normalizedID(fields.dataSourceID) else { throw NotionTodoError.invalidDataSource }
        let values = TodoUpdate(title: title, notes: notes)
        guard values.isValid, let title = values.title, let notes = values.notes else {
            throw NotionTodoError.creationRejected
        }
        var properties: [String: PageUpdate.Property] = [
            fields.title.id: .title(title),
            fields.completion.id: .checkbox(false),
        ]
        if !notes.isEmpty {
            guard let field = fields.notes else { throw NotionTodoError.invalidFieldMapping }
            properties[field.id] = .notes(notes)
        }

        let credential = try validatedNotionCredential(token)
        var request = try Self.request(path: Self.pagesPath, credential: credential)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(PageCreation(parent: .init(dataSourceID: dataSourceID), properties: properties))
        try Task.checkCancellation()

        do {
            return try await withTransport { load in
                let body = try await Self.responseData(for: request, before: ContinuousClock.now + .seconds(18), loadPage: load)
                let page = try Self.decode(NotionPage.self, data: body, decoder: Self.decoder())
                guard let created = page.todo(fields: fields) else { throw NotionTodoError.creationUnconfirmed }
                return created
            }
        } catch NotionTodoError.timedOut, NotionTodoError.unavailable, NotionTodoError.invalidResponse,
                NotionTodoError.responseTooLarge, is CancellationError {
            // A create request may have reached Notion even if we lost the response.
            throw NotionTodoError.creationUnconfirmed
        }
    }

    private func withTransport<Result>(
        _ operation: (Transport) async throws -> Result
    ) async throws -> Result {
        if let transport { return try await operation(transport) }

        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        settings.timeoutIntervalForRequest = 12
        settings.timeoutIntervalForResource = 18
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: settings, delegate: RejectNotionRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        return try await operation { request in
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw NotionTodoError.invalidResponse }
            // Check failure status before streaming the response body.
            _ = try Self.checkedResponse(http, for: request)
            guard http.expectedContentLength <= Int64(Self.maxResponseBytes) else {
                throw NotionTodoError.responseTooLarge
            }
            var body = Data()
            for try await byte in stream {
                guard body.count < Self.maxResponseBytes else { throw NotionTodoError.responseTooLarge }
                body.append(byte)
            }
            return (body, http)
        }
    }

    private func fetch(
        configuration: NotionTodoConfiguration, token: String, loadPage: Transport
    ) async throws -> NotionSnapshot {
        guard let inputID = Self.normalizedID(configuration.dataSourceID) else {
            throw NotionTodoError.invalidDataSource
        }
        let credential = try validatedNotionCredential(token)
        let decoder = Self.decoder()
        let deadline = ContinuousClock.now + .seconds(45)
        let source: DataSourceResponse
        let metadataRequest = try Self.request(path: "/v1/data_sources/\(inputID)", credential: credential)

        do {
            let data = try await Self.responseData(for: metadataRequest, before: deadline, loadPage: loadPage)
            source = try Self.decode(DataSourceResponse.self, data: data, decoder: decoder)
        } catch NotionTodoError.dataSourceNotFound {
            let database = try Self.request(path: "/v1/databases/\(inputID)", credential: credential)
            let data = try await Self.responseData(for: database, before: deadline, loadPage: loadPage)
            let metadata = try Self.decode(DatabaseResponse.self, data: data, decoder: decoder)
            guard metadata.object == "database" else { throw NotionTodoError.invalidResponse }
            guard metadata.dataSources.count <= 1 else { throw NotionTodoError.multipleDataSources }
            guard let sourceID = metadata.dataSources.first.flatMap({ Self.normalizedID($0.id) }) else {
                throw NotionTodoError.dataSourceNotFound
            }
            try await Task.sleep(for: .milliseconds(350))
            let request = try Self.request(path: "/v1/data_sources/\(sourceID)", credential: credential)
            let dataSource = try await Self.responseData(for: request, before: deadline, loadPage: loadPage)
            source = try Self.decode(DataSourceResponse.self, data: dataSource, decoder: decoder)
        }

        guard source.object == "data_source", let dataSourceID = Self.normalizedID(source.id) else {
            throw NotionTodoError.invalidResponse
        }
        let fields = try source.taskFields(for: configuration, dataSourceID: dataSourceID)
        var todos: [ImportedTodo] = []
        var ids = Set<String>()
        var cursors = Set<String>()
        var cursor: String?

        for _ in 0..<Self.maxPages {
            try Task.checkCancellation()
            if cursor != nil { try await Task.sleep(for: .milliseconds(350)) }
            let request = try Self.queryRequest(
                dataSourceID: dataSourceID, cursor: cursor, checkbox: fields.completion.id, credential: credential
            )
            let body = try await Self.responseData(for: request, before: deadline, loadPage: loadPage)
            let page = try Self.decode(QueryResponse.self, data: body, decoder: decoder)
            guard page.results.count <= Self.pageSize else { throw NotionTodoError.invalidResponse }
            for record in page.results {
                if let task = record.todo(fields: fields), !task.isCompleted, ids.insert(task.id).inserted {
                    todos.append(task)
                }
            }
            guard page.hasMore else { return NotionSnapshot(fields: fields, tasks: todos) }
            guard let next = page.nextCursor, !next.isEmpty, next.utf8.count <= 4_096,
                  cursors.insert(next).inserted else { throw NotionTodoError.invalidResponse }
            cursor = next
        }
        throw NotionTodoError.paginationLimit
    }

    private func update(
        pageID: String, fields: NotionTaskFields, changes: TodoUpdate, token: String, loadPage: Transport
    ) async throws -> ImportedTodo {
        guard let pageID = Self.normalizedID(pageID), changes.isValid, !changes.isEmpty else {
            throw NotionTodoError.writeRejected
        }
        var properties: [String: PageUpdate.Property] = [:]
        if let completed = changes.isCompleted { properties[fields.completion.id] = .checkbox(completed) }
        if let title = changes.title { properties[fields.title.id] = .title(title) }
        if let notes = changes.notes {
            guard let field = fields.notes else { throw NotionTodoError.invalidFieldMapping }
            properties[field.id] = .notes(notes)
        }

        let credential = try validatedNotionCredential(token)
        var request = try Self.request(path: "/v1/pages/\(pageID)", credential: credential)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(PageUpdate(properties: properties))
        let body = try await Self.responseData(for: request, before: ContinuousClock.now + .seconds(18), loadPage: loadPage)
        let page = try Self.decode(NotionPage.self, data: body, decoder: Self.decoder())
        guard let updated = page.todo(fields: fields), updated.id == pageID,
              changes.isCompleted.map({ $0 == updated.isCompleted }) ?? true,
              changes.title.map({ $0 == updated.title }) ?? true,
              changes.notes.map({ $0 == updated.notes }) ?? true else { throw NotionTodoError.writeRejected }
        return updated
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private static func decode<T: Decodable>(_ type: T.Type, data: Data, decoder: JSONDecoder) throws -> T {
        guard let result = try? decoder.decode(type, from: data) else { throw NotionTodoError.invalidResponse }
        return result
    }

    private static func request(path: String, credential: String) throws -> URLRequest {
        guard let url = URL(string: "https://\(host)\(path)") else { throw NotionTodoError.invalidDataSource }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
        request.setValue(apiVersion, forHTTPHeaderField: "Notion-Version")
        return request
    }

    private static func queryRequest(
        dataSourceID: String, cursor: String?, checkbox: String, credential: String
    ) throws -> URLRequest {
        var request = try request(path: "/v1/data_sources/\(dataSourceID)/query", credential: credential)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(QueryBody(pageSize: pageSize, startCursor: cursor, filter: .init(property: checkbox)))
        return request
    }

    private static func responseData(
        for request: URLRequest,
        before deadline: ContinuousClock.Instant,
        loadPage: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    ) async throws -> Data {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw NotionTodoError.timedOut }

        let (body, response): (Data, HTTPURLResponse)
        do {
            (body, response) = try await loadPage(request)
        } catch let error as NotionTodoError {
            throw error
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            if (error as? URLError)?.code == .timedOut { throw NotionTodoError.timedOut }
            throw NotionTodoError.unavailable(nil)
        }

        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw NotionTodoError.timedOut }
        _ = try checkedResponse(response, for: request)
        guard body.count <= maxResponseBytes else { throw NotionTodoError.responseTooLarge }
        return body
    }

    private static func checkedResponse(_ response: URLResponse, for request: URLRequest) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme == "https", http.url?.host == host
        else { throw NotionTodoError.invalidResponse }
        let creating = request.httpMethod == "POST" && request.url?.path == pagesPath
        let updating = request.httpMethod == "PATCH"
        let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
            .flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            .flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        switch http.statusCode {
        case 200: return http
        case 400:
            if creating { throw NotionTodoError.creationRejected }
            throw updating ? NotionTodoError.writeRejected : NotionTodoError.invalidFieldMapping
        case 401: throw NotionTodoError.invalidCredential
        case 403:
            if creating { throw NotionTodoError.creationPermissionDenied }
            throw updating ? NotionTodoError.writeRejected : NotionTodoError.permissionDenied
        case 404: throw NotionTodoError.dataSourceNotFound
        case 429, 529: throw NotionTodoError.rateLimited(retryAfter)
        case 500...599: throw NotionTodoError.unavailable(retryAfter)
        default: throw NotionTodoError.invalidResponse
        }
    }

    static func compactID(_ text: String) -> String? {
        normalizedID(text)?.replacingOccurrences(of: "-", with: "")
    }

    static func normalizedID(_ text: String) -> String? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let uuid = UUID(uuidString: input) { return uuid.uuidString.lowercased() }
        guard input.utf8.count == 32,
              input.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        let digits = Array(input)
        let separated = [digits[0..<8], digits[8..<12], digits[12..<16], digits[16..<20], digits[20..<32]]
            .map { String($0) }.joined(separator: "-")
        return separated.lowercased()
    }
}

private final class RejectNotionRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct QueryBody: Encodable {
    struct Filter: Encodable {
        struct Checkbox: Encodable { let equals = false }

        let property: String
        let checkbox = Checkbox()
    }

    let pageSize: Int
    let startCursor: String?
    let filter: Filter

    enum CodingKeys: String, CodingKey {
        case pageSize = "page_size"
        case startCursor = "start_cursor"
        case filter
    }
}

private struct QueryResponse: Decodable {
    let results: [NotionPage]
    let hasMore: Bool
    let nextCursor: String?
}

private struct DatabaseResponse: Decodable {
    struct DataSource: Decodable { let id: String }

    let object: String
    let dataSources: [DataSource]
}

private struct DataSourceResponse: Decodable {
    struct Property: Decodable {
        let id: String
        let type: String
    }
    let id: String
    let object: String
    let properties: [String: Property]

    func taskFields(for configuration: NotionTodoConfiguration, dataSourceID: String) throws -> NotionTaskFields {
        func fields(of type: String) -> [NotionField] {
            properties.compactMap { name, property in
                property.type == type ? NotionField(id: property.id, name: name) : nil
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        let checkboxes = fields(of: "checkbox")
        let identifier = configuration.completionProperty
        let selection = NotionField.selection(for: identifier, in: checkboxes)
        let selected = identifier.isEmpty && checkboxes.count == 1
            ? checkboxes.first : checkboxes.first { $0.id == selection }
        guard let selected else { throw NotionTodoError.chooseCheckbox(checkboxes) }
        guard let title = fields(of: "title").first else { throw NotionTodoError.invalidFieldMapping }

        // Optional mappings can be supplied as names or IDs.
        func optionalField(_ name: String, type: String) throws -> NotionField? {
            guard !name.isEmpty else { return nil }
            guard let field = fields(of: type).first(where: { $0.id == name || $0.name == name }) else {
                throw NotionTodoError.invalidFieldMapping
            }
            return field
        }

        return NotionTaskFields(
            dataSourceID: dataSourceID, checkboxes: checkboxes, completion: selected, title: title,
            notes: try optionalField(configuration.notesProperty, type: "rich_text"),
            due: try optionalField(configuration.dueProperty, type: "date")
        )
    }
}

private struct PageUpdate: Encodable {
    enum Property: Encodable {
        case checkbox(Bool)
        case title(String)
        case notes(String)

        private struct Fragment: Encodable {
            struct TextValue: Encodable { let content: String }
            let type = "text"
            let text: TextValue
        }

        private enum CodingKeys: String, CodingKey {
            case checkbox, title
            case richText = "rich_text"
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .checkbox(let value): try container.encode(value, forKey: .checkbox)
            case .title(let value): try container.encode(fragments(value), forKey: .title)
            case .notes(let value): try container.encode(fragments(value), forKey: .richText)
            }
        }

        private func fragments(_ value: String) -> [Fragment] {
            value.isEmpty ? [] : [Fragment(text: .init(content: value))]
        }
    }

    let properties: [String: Property]
}

private struct PageCreation: Encodable {
    struct Parent: Encodable {
        let type = "data_source_id"
        let dataSourceID: String

        enum CodingKeys: String, CodingKey {
            case type
            case dataSourceID = "data_source_id"
        }
    }

    let parent: Parent
    let properties: [String: PageUpdate.Property]
}

private struct NotionPage: Decodable {
    let id: String
    let object: String
    let url: String?
    let archived: Bool?
    let inTrash: Bool?
    let properties: [String: NotionProperty]?

    func todo(fields: NotionTaskFields) -> ImportedTodo? {
        guard object == "page", archived != true, inTrash != true,
              let id = NotionTodoClient.normalizedID(id), properties != nil,
              let title = property(fields.title)?.content(limit: 1_000), !title.plain.isEmpty,
              let completed = property(fields.completion)?.checkbox else { return nil }

        let notes = fields.notes.flatMap { property($0)?.content(limit: 10_000) }
        return ImportedTodo(
            id: id, title: title.plain, notes: notes?.plain ?? "",
            dueAt: fields.due.flatMap { property($0)?.date?.value },
            isCompleted: completed, originalURL: url.flatMap(Self.safeOriginalURL),
            linkedTitle: title.linked, linkedNotes: notes?.linked
        )
    }

    private func property(_ field: NotionField) -> NotionProperty? {
        guard let properties else { return nil }
        if let named = properties[field.name], named.id == field.id { return named }
        return properties.values.first { $0.id == field.id }
    }

    private static func safeOriginalURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4_096,
              var link = URLComponents(string: raw),
              link.scheme?.lowercased() == "https",
              let hostname = link.host?.lowercased(),
              hostname == "notion.so" || hostname == "www.notion.so" ||
                  hostname == "notion.site" || hostname.hasSuffix(".notion.site"),
              link.user == nil, link.password == nil,
              link.port == nil || link.port == 443
        else { return nil }
        link.query = nil
        link.fragment = nil
        return link.url
    }
}

private struct NotionProperty: Decodable {
    struct Fragment: Decodable {
        let plainText: String
        let href: String?

        var webURL: URL? {
            guard let href, href.utf8.count <= 4_096, let url = URL(string: href),
                  WebLinkText.isWebURL(url) else { return nil }
            return url
        }
    }

    struct DueDate: Decodable {
        let start: String
        let timeZone: String?

        var value: Date? {
            guard start.utf8.count <= 64 else { return nil }
            if start.utf8.count == 10 {
                let formatter = calendarDateFormatter(zone: .autoupdatingCurrent)
                formatter.dateFormat = "yyyy-MM-dd"
                return formatter.date(from: start)
            }
            if let timeZone, let zone = TimeZone(identifier: timeZone) {
                let formatter = calendarDateFormatter(zone: zone)
                if start.contains(".") {
                    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
                } else {
                    formatter.dateFormat = start.utf8.count == 16 ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd'T'HH:mm:ss"
                }
                return formatter.date(from: start)
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: start) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: start)
        }

        private func calendarDateFormatter(zone: TimeZone) -> DateFormatter {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = zone
            formatter.isLenient = false
            return formatter
        }
    }

    let id: String?
    let type: String
    let title: [Fragment]?
    let richText: [Fragment]?
    let date: DueDate?
    let checkbox: Bool?

    func content(limit: Int) -> (plain: String, linked: AttributedString?)? {
        guard let fragments = type == "title" ? title : richText else { return nil }
        let plain = String(fragments.map(\.plainText).joined().trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        guard fragments.contains(where: { $0.webURL != nil }) else { return (plain, nil) }

        var linked = AttributedString()
        for fragment in fragments {
            if let url = fragment.webURL {
                var display = AttributedString(fragment.plainText)
                display.link = url
                linked.append(display)
            } else {
                linked.append(WebLinkText.displayingLinks(in: fragment.plainText))
            }
        }
        let characters = linked.characters
        guard let start = characters.firstIndex(where: { !$0.isWhitespace }),
              let last = characters.lastIndex(where: { !$0.isWhitespace }) else { return (plain, nil) }
        let visible = characters[start...last].prefix(limit)
        return (plain, AttributedString(linked[visible.startIndex..<visible.endIndex]))
    }

}

enum NotionCredentialStore {
    private static let service = SideglassBuild.isDebugBundle ? "org.sideglass.notion.debug" : "org.sideglass.notion"
    private static let account = "integration"

    static func read() throws -> String? {
        var query = itemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let credential = String(data: data, encoding: .utf8)
        else { throw NotionTodoError.keychainUnavailable }
        return try validatedNotionCredential(credential)
    }

    static func save(_ token: String) throws {
        let data = Data(try validatedNotionCredential(token).utf8)
        let query = itemQuery
        let attributes = [kSecValueData as String: data] as CFDictionary
        let update = SecItemUpdate(query as CFDictionary, attributes)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw NotionTodoError.keychainUnavailable }

        var item = query
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess { return }
        if status == errSecDuplicateItem, SecItemUpdate(query as CFDictionary, attributes) == errSecSuccess {
            return
        }
        throw NotionTodoError.keychainUnavailable
    }

    static func remove() throws {
        let status = SecItemDelete(itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NotionTodoError.keychainUnavailable
        }
    }

    private static var itemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            // The credential belongs to this device and the login keychain.
            kSecAttrSynchronizable as String: false,
        ]
    }
}

private func validatedNotionCredential(_ input: String) throws -> String {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.utf8.count <= 4_096,
          value.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw NotionTodoError.invalidCredential }
    return value
}
