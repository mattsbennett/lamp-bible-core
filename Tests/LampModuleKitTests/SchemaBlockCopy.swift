import Foundation

/// The book's block definitions as another schema copies them: each under
/// its own name there, its references renamed and each object closed to its
/// properties, descriptions aside. A 2.3 commentary's blocks and a 3.1
/// lexicon's articles are held to it, each with its own named differences.
enum SchemaBlockCopy {
    /// `value`, a book definition, as a schema that renames by `renamed`
    /// would copy it.
    static func copied(_ value: Any, renamed: [String: String]) -> Any {
        if var object = value as? [String: Any] {
            object.removeValue(forKey: "description")
            for (key, item) in object { object[key] = copied(item, renamed: renamed) }
            if let reference = object["$ref"] as? String, reference.hasPrefix("#/definitions/") {
                let name = String(reference.dropFirst("#/definitions/".count))
                object["$ref"] = "#/definitions/" + (renamed[name] ?? name)
            }
            if object["type"] as? String == "object", object["properties"] != nil, object["additionalProperties"] == nil {
                object["additionalProperties"] = false
            }
            return object
        }
        if let list = value as? [Any] { return list.map { copied($0, renamed: renamed) } }
        return value
    }

    /// `value` without its descriptions, as `copied` leaves them out.
    static func stripped(_ value: Any) -> Any {
        if var object = value as? [String: Any] {
            object.removeValue(forKey: "description")
            for (key, item) in object { object[key] = stripped(item) }
            return object
        }
        if let list = value as? [Any] { return list.map(stripped) }
        return value
    }

    /// One spelling of `value`, keys sorted, to compare two by.
    static func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }
}
