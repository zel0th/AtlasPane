import XCTest
import CoreGraphics
@testable import AtlasPaneCore

final class SwitcherNavigationTests:XCTestCase {
    func testSpatialNavigationCentersRaggedRowsWithoutWrapping(){
        func move(_ from:Int,_ direction:SwitcherArrow,_ count:Int=7,_ columns:Int=4)->Int? {
            SwitcherSpatialNavigation.index(current:from,direction:direction,count:count,columns:columns)
        }
        XCTAssertEqual(move(3,.right),3)
        XCTAssertEqual(move(4,.left),4)
        XCTAssertEqual(move(0,.up),0)
        XCTAssertEqual(move(0,.down),4)
        XCTAssertEqual(move(1,.down),4) // equal distance, left tile
        XCTAssertEqual(move(2,.down),5)
        XCTAssertEqual(move(3,.down),6)
        XCTAssertEqual(move(5,.up),1)
        XCTAssertEqual(move(6,.down),6)
        XCTAssertEqual(move(3,.down,5,4),4)
        XCTAssertEqual(move(4,.up,5,4),1)
        XCTAssertEqual(move(2,.up,4,1),1)
        XCTAssertEqual(move(2,.right,4,1),2)
        XCTAssertEqual(SwitcherSelection.index(start:3,steps:1,count:7),4) // Tab remains cyclic
    }
    func testAdaptiveGridGeometryAndFilteredCountsAt5K(){
        for width in [CGFloat(272),1024,2560,5120] {
            for style in SwitcherStyle.allCases {
                for percent in [70,100,150] {
                    for count in [0,1,2,7,17,100,Int.max] {
                        let columns=SwitcherGrid.columns(count:count,width:width,style:style,thumbnailPercent:percent)
                        let start=count>0 ? min(count-1,12):0
                        for direction in SwitcherArrow.allCases {
                            let next=SwitcherSpatialNavigation.index(current:start,direction:direction,count:count,columns:columns)
                            if count==0{XCTAssertNil(next)}else{XCTAssertNotNil(next);XCTAssertTrue((0..<count).contains(next!))}
                        }
                    }
                }
            }
        }
        XCTAssertEqual(SwitcherSpatialNavigation.index(current:9,direction:.down,count:2,columns:4),0)
        XCTAssertNil(SwitcherSpatialNavigation.index(current:nil,direction:.down,count:0,columns:4))
    }
    func testTypingDisarmsReleaseAndEscapeHierarchy(){
        var session=SwitcherKeyboardSession()
        session.begin(holdToCommit:true)
        XCTAssertTrue(session.releaseArmed)
        session.enterSearch(modifierHeld:true)
        XCTAssertTrue(session.searching);XCTAssertTrue(session.acceptsHeldText);XCTAssertFalse(session.releaseArmed)
        XCTAssertFalse(session.modifierReleased());XCTAssertFalse(session.modifierReleased())
        XCTAssertFalse(session.acceptsHeldText);XCTAssertTrue(session.searching)
        XCTAssertEqual(session.escape(hasQuery:true),.clearQuery)
        XCTAssertTrue(session.searching)
        XCTAssertEqual(session.escape(hasQuery:false),.leaveSearch)
        XCTAssertFalse(session.searching);XCTAssertFalse(session.releaseArmed)
        XCTAssertEqual(session.escape(hasQuery:false),.dismiss)
        session.begin(holdToCommit:true)
        XCTAssertTrue(session.modifierReleased());XCTAssertFalse(session.modifierReleased())
    }
    func testClickSearchAndExplicitCommitNeverRearmRelease(){
        var session=SwitcherKeyboardSession()
        session.begin(holdToCommit:true);session.enterSearch(modifierHeld:false)
        XCTAssertTrue(session.searching);XCTAssertFalse(session.acceptsHeldText)
        session.explicitCommit();XCTAssertFalse(session.modifierReleased())
        session.begin(holdToCommit:false);session.enterSearch(modifierHeld:true)
        XCTAssertFalse(session.acceptsHeldText);XCTAssertFalse(session.modifierReleased())
        XCTAssertEqual(session.escape(hasQuery:false),.leaveSearch)
    }
}
