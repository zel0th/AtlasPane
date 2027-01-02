import Foundation

/// A window-switcher filter is a stable bundle identifier, or the exact
/// legacy application name. Metadata is only for the local settings list.
/// Matching behavior intentionally stays identical to the former comma field.
public struct WindowExclusion:Codable,Hashable,Identifiable {
    public let token:String
    public let app:AppEntry?
    public var id:String{token}
    public init(token:String,app:AppEntry?=nil){self.token=token;self.app=app}
    public func matches(bundleID:String,name:String)->Bool{
        Self.equal(token,bundleID) || Self.equal(token,name)
    }
    private static func equal(_ a:String,_ b:String)->Bool{a.caseInsensitiveCompare(b) == .orderedSame}
    public static func normalize(_ values:[Self])->[Self]{
        var result:[Self]=[]
        for value in values {
            let token=value.token.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !token.isEmpty,!result.contains(where:{equal($0.token,token)}) else{continue}
            // Metadata can never change the stored matching token.
            result.append(.init(token:token,app:value.app))
        }
        return result
    }
    public static func legacy(_ raw:String)->[Self]{
        normalize(raw.split(separator:",").map{Self(token:String($0))})
    }
    public static func adding(_ app:AppEntry,to rules:[Self])->[Self]{
        let token=app.bundleID.isEmpty ? app.name:app.bundleID
        guard !rules.contains(where:{$0.matches(bundleID:app.bundleID,name:app.name)}) else{return rules}
        return normalize(rules+[.init(token:token,app:app)])
    }
    public static func removing(_ rule:Self,from rules:[Self])->[Self]{
        rules.filter{!equal($0.token,rule.token)}
    }
    public func resolve(in catalog:[AppEntry])->AppEntry?{
        catalog.first(where:{matches(bundleID:$0.bundleID,name:$0.name)}) ?? app
    }
}
