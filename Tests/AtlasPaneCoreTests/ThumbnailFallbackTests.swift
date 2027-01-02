import XCTest
import Foundation
import CoreGraphics
@testable import AtlasPaneCore

final class ThumbnailFallbackTests:XCTestCase {
    func testFallbackRequiresExactWindowAXAndProcessAndExpires(){
        let frame=CGRect(x:10,y:20,width:900,height:600),launch=Date(timeIntervalSince1970:12)
        let original=CaptureIdentity(windowID:7,pid:42,launchDate:launch,frame:frame,title:"A")
        func valid(_ candidate:CaptureIdentity?=nil,ax:Bool=true,time:TimeInterval=105)->Bool{
            ThumbnailFallbackPolicy.permits(captured:original,current:candidate ?? original,sameAXElement:ax,capturedAt:100,now:time)
        }
        XCTAssertTrue(valid());XCTAssertFalse(valid(ax:false));XCTAssertFalse(valid(time:108));XCTAssertFalse(valid(time:99));XCTAssertFalse(valid(time:.nan))
        XCTAssertFalse(valid(CaptureIdentity(windowID:8,pid:42,launchDate:launch,frame:frame,title:"A")))
        XCTAssertFalse(valid(CaptureIdentity(windowID:7,pid:43,launchDate:launch,frame:frame,title:"A")))
        XCTAssertFalse(valid(CaptureIdentity(windowID:7,pid:42,launchDate:launch.addingTimeInterval(1),frame:frame,title:"A")))
        XCTAssertFalse(valid(CaptureIdentity(windowID:7,pid:42,launchDate:launch,frame:frame,title:"B")))
        XCTAssertFalse(valid(CaptureIdentity(windowID:7,pid:42,launchDate:launch,frame:frame,title:"")))
        XCTAssertFalse(valid(CaptureIdentity(windowID:7,pid:42,launchDate:launch,frame:frame.offsetBy(dx:250,dy:80),title:"A")))
        XCTAssertEqual(ThumbnailFallbackPolicy.capacity,4)
    }
}
