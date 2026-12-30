import Foundation
import XCTest
@testable import AtlasPaneCore

final class CoreTests: XCTestCase {
    let left = CGRect(x: -1200, y: -80, width: 1200, height: 780)
    let main = CGRect(x: 0, y: 30, width: 1440, height: 870)
    func testAllPlacementsInsideOffsetDisplay() {
        for p in Placement.grid {
            let frame = p.fraction?.frame(in: left, gap: 8)
            XCTAssertNotNil(frame); XCTAssertTrue(left.contains(frame!))
        }
    }
    func testThirdsAndHalves() {
        XCTAssertEqual(Placement.left.fraction?.frame(in: main), CGRect(x:0,y:30,width:720,height:870))
        XCTAssertEqual(Placement.rightThird.fraction?.frame(in: main), CGRect(x:960,y:30,width:480,height:870))
    }
    func testInvalidFractions() {
        for f in [FractionFrame(x:-1,y:0,width:1,height:1), .init(x:0,y:0,width:.nan,height:1), .init(x:0.4,y:0,width:1,height:1)] {
            XCTAssertNil(f.frame(in: main))
        }
    }
    func testRoundTripAndClamp() {
        let original = CGRect(x: -1100, y: 0, width: 700, height: 500)
        XCTAssertEqual(FractionFrame.from(original,in:left)?.frame(in:left), original)
        XCTAssertEqual(Geometry.clamp(original,to: main), CGRect(x:0,y:30,width:700,height:500))
    }
    func testScreenWithLargestIntersectionAndWrap() {
        XCTAssertEqual(Geometry.screenIndex(for:CGRect(x:-500,y:0,width:800,height:500),areas:[left,main]),0)
        XCTAssertEqual(Geometry.next(0,count:2,reverse:true),1)
        XCTAssertEqual(Geometry.next(1,count:2,reverse:false),0)
        XCTAssertNil(Geometry.next(0,count:1,reverse:false))
    }
    func testSnapThreshold() {
        XCTAssertEqual(Geometry.snap(at:.init(x:-1198,y:-80),display:left),.upperLeft)
        XCTAssertEqual(Geometry.snap(at:.init(x:-2,y:300),display:left),.right)
        XCTAssertNil(Geometry.snap(at:.init(x:-500,y:300),display:left))
        XCTAssertEqual(Geometry.snap(at:.init(x:600,y:31),display:main),.maximize)
    }
    func testSearchAcrossTitleAndApp() {
        XCTAssertTrue(Search.matches("safari résumé", fields:["Resume","Safari"]))
        XCTAssertFalse(Search.matches("safari nonexistent",fields:["Resume","Safari"]))
    }
    func testOrganizerFavoritesFoldersAndHidden() {
        let a = AppEntry(path:"/a.app",name:"Alpha",bundleID:"a")
        let b = AppEntry(path:"/b.app",name:"Beta",bundleID:"b")
        var org=Organizer(); org.favorites.insert(b.id); org.folders[a.id]="Work"
        XCTAssertEqual(org.entries([a,b],query:"",folder:nil),[b,a])
        XCTAssertEqual(org.entries([a,b],query:"",folder:"Work"),[a])
        org.hidden.insert(a.id)
        XCTAssertEqual(org.entries([a,b],query:"",folder:nil),[b])
        XCTAssertEqual(org.entries([a,b],query:"",folder:nil,showHidden:true),[b,a])
    }
    func testOrganizerInvalidDropAndRoundtrip() throws {
        var o=Organizer()
        o.order=["b","a","b","stale"]
        o.move("a",before:"b",valid:["a","b","c"])
        XCTAssertEqual(o.order,["a","b","c"])
        o.move("c",before:"external",valid:["a","b","c"])
        XCTAssertEqual(o.order,["a","b","c"])
        let decoded=try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(o))
        XCTAssertEqual(decoded,o)
    }
}
