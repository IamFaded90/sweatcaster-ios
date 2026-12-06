import Foundation

public struct AgentDocumentInput: Decodable, Sendable {
    public let title: String, text: String
    public static func canonical(_ input: String, fallbackTitle: String) throws -> String {
        var fields: [String:String]
        if let object = try? JSONDecoder().decode([String:String].self,from:Data(input.utf8)) { fields=object }
        else {
            let trimmed=input.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !trimmed.hasPrefix("{"), !trimmed.hasPrefix("[") else { throw PhoneAgentError.invalid("Dokumentets JSON er ugyldigt; send text med indholdet.") }
            fields=["text":input]
        }
        if fields["title"]?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false {
            fields["title"]=String(fallbackTitle.prefix(100))
        }
        let encoded=try JSONSerialization.data(withJSONObject:fields,options:[.sortedKeys,.withoutEscapingSlashes])
        let value=String(decoding:encoded,as:UTF8.self)
        _=try decode(value)
        return value
    }
    public static func decode(_ input: String) throws -> Self {
        guard let fields = try? JSONDecoder().decode([String:String].self,from:Data(input.utf8)),
              Set(fields.keys) == ["title","text"], let title = fields["title"], let text = fields["text"],
              !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              title.count <= 160, text.count <= 20_000 else {
            throw PhoneAgentError.invalid("document_create requires title (1–160 characters) and text (1–20000 characters). Nothing was saved.")
        }
        return .init(title:title,text:text)
    }
}
