import Foundation
import CoreGraphics
import XCTest
@testable import AtlasPaneCore

final class ThumbnailDivergentTitleTests:XCTestCase {
    func testSingleVisibleExactWindowMayUseWindowServerTitle(){
        let frame=CGRect(x:100,y:200,width:800,height:600)
        let ax="Document title",cg="Application window"
        let target=CaptureCandidate(id:7,pid:42,frame:frame,title:cg)
        let unrelated=CaptureCandidate(id:8,pid:43,frame:frame,title:ax)
        XCTAssertNil(CaptureCandidate.resolve(pid:42,frame:frame,title:ax,candidates:[target]))
        func resolve(_ candidates:[CaptureCandidate]?=nil,visible:Set<UInt32>=[7,8],axCount:Int=1,
                     bounds:CGRect?=nil,title:String?=nil)->CaptureCandidate?{
            CaptureCandidate.singleVisibleTitleDivergence(pid:42,frame:bounds ?? frame,title:title ?? ax,
                axWindowCount:axCount,visibleIDs:visible,candidates:candidates ?? [target,unrelated])
        }
        let association=resolve()
        XCTAssertEqual(association?.id,7);XCTAssertEqual(association?.title,cg)
        XCTAssertNil(resolve(axCount:0));XCTAssertNil(resolve(axCount:2))
        XCTAssertNil(resolve(visible:[8]));XCTAssertNil(resolve(bounds:frame.offsetBy(dx:1,dy:0)))
        XCTAssertNil(resolve(title:""));XCTAssertNil(resolve(title:cg))
        let sameBounds=CaptureCandidate(id:9,pid:42,frame:frame,title:"Other document")
        XCTAssertNil(resolve([target,sameBounds],visible:[7])) // offscreen competitor
        XCTAssertNil(resolve([target,sameBounds],visible:[7,9]))
        let otherBounds=CaptureCandidate(id:10,pid:42,frame:frame.offsetBy(dx:100,dy:0),title:"Another window")
        XCTAssertNil(resolve([target,otherBounds],visible:[7,10])) // another visible window
        XCTAssertNil(resolve([unrelated],visible:[8]))
        let empty=CaptureCandidate(id:7,pid:42,frame:frame,title:"")
        XCTAssertNil(resolve([empty],visible:[7]))
        let launched=Date(timeIntervalSince1970:100)
        let identity=CaptureIdentity(windowID:7,pid:42,launchDate:launched,frame:frame,title:cg)
        func corroborates(id:UInt32=7,pid:Int32=42,date:Date?=nil,bounds:CGRect?=nil,title:String?="Application window")->Bool{
            identity.corroboratesDivergentTitle(windowID:id,pid:pid,launchDate:date ?? launched,frame:bounds ?? frame,title:title)
        }
        XCTAssertTrue(corroborates())
        XCTAssertFalse(corroborates(title:ax));XCTAssertFalse(corroborates(title:nil));XCTAssertFalse(corroborates(title:""))
        XCTAssertFalse(corroborates(id:9));XCTAssertFalse(corroborates(pid:43))
        XCTAssertFalse(corroborates(date:launched.addingTimeInterval(1)))
        XCTAssertFalse(corroborates(bounds:frame.offsetBy(dx:100,dy:0)))
    }
}
