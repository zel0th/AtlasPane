import Foundation
import XCTest
@testable import AtlasPaneCore

final class LayoutPresetsTests:XCTestCase {
    func testVisualEditorClampsWithoutInvalidFrames(){
        let initial=FractionFrame(x:0.6,y:0.7,width:0.3,height:0.2)
        let grown=LayoutEditorGeometry.adjusting(initial,.width,to:0.9)
        XCTAssertTrue(grown.valid);XCTAssertEqual(grown.width,0.9,accuracy:0.000001)
        XCTAssertEqual(grown.x,0.1,accuracy:0.000001);XCTAssertEqual(grown.y,initial.y)
        let full=LayoutEditorGeometry.adjusting(grown,.height,to:1)
        XCTAssertEqual(full.y,0);XCTAssertEqual(LayoutEditorGeometry.positionLimit(full,.y),0)
        let moved=LayoutEditorGeometry.adjusting(full,.x,to:1)
        XCTAssertEqual(moved.x,0.1,accuracy:0.000001)
        let tiny=LayoutEditorGeometry.adjusting(moved,.width,to:-1)
        XCTAssertEqual(tiny.width,0.01);XCTAssertTrue(tiny.valid)
        XCTAssertEqual(LayoutEditorGeometry.adjusting(tiny,.height,to:.nan),tiny)
        for dimension in LayoutDimension.allCases{
            for value in [-10.0,0,0.3,1,99,.infinity,.nan] {
                XCTAssertTrue(LayoutEditorGeometry.adjusting(initial,dimension,to:value).valid)
            }
        }
        let invalid=FractionFrame(x:.nan,y:2,width:-1,height:.infinity)
        XCTAssertTrue(LayoutEditorGeometry.normalized(invalid).valid)
    }
    func testAllBuiltInFractionsPreviewWithoutDistortion(){
        for p in Placement.grid {let f=p.fraction!;XCTAssertEqual(LayoutEditorGeometry.normalized(f),f)}
    }
    func testPresetRoundTripAndFavoritesBounded() throws{
        let f=FractionFrame(x:0.1,y:0.1,width:0.8,height:0.8)
        XCTAssertNil(WindowLayoutPreset(name:"  ",fraction:f))
        XCTAssertNil(WindowLayoutPreset(name:String(repeating:"x",count:97),fraction:f))
        let p=try XCTUnwrap(WindowLayoutPreset(name:"  Reading  ",fraction:f))
        XCTAssertEqual(p.name,"Reading")
        XCTAssertEqual(try JSONDecoder().decode(WindowLayoutPreset.self,from:JSONEncoder().encode(p)),p)
        let refs=(0..<9).map{LayoutFavorite($0.isMultiple(of:2) ? .preset:.workspace,id:UUID())}
        let valid=Set(refs)
        var book=LayoutFavoriteBook()
        for ref in refs.prefix(8){XCTAssertTrue(book.toggle(ref,valid:valid))}
        XCTAssertFalse(book.toggle(refs[8],valid:valid))
        XCTAssertEqual(book.items,Array(refs.prefix(8)))
        XCTAssertTrue(book.toggle(refs[0],valid:valid))
        XCTAssertTrue(book.toggle(refs[8],valid:valid))
        book.retain(valid.subtracting([refs[2]]))
        XCTAssertFalse(book.items.contains(refs[2]))
        XCTAssertEqual(try JSONDecoder().decode(LayoutFavoriteBook.self,from:JSONEncoder().encode(book)),book)
    }
}
