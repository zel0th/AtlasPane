import Foundation
import CoreGraphics
import XCTest
@testable import AtlasPaneCore

final class CoreTests: XCTestCase {
    let left = CGRect(x: -1200, y: -80, width: 1200, height: 780)
    let main = CGRect(x: 0, y: 30, width: 1440, height: 870)
    private func assertFrame(_ actual: CGRect?, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual?.origin.x, expected.origin.x, file: file, line: line)
        XCTAssertEqual(actual?.origin.y, expected.origin.y, file: file, line: line)
        XCTAssertEqual(actual?.size.width, expected.size.width, file: file, line: line)
        XCTAssertEqual(actual?.size.height, expected.size.height, file: file, line: line)
    }
    func testAllPlacementsInsideOffsetDisplay() {
        for p in Placement.grid {
            let frame = p.fraction?.frame(in: left, gap: 8)
            XCTAssertNotNil(frame); XCTAssertTrue(left.contains(frame!))
        }
    }
    func testThirdsAndHalves() {
        assertFrame(Placement.left.fraction?.frame(in: main), CGRect(x:0,y:30,width:720,height:870))
        assertFrame(Placement.rightThird.fraction?.frame(in: main), CGRect(x:960,y:30,width:480,height:870))
    }
    func testInvalidFractions() {
        for f in [FractionFrame(x:-1,y:0,width:1,height:1), .init(x:0,y:0,width:.nan,height:1), .init(x:0.4,y:0,width:1,height:1)] {
            XCTAssertNil(f.frame(in: main))
        }
    }
    func testRoundTripAndClamp() {
        let original = CGRect(x: -1100, y: 0, width: 700, height: 500)
        assertFrame(FractionFrame.from(original,in:left)?.frame(in:left), original)
        assertFrame(Geometry.clamp(original,to: main), CGRect(x:0,y:30,width:700,height:500))
    }
    func testRepeatedSavedFrameRoundTripsDoNotGrow() {
        let displays = [
            (left, CGRect(x:-1100,y:0,width:700,height:500)),
            (CGRect(x:-2048,y:-103,width:2039,height:997), CGRect(x:-1900,y:-55,width:1101,height:619)),
            (CGRect(x:113,y:47,width:1373,height:859), CGRect(x:186,y:101,width:836,height:517))
        ]
        for (display, original) in displays {
            var restored = original
            for _ in 0..<20 {
                guard let next = FractionFrame.from(restored,in:display)?.frame(in:display) else {
                    return XCTFail("A valid saved frame could not be restored")
                }
                assertFrame(next, original)
                restored = next
            }
        }
    }
    func testGenuineFractionalEdgesStillRoundOutward() {
        let area = CGRect(x:-500,y:-300,width:1000,height:1000)
        let fraction = FractionFrame(x:0.10025,y:0.20025,width:0.3005,height:0.4005)
        assertFrame(fraction.frame(in:area), CGRect(x:-400,y:-100,width:301,height:401))
        assertFrame(fraction.frame(in:area,gap:2), CGRect(x:-399,y:-99,width:299,height:399))
    }
    func testCenteredScalePreservesCenterAspectAndRoundTrip() throws {
        let start=CGRect(x:-1000,y:20,width:800,height:500)
        let smaller=try XCTUnwrap(Geometry.centeredScale(start,in:left,enlarge:false))
        XCTAssertEqual(smaller.midX,start.midX,accuracy:0.000001)
        XCTAssertEqual(smaller.midY,start.midY,accuracy:0.000001)
        XCTAssertEqual(smaller.width,720,accuracy:0.000001)
        XCTAssertEqual(smaller.height,450,accuracy:0.000001)
        let larger=try XCTUnwrap(Geometry.centeredScale(smaller,in:left,enlarge:true))
        XCTAssertEqual(larger.midX,start.midX,accuracy:0.000001)
        XCTAssertEqual(larger.midY,start.midY,accuracy:0.000001)
        XCTAssertEqual(larger.width,start.width,accuracy:0.000001)
        XCTAssertEqual(larger.height,start.height,accuracy:0.000001)
    }
    func testCenteredScaleCapsSizeNotPositionAtEdge() throws {
        let start=CGRect(x:-1190,y:0,width:400,height:300)
        let result=try XCTUnwrap(Geometry.centeredScale(start,in:left,enlarge:true))
        XCTAssertEqual(result.midX,start.midX,accuracy:0.000001)
        XCTAssertEqual(result.midY,start.midY,accuracy:0.000001)
        XCTAssertEqual(result.minX,left.minX,accuracy:0.000001)
        XCTAssertEqual(result.width,420,accuracy:0.000001)
        XCTAssertEqual(result.height,315,accuracy:0.000001)
        XCTAssertTrue(left.contains(result))
        XCTAssertEqual(Geometry.centeredScale(result,in:left,enlarge:true),result)
    }
    func testCenteredScaleMinimumAndAlreadyOffscreenRules() throws {
        let tiny=CGRect(x:300,y:300,width:240,height:160)
        XCTAssertEqual(Geometry.centeredScale(tiny,in:main,enlarge:false),tiny)
        let alreadySmall=CGRect(x:300,y:300,width:100,height:90)
        XCTAssertEqual(Geometry.centeredScale(alreadySmall,in:main,enlarge:false),alreadySmall)
        let partial=CGRect(x:-20,y:200,width:320,height:240)
        let fitted=try XCTUnwrap(Geometry.centeredScale(partial,in:main,enlarge:false))
        XCTAssertEqual(fitted.midX,partial.midX,accuracy:0.000001)
        XCTAssertEqual(fitted.width,280,accuracy:0.000001)
        XCTAssertTrue(main.contains(fitted))
        XCTAssertNil(Geometry.centeredScale(partial,in:main,enlarge:true))
        XCTAssertNil(Geometry.centeredScale(CGRect(x:-300,y:200,width:320,height:240),in:main,enlarge:false))
        XCTAssertNil(Geometry.centeredScale(.zero,in:main,enlarge:false))
        XCTAssertNil(Geometry.centeredScale(main,in:.zero,enlarge:true))
        XCTAssertNil(Geometry.centeredScale(CGRect(x:0,y:0,width:CGFloat.nan,height:10),in:main,enlarge:true))
        XCTAssertFalse(Placement.grid.contains(.shrink));XCTAssertFalse(Placement.grid.contains(.enlarge))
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
    func testCaptureIdentityRejectsReusedWindowAndProcess() {
        let launched=Date(timeIntervalSince1970:100)
        let sample=CaptureIdentity(windowID:3,pid:42,launchDate:launched,frame:main,title:"Document")
        XCTAssertTrue(sample.matches(windowID:3,pid:42,launchDate:launched,frame:main,title:"Document"))
        XCTAssertFalse(sample.matches(windowID:3,pid:43,launchDate:launched,frame:main,title:"Document"))
        XCTAssertFalse(sample.matches(windowID:4,pid:42,launchDate:launched,frame:main,title:"Document"))
        XCTAssertFalse(sample.matches(windowID:3,pid:42,launchDate:launched.addingTimeInterval(1),frame:main,title:"Document"))
        XCTAssertFalse(sample.matches(windowID:3,pid:42,launchDate:nil,frame:main,title:"Document"))
        XCTAssertFalse(sample.matches(windowID:3,pid:42,launchDate:launched,frame:main.offsetBy(dx:20,dy:0),title:"Document"))
        XCTAssertFalse(sample.matches(windowID:3,pid:42,launchDate:launched,frame:main,title:"Other"))
    }
    func testCaptureCandidateAmbiguity() {
        let a=CaptureCandidate(id:1,pid:3,frame:main,title:"Shared")
        let b=CaptureCandidate(id:2,pid:3,frame:main,title:"Shared")
        let other=CaptureCandidate(id:3,pid:4,frame:main,title:"Shared")
        let distinct=CaptureCandidate(id:4,pid:3,frame:main,title:"Other")
        XCTAssertNil(CaptureCandidate.resolve(pid:3,frame:main,title:"Shared",candidates:[a,b,other]))
        XCTAssertNil(CaptureCandidate.resolve(pid:3,frame:main,title:"",candidates:[a,distinct]))
        XCTAssertNil(CaptureCandidate.resolve(pid:3,frame:main,title:"Shared",candidates:[distinct]))
        XCTAssertEqual(CaptureCandidate.resolve(pid:3,frame:main,title:"Shared",candidates:[a,distinct,other]),1)
        XCTAssertEqual(CaptureCandidate.resolve(pid:3,frame:main,title:"Shared",candidates:[a,other]),1)
        XCTAssertEqual(CaptureCandidate.dropDuplicateIDs([1,1,nil,3,4,4]),[nil,nil,nil,3,nil,nil])
    }
    func testQueueCoalescesUntilActualFinishAndDropsStaleResults() {
        var q=LatestRequestQueue<String>()
        let first=q.enqueue("first")
        XCTAssertEqual(q.take()?.ticket,first)
        XCTAssertTrue(q.isCurrent(first))
        let middle=q.enqueue("middle")
        let latest=q.enqueue("latest")
        XCTAssertFalse(q.isCurrent(first))
        XCTAssertNil(q.take())
        XCTAssertFalse(q.finish(middle))
        XCTAssertNil(q.take())
        XCTAssertTrue(q.finish(first))
        let work=q.take()
        XCTAssertEqual(work?.ticket,latest)
        XCTAssertEqual(work?.value,"latest")
        XCTAssertTrue(q.isCurrent(latest))
        q.invalidate()
        XCTAssertFalse(q.isCurrent(latest))
        XCTAssertTrue(q.finish(latest))
        XCTAssertNil(q.take())
    }
}
