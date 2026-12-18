import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Bind an OpenAPI operation to its original origin, method and path, or a
/// Composio action to a specific toolkit version. These are never model input.
enum LabCatalogRoute: Codable, Equatable {
    case get(String)
    case composio(String)
    var isHTTPGet: Bool { if case .get = self { return true }; return false }
}

@MainActor enum LabCatalogTransport {
    typealias Object = [String:Any]

    private static func request(_ url:URL, row:LabServiceAccount) -> URLRequest {
        var request = URLRequest(url:url)
        if !row.token.access.isEmpty {
            request.setValue(row.apiKey ? row.token.access : "Bearer " + row.token.access,
                             forHTTPHeaderField:row.apiKey ? "x-api-key" : "Authorization")
        }
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        return request
    }
    private static func basePath(_ schema:Object, url:URL) throws -> String {
        guard let version = schema["openapi"] as? String, version.hasPrefix("3.") else { throw DirectError.rejected }
        guard let raw = schema["servers"] else { return "" }
        guard let servers = raw as? [Object], let host = servers.first?["url"] as? String else { throw DirectError.invalid }
        if host == "/" { return "" }
        guard let server = URL(string:host,relativeTo:url)?.absoluteURL, server.host == url.host,
              LabServiceRules.server(server.absoluteString) != nil,
              server.path.range(of:#"^[a-zA-Z0-9._/-]*$"#,options:.regularExpression) != nil else { throw DirectError.invalid }
        let path = server.path
        guard !path.contains("//"), path.split(separator:"/").allSatisfy({
            $0 != "." && $0 != ".." && LabMCPTool.safeName(String($0))
        }) else { throw DirectError.invalid }
        return path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    // Many OpenAPI documents reuse named parameters and scalar schemas.
    // Resolve only exact local component paths, with no external fetch or merge.
    private static func component(_ input:Object,kind:String,in components:Object) -> Object? {
        var current = input
        var seen = Set<String>()
        let prefix = "#/components/" + kind + "/"
        while let raw = current["$ref"] {
            guard current.count == 1, let ref = raw as? String, ref.hasPrefix(prefix),
                  seen.count < 8, seen.insert(ref).inserted else { return nil }
            let key = String(ref.dropFirst(prefix.count))
            guard key.range(of:#"^[A-Za-z0-9._-]{1,128}$"#,options:.regularExpression) != nil,
                  let entries = components[kind] as? Object,
                  let node = entries[key] as? Object else { return nil }
            current = node
        }
        return current
    }
    static func parseAPI(_ schema:Object,url:URL) throws -> [LabMCPTool] {
        let base = try basePath(schema,url:url)
        let components = schema["components"] as? Object ?? [:]
        guard let paths = schema["paths"] as? [String:Object], paths.count <= 1200 else { throw DirectError.large }
        var result = [LabMCPTool]()
        var names = Set<String>()
        endpoints: for (path,item) in paths {
            guard path.hasPrefix("/"), !path.contains("//"), !path.contains(".."),
                  path.range(of:#"^/(?:[A-Za-z0-9_./~-]|\{[A-Za-z0-9_.-]+\})+$"#,options:.regularExpression) != nil,
                  item["servers"] == nil, let operation = item["get"] as? Object,
                  operation["servers"] == nil, operation["requestBody"] == nil,
                  operation["deprecated"] as? Bool != true,
                  let id = operation["operationId"] as? String,
                  LabMCPTool.safeName(id), names.insert(id).inserted,
                  path.split(separator:"/").allSatisfy({ LabMCPTool.safeName(String($0).trimmingCharacters(in:CharacterSet(charactersIn:"{}"))) }),
                  let common = (item["parameters"] ?? [Object]()) as? [Object],
                  let params = (operation["parameters"] ?? [Object]()) as? [Object] else { continue }
            var required = [String](), properties = [String:Object]()
            var unresolved = path
            for definition in common + params {
                guard let param = component(definition,kind:"parameters",in:components),
                      let name = param["name"] as? String, properties[name] == nil,
                      let location = param["in"] as? String, ["query","path"].contains(location),
                      let field = param["schema"] as? Object,
                      let shape = component(field,kind:"schemas",in:components), let type = shape["type"] as? String,
                      ["string","number","integer","boolean"].contains(type) else { continue endpoints }
                if location == "path" {
                    guard unresolved.contains("{\(name)}") else { continue endpoints }
                    unresolved = unresolved.replacingOccurrences(of:"{\(name)}",with:"")
                }
                if location == "path" || param["required"] as? Bool == true { required.append(name) }
                properties[name] = shape
            }
            guard !unresolved.contains("{") else { continue }
            let input:Object = ["type":"object","properties":properties,"required":required.sorted()]
            let descriptor:Object = ["name":id,"inputSchema":input,"description":operation["summary"] as? String ?? "",
                                     "annotations":["readOnlyHint":true]]
            if let tool = LabMCPTool(descriptor,route:.get(base + path)) { result.append(tool) }
            guard result.count <= 200 else { throw DirectError.large }
        }
        return result.sorted { $0.name < $1.name }
    }

    static func getURL(_ row:LabServiceAccount, path:String, arguments:Object) throws -> URL {
        guard let source = LabServiceRules.server(row.client),
              var parts = URLComponents(url:source,resolvingAgainstBaseURL:false) else { throw DirectError.invalid }
        var resolved = path
        var query = [String:String]()
        for (name,value) in arguments {
            let text:String
            if let string = value as? String { text = string }
            else { text = String(decoding:try JSONSerialization.data(withJSONObject:value,options:.fragmentsAllowed),as:UTF8.self) }
            let placeholder = "{\(name)}"
            if resolved.contains(placeholder) {
                guard text != ".", text != "..", text.range(of:#"^[a-zA-Z0-9._~-]{1,256}$"#,options:.regularExpression) != nil else { throw DirectError.invalid }
                resolved = resolved.replacingOccurrences(of:placeholder,with:text)
            } else { query[name] = text }
        }
        guard resolved.hasPrefix("/"), !resolved.contains("{"), !resolved.contains("//") else { throw DirectError.invalid }
        parts.path = resolved
        if !query.isEmpty { parts.percentEncodedQuery = LabServiceRules.form(query) }
        guard let url = parts.url, url.host == source.host, url.absoluteString.utf8.count <= 8192 else { throw DirectError.invalid }
        return url
    }

    private static func composioTools(_ row:LabServiceAccount, slug:String) async throws -> [LabMCPTool] {
        let key = row.token.access
        guard try await LabServices.privateAccounts(user:row.client,key:key).contains(where:{
            $0.id == row.subject && $0.slug == slug && $0.status == "ACTIVE"
        }) else { throw DirectError.changed }
        var tools = [LabMCPTool](), names = Set<String>(), seen = Set<String>()
        var query = ["toolkit_slug":slug,"tags":"readOnlyHint","limit":"50"]
        for _ in 0..<8 {
            guard let url = URL(string:LabCatalogPackage.composioURL + "/tools?" + LabServiceRules.form(query)) else { throw DirectError.invalid }
            let data = try await LabServices.request(request(url,row:row))
            guard let items = data["items"] as? [Object] else { throw DirectError.rejected }
            for item in items {
                guard let name = item["slug"] as? String, name.hasPrefix(slug.uppercased() + "_"),
                      LabMCPTool.safeName(name), names.insert(name).inserted,
                      let toolkit = item["toolkit"] as? Object, toolkit["slug"] as? String == slug,
                      let tags = item["tags"] as? [String], tags.contains("readOnlyHint"),
                      Set(tags).isDisjoint(with:["createHint","updateHint","destructiveHint"]),
                      item["is_deprecated"] as? Bool != true,
                      let version = item["version"] as? String, version.range(of:#"^[A-Za-z0-9._-]{1,64}$"#,options:.regularExpression) != nil,
                      var input = item["input_parameters"] as? Object else { continue }
                if input["type"] == nil, let dictionary = input as? [String:Object] {
                    let required = dictionary.filter { $0.value["required"] as? Bool == true }.keys.sorted()
                    input = ["type":"object","properties":dictionary.mapValues { $0.filter { $0.key != "required" } },"required":required]
                }
                let descriptor:Object = ["name":name,"inputSchema":input,"description":item["description"] as? String ?? "",
                                         "annotations":["readOnlyHint":true]]
                if let tool = LabMCPTool(descriptor,route:.composio(version)) { tools.append(tool) }
                guard tools.count <= 200 else { throw DirectError.large }
            }
            guard let cursor = data["next_cursor"] as? String, !cursor.isEmpty else { return tools.sorted { $0.name < $1.name } }
            guard cursor.utf8.count <= 2048, seen.insert(cursor).inserted else { throw DirectError.rejected }
            query["cursor"] = cursor
        }
        throw DirectError.large
    }

    static func list(_ row:LabServiceAccount) async throws -> [LabMCPTool] {
        let tools:[LabMCPTool]
        switch row.mode {
        case .openAPI:
            guard let url = LabServiceRules.server(row.client) else { throw DirectError.invalid }
            tools = try parseAPI(try await LabServices.request(request(url,row:row)),url:url)
        case .composio:
            guard let slug = row.toolkit, row.apiKey, row.service == nil, slug != "gmail" else { throw DirectError.invalid }
            tools = try await composioTools(row,slug:slug)
        case .mcp: tools = try await LabMCP.catalog(row.client,secret:row.token.access,apiKey:row.apiKey)
        case .direct: throw DirectError.invalid
        }
        guard !tools.isEmpty else { throw DirectError.notReady }
        return tools
    }

    static func call(_ row:LabServiceAccount,tool:LabMCPTool,arguments:String,check:@MainActor () throws -> Void) async throws -> String {
        guard tool.accepts(arguments),
              let params = try JSONSerialization.jsonObject(with:Data(arguments.utf8)) as? Object else { throw DirectError.invalid }
        if row.mode == .mcp {
            return try await LabMCP.call(row.client,secret:row.token.access,apiKey:row.apiKey,tool:tool,arguments:arguments,check:check)
        }
        guard try await list(row).contains(tool) else { throw DirectError.changed }
        try check()
        let result: Any
        switch (row.mode, tool.route) {
        case (.openAPI,.get(let path)):
            let url = try getURL(row,path:path,arguments:params)
            result = try await LabServices.request(request(url,row:row),allowArray:true)
        case (.composio,.composio(let version)):
            guard let url = URL(string:LabCatalogPackage.composioURL + "/tools/execute/" + tool.name) else { throw DirectError.invalid }
            var req = request(url,row:row)
            req.httpMethod = "POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject:["user_id":row.client,"connected_account_id":row.subject,
                                                                     "version":version,"arguments":params])
            let response = try await LabServices.request(req)
            guard response["successful"] as? Bool == true, let data = response["data"], !(data is NSNull) else { throw DirectError.rejected }
            result = data
        default: throw DirectError.invalid
        }
        let bytes = try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys,.withoutEscapingSlashes,.fragmentsAllowed])
        guard bytes.count <= 120000 else { throw DirectError.large }
        return String(decoding:bytes,as:UTF8.self)
    }
}
