import XCTest
import Foundation
import CoreGraphics
@testable import AtlasPaneCore

final class ThumbnailSizeTests:XCTestCase {
    func testSharedThumbnailPreferenceBoundsAndRoundTrip(){
        let suite="AtlasPane.ThumbnailSizeTests."+UUID().uuidString
        guard let defaults=UserDefaults(suiteName:suite) else{XCTFail("Isolated defaults unavailable");return}
        defer{defaults.removePersistentDomain(forName:suite)}
        XCTAssertEqual(SwitcherThumbnailSize.load(from:defaults),100)
        SwitcherThumbnailSize.save(130,to:defaults)
        guard let fresh=UserDefaults(suiteName:suite) else{XCTFail("Isolated defaults reload unavailable");return}
        XCTAssertEqual(SwitcherThumbnailSize.load(from:fresh),130)
        SwitcherThumbnailSize.save(Int.max,to:fresh)
        XCTAssertEqual(SwitcherThumbnailSize.load(from:fresh),150)
        SwitcherThumbnailSize.save(Int.min,to:fresh)
        XCTAssertEqual(SwitcherThumbnailSize.load(from:fresh),70)
        XCTAssertEqual(SwitcherThumbnailSize.adjusted(150,larger:true),150)
        XCTAssertEqual(SwitcherThumbnailSize.adjusted(70,larger:false),70)
        XCTAssertEqual(SwitcherThumbnailSize.adjusted(100,larger:true),110)
        XCTAssertEqual(SwitcherThumbnailSize.adjusted(110,larger:false),100)
    }
    func testWholeGridAndPreviewChangeWithoutChangingOtherStyles(){
        let screen=CGSize(width:1710,height:1072)
        for count in [1,2,3] {
            let small=SwitcherGrid.panelSize(count:count,available:screen,style:.thumbnails,thumbnailPercent:70)
            let normal=SwitcherGrid.panelSize(count:count,available:screen,style:.thumbnails)
            let large=SwitcherGrid.panelSize(count:count,available:screen,style:.thumbnails,thumbnailPercent:150)
            XCTAssertLessThan(small.width,normal.width);XCTAssertLessThan(normal.width,large.width)
            XCTAssertLessThan(small.height,normal.height);XCTAssertLessThan(normal.height,large.height)
        }
        XCTAssertEqual(SwitcherGrid.previewHeight(thumbnailPercent:100),132)
        XCTAssertEqual(SwitcherGrid.previewHeight(thumbnailPercent:150),198)
        XCTAssertEqual(SwitcherGrid.tileMaximumWidth(style:.thumbnails,thumbnailPercent:150),420)
        for style in [SwitcherStyle.icons,.titles] {
            XCTAssertEqual(SwitcherGrid.panelSize(count:4,available:screen,style:style,thumbnailPercent:70),
                           SwitcherGrid.panelSize(count:4,available:screen,style:style,thumbnailPercent:150))
        }
    }
    func testScaleReflowsAndStaysInsideVisibleDisplay(){
        for screen in [CGSize(width:320,height:240),CGSize(width:1024,height:712),CGSize(width:2560,height:1410)] {
            for count in [0,1,2,16,1000,Int.max] {
                for percent in [Int.min,70,100,150,Int.max] {
                    let panel=SwitcherGrid.panelSize(count:count,available:screen,style:.thumbnails,searchable:true,thumbnailPercent:percent)
                    XCTAssertGreaterThan(panel.width,0);XCTAssertGreaterThan(panel.height,0)
                    XCTAssertLessThanOrEqual(panel.width,screen.width-48);XCTAssertLessThanOrEqual(panel.height,screen.height-48)
                    let cols=SwitcherGrid.columns(count:count,width:panel.width,style:.thumbnails,thumbnailPercent:percent)
                    XCTAssertTrue((1...5).contains(cols))
                }
            }
        }
        XCTAssertGreaterThan(SwitcherGrid.columns(count:16,width:1000,style:.thumbnails,thumbnailPercent:70),
                             SwitcherGrid.columns(count:16,width:1000,style:.thumbnails,thumbnailPercent:150))
    }
}
