import Foundation
import CoreFoundation

/// Closed input at the point of approval. Unsupported JSON-schema combinators
/// are declined rather than silently accepting an ambiguous model response.
extension LabMCPTool {
    typealias Shape = [String:Any]
    var fields: [String:Shape] { shape["properties"] as? [String:Shape] ?? [:] }
    var required: Set<String> { Set(shape["required"] as? [String] ?? []) }
    var shape: Shape {
        guard let raw = try? JSONSerialization.jsonObject(with:Data(schema.utf8)) as? Shape else { return [:] }
        return Self.normalized(raw) ?? [:]
    }

    // Keep the original schema for change detection. Build forms from a bounded
    // subset. Nullable optional values may be omitted. Never fetch external refs.
    static func normalized(_ root:Shape) -> Shape? {
        let definitions = root["$defs"] as? [String:Shape] ?? [:]
        var budget = 128
        func expand(_ node:Shape,_ depth:Int) -> Shape? {
            guard budget > 0, depth <= 8 else { return nil }
            budget -= 1
            let metadata:Set<String> = ["title","description","default","examples","example","$defs","$schema"]
            if let ref = node["$ref"] as? String {
                guard Set(node.keys).subtracting(metadata) == ["$ref"], ref.hasPrefix("#/$defs/"),
                      let target = definitions[String(ref.dropFirst(8))] else { return nil }
                return expand(target,depth+1)
            }
            if let pairs = node["anyOf"] as? [Shape] {
                guard Set(node.keys).subtracting(metadata) == ["anyOf"], pairs.count == 2,
                      pairs.contains(where:{ $0["type"] as? String == "null" }),
                      let branch = pairs.first(where:{ $0["type"] as? String != "null" }) else { return nil }
                return expand(branch,depth+1)
            }
            var value = node.filter { !metadata.contains($0.key) }
            if let types = value["type"] as? [String] {
                guard types.count == 2, types.contains("null"), let type = types.first(where:{ $0 != "null" }) else { return nil }
                value["type"] = type
            }
            if let input = node["properties"] as? [String:Shape] {
                var fields = [String:Shape]()
                for (key,child) in input {
                    guard let resolved = expand(child,depth+1) else { return nil }
                    fields[key] = resolved
                }
                value["properties"] = fields
            }
            if let child = node["items"] as? Shape {
                guard let resolved = expand(child,depth+1) else { return nil }
                value["items"] = resolved
            }
            return value
        }
        return expand(root,0)
    }

    static func safeName(_ name:String) -> Bool {
        guard name.range(of:#"^[a-zA-Z0-9_.-]{1,128}$"#,options:.regularExpression) != nil else { return false }
        let separated = name.replacingOccurrences(of:"([a-z])([A-Z])",with:"$1_$2",options:.regularExpression)
        let terms = Set(separated.lowercased().split { !$0.isLetter }.map(String.init))
        return terms.isDisjoint(with:["delete","destroy","drop","remove","write","update","set","create","add","send","post","run","execute","exec","shell","publish","buy","purchase","upload","patch","put","submit","revoke","charge","transfer","install","unsubscribe"])
    }
    static func validShape(_ schema:Shape, depth:Int = 0) -> Bool {
        guard depth <= 6, let type = schema["type"] as? String,
              Set(schema.keys).isDisjoint(with:["$ref","anyOf","oneOf","allOf","not","if","const","pattern","patternProperties","dependentRequired","dependencies","dependentSchemas","propertyNames","contains","prefixItems","multipleOf","uniqueItems"]) else { return false }
        if let options = schema["enum"] { guard let set = options as? [Any], !set.isEmpty else { return false } }
        switch type {
        case "object":
            let properties = schema["properties"] ?? [String:Shape]()
            guard let dictionary = properties as? [String:Shape], dictionary.count <= 64,
                  let mandatory = (schema["required"] ?? [String]()) as? [String],
                  Set(mandatory).isSubset(of:dictionary.keys) else { return false }
            for (name,item) in dictionary {
                guard name.range(of:#"^[a-zA-Z0-9_.-]{1,100}$"#,options:.regularExpression) != nil,
                      !["authorization","password","api_key","apikey","access_token","token","secret","__proto__","headers","custom_auth_params","connection_id","connected_account_id","user_id_override"].contains(name.lowercased()),
                      validShape(item,depth:depth+1) else { return false }
            }
            return true
        case "array":
            guard let child = schema["items"] as? Shape else { return false }
            return validShape(child,depth:depth+1)
        default: return ["string","integer","number","boolean"].contains(type)
        }
    }

    private static func check(_ input:Any, schema:Shape, depth:Int = 0) -> Bool {
        guard depth <= 6 else { return false }
        if let options = schema["enum"] as? [Any] {
            guard let value = try? JSONSerialization.data(withJSONObject:[input],options:.sortedKeys),
                  options.contains(where:{ (try? JSONSerialization.data(withJSONObject:[$0],options:.sortedKeys)) == value }) else { return false }
        }
        switch schema["type"] as? String {
        case "object":
            guard let data = input as? Shape else { return false }
            let allowed = schema["properties"] as? [String:Shape] ?? [:]
            guard Set(schema["required"] as? [String] ?? []).isSubset(of:data.keys),
                  Set(data.keys).isSubset(of:allowed.keys), data.count >= (schema["minProperties"] as? Int ?? 0),
                  data.count <= (schema["maxProperties"] as? Int ?? 64) else { return false }
            return data.allSatisfy { check($0.value,schema:allowed[$0.key] ?? [:],depth:depth+1) }
        case "array":
            guard let values = input as? [Any], values.count <= 128,
                  values.count >= (schema["minItems"] as? Int ?? 0), values.count <= (schema["maxItems"] as? Int ?? 128),
                  let child = schema["items"] as? Shape else { return false }
            return values.allSatisfy { check($0,schema:child,depth:depth+1) }
        case "string":
            guard let text = input as? String, text.utf8.count <= 8192 else { return false }
            return text.unicodeScalars.count >= (schema["minLength"] as? Int ?? 0)
                && text.unicodeScalars.count <= (schema["maxLength"] as? Int ?? 8192)
        case "boolean","number","integer":
            guard let number = input as? NSNumber else { return false }
            let isBool = CFGetTypeID(number) == CFBooleanGetTypeID()
            if schema["type"] as? String == "boolean" { return isBool }
            let n = number.doubleValue
            guard !isBool, n.isFinite else { return false }
            if schema["type"] as? String == "integer", n.rounded() != n || abs(n) > 9007199254740991 { return false }
            if let bound = schema["minimum"] as? NSNumber, n < bound.doubleValue { return false }
            if let bound = schema["maximum"] as? NSNumber, n > bound.doubleValue { return false }
            if let bound = schema["exclusiveMinimum"] as? NSNumber, n <= bound.doubleValue { return false }
            if let bound = schema["exclusiveMaximum"] as? NSNumber, n >= bound.doubleValue { return false }
            return true
        default: return false
        }
    }

    func accepts(_ arguments:String) -> Bool {
        guard arguments.utf8.count <= 16000, Self.safeName(name),
              let fields = try? JSONSerialization.jsonObject(with:Data(arguments.utf8)) as? Shape else { return false }
        let object = shape
        return Self.validShape(object) && Self.check(fields,schema:object)
    }

    func canonical(_ arguments:String) throws -> String {
        guard accepts(arguments) else { throw DirectError.invalid }
        let data = try JSONSerialization.jsonObject(with:Data(arguments.utf8))
        return String(decoding:try JSONSerialization.data(withJSONObject:data,options:[.sortedKeys,.withoutEscapingSlashes]),as:UTF8.self)
    }

    func compactSchema() throws -> String {
        // Off Grid schemaTrim pattern from Kilde. The actual approval still uses
        // the complete schema, even when optional fields do not fit the prompt.
        let mandatory = required.sorted(), all = fields
        func encode(_ trimmed:[String:Shape]) throws -> Data {
            let summary:Shape = ["properties":trimmed,"required":mandatory]
            return try JSONSerialization.data(withJSONObject:summary,options:.sortedKeys)
        }
        var trimmed = all.filter { mandatory.contains($0.key) }
        var bytes = try encode(trimmed)
        guard bytes.count <= 2500 else { throw DirectError.large }
        for key in all.keys.sorted() where !mandatory.contains(key) {
            trimmed[key] = all[key]
            let next = try encode(trimmed)
            if next.count <= 2500 { bytes = next } else { trimmed[key] = nil }
        }
        return String(decoding:bytes,as:UTF8.self)
    }

    func fieldStrings(_ json:String) -> [String:String]? {
        guard accepts(json), let object = try? JSONSerialization.jsonObject(with:Data(json.utf8)) as? Shape else { return nil }
        var result = [String:String]()
        for (name,value) in object {
            if let string = value as? String { result[name] = string }
            else if let bytes = try? JSONSerialization.data(withJSONObject:value,options:[.fragmentsAllowed,.sortedKeys]) {
                result[name] = String(decoding:bytes,as:UTF8.self)
            } else { return nil }
        }
        guard arguments(result) == (try? canonical(json)) else { return nil }
        return result
    }

    func arguments(_ values:[String:String]) -> String? {
        var data = Shape()
        let properties = fields
        for (key,value) in values where !value.isEmpty {
            guard let field = properties[key] else { return nil }
            if field["type"] as? String == "string" { data[key] = value }
            else {
                guard let object = try? JSONSerialization.jsonObject(with:Data(value.utf8),options:.fragmentsAllowed) else { return nil }
                data[key] = object
            }
        }
        guard let json = try? JSONSerialization.data(withJSONObject:data,options:[.sortedKeys,.withoutEscapingSlashes]) else { return nil }
        let result = String(decoding:json,as:UTF8.self)
        return accepts(result) ? result : nil
    }
}
