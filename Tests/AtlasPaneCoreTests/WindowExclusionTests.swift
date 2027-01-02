import Foundation
import XCTest
@testable import AtlasPaneCore

final class WindowExclusionTests:XCTestCase {
    let a=AppEntry(path:"/Applications/Alpha.app",name:"Alpha, Editor",bundleID:"com.example.alpha")
    let b=AppEntry(path:"/Applications/Beta.app",name:"Beta",bundleID:"")
    func testLegacyExactMatchAndUnknownPreservation(){
        let rules=WindowExclusion.legacy(" Safari, COM.Example.Editor, unknown.old, safari, , ")
        XCTAssertEqual(rules.map(\.token),["Safari","COM.Example.Editor","unknown.old"])
        XCTAssertTrue(rules[0].matches(bundleID:"com.apple.Safari",name:"safari"))
        XCTAssertFalse(rules[0].matches(bundleID:"com.apple.SafariTechnologyPreview",name:"Safari Technology Preview"))
        XCTAssertTrue(rules[1].matches(bundleID:"com.example.editor",name:"Editor"))
        XCTAssertNil(rules[2].resolve(in:[a,b]))
    }
    func testAppChoicePrefersBundleAndRetainsLegacyName(){
        let legacy=WindowExclusion.legacy("Beta")
        XCTAssertEqual(WindowExclusion.adding(b,to:legacy),legacy)
        let rules=WindowExclusion.adding(a,to:legacy)
        XCTAssertEqual(rules.map(\.token),["Beta","com.example.alpha"])
        XCTAssertEqual(rules.last?.resolve(in:[]),a)
        XCTAssertEqual(WindowExclusion.adding(a,to:rules),rules)
        XCTAssertEqual(WindowExclusion.removing(rules[0],from:rules),[rules[1]])
    }
    func testStructuredRoundtripPreservesCommaNameAndMetadata() throws {
        let c=AppEntry(path:"/Applications/NoID.app",name:"Name, with comma",bundleID:"")
        let rules=WindowExclusion.adding(c,to:WindowExclusion.adding(a,to:[]))
        let decoded=try JSONDecoder().decode([WindowExclusion].self,from:JSONEncoder().encode(rules))
        XCTAssertEqual(decoded,rules)
        XCTAssertTrue(decoded[1].matches(bundleID:"",name:"name, with comma"))
        XCTAssertFalse(decoded[1].matches(bundleID:"",name:"Name"))
    }
}
