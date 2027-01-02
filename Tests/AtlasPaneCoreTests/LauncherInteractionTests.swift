import XCTest
@testable import AtlasPaneCore

final class LauncherInteractionTests:XCTestCase {
    func testSparseSpatialNavigationAcrossPages() {
        let cells:[String?]=["a",nil,"b","c",nil,"d",nil,"e","f",nil,"g",nil]
        func move(_ from:String?,_ page:Int,_ direction:LauncherNavigation.Direction)->LauncherNavigation.Target?{
            LauncherNavigation.target(cells:cells,focused:from,page:page,columns:3,rows:2,paged:true,direction:direction)
        }
        XCTAssertEqual(move(nil,0,.down)?.id,"a")
        XCTAssertEqual(move("a",0,.right)?.id,"b")
        XCTAssertEqual(move("b",0,.down)?.id,"d")
        XCTAssertEqual(move("d",0,.down)?.id,"f")
        XCTAssertEqual(move("d",0,.down)?.page,1)
        XCTAssertEqual(move("f",1,.up)?.id,"d")
        XCTAssertEqual(move("a",0,.left),nil)
        XCTAssertEqual(move("a",1,.right)?.id,"e") // stale selection on changed page
        XCTAssertEqual(move("g",1,.down),nil)
    }
    func testEmptySparsePageCanBeCrossedWithoutSelectingGap() {
        let cells:[String?]=["a",nil,nil,nil,nil,nil,nil,nil,"b"]
        XCTAssertEqual(LauncherNavigation.target(cells:cells,focused:nil,page:1,columns:2,rows:2,paged:true,direction:.right)?.id,"b")
        XCTAssertEqual(LauncherNavigation.target(cells:cells,focused:nil,page:1,columns:2,rows:2,paged:true,direction:.left)?.id,"a")
        XCTAssertNil(LauncherNavigation.target(cells:[],focused:nil,page:0,columns:2,rows:2,paged:true,direction:.down))
    }
    private let apps=["a","b","c","x","y"].map{AppEntry(path:$0,name:$0,bundleID:$0)}
    func testGroupPreservesHiddenAndSparseGaps() throws {
        var old=Organizer();old.rootOrder=["app:x","app:a","app:b","app:c","app:y"]
        old.freeSlots=["app:x":2,"app:a":5,"app:b":8,"app:c":10,"app:y":12,"app:missing":3]
        old.hidden=["y"];old.aliases=["a":"A+"]
        let grouped=try XCTUnwrap(LauncherBulkEdit.apply(.group("New"),paths:["a","b","c"],apps:apps,organizer:old,freePlacement:true))
        XCTAssertEqual(grouped.folders,["a":"New","b":"New","c":"New"])
        XCTAssertEqual(grouped.freeSlots?["folder:New"],5)
        XCTAssertEqual(grouped.freeSlots?["app:x"],2)
        XCTAssertEqual(grouped.freeSlots?["app:missing"],3)
        XCTAssertEqual(grouped.hidden,old.hidden);XCTAssertEqual(grouped.aliases,old.aliases)
        XCTAssertTrue(grouped.validForImport)
        XCTAssertEqual(grouped.rootOrder?.first,"app:x")
    }
    func testBulkMoveOutWithFolderDissolutionAndUndo() throws {
        var old=Organizer();old.folders=["a":"Work","b":"Work","c":"Work"];old.hidden=["y"]
        old.rootOrder=["app:x","folder:Work","app:y"]
        old.freeSlots=["app:x":3,"folder:Work":5,"app:y":10]
        let next=try XCTUnwrap(LauncherBulkEdit.apply(.moveToRoot,paths:["a","b","c"],apps:apps,organizer:old,freePlacement:true))
        XCTAssertTrue(next.folders.isEmpty)
        XCTAssertEqual(next.hidden,old.hidden)
        XCTAssertEqual(next.freeSlots?["app:x"],3)
        let undo=LauncherUndoRecord(before:old,after:next,beforeOrdering:.alphabetical,afterOrdering:.custom)
        XCTAssertTrue(undo.matches(next,ordering:.custom));XCTAssertEqual(undo.before,old)
        XCTAssertFalse(undo.matches(next,ordering:.usage))
        var changed=next;changed.hidden.insert("x")
        XCTAssertFalse(undo.matches(changed,ordering:.custom))
    }
    func testBulkValidationFailsClosedAndRevealDoesNotDeleteMembership() throws {
        var old=Organizer();old.hidden=["a","b"];old.folders=["a":"Work","b":"Work","x":"Other"]
        XCTAssertNil(LauncherBulkEdit.apply(.reveal,paths:["a","c"],apps:apps,organizer:old,freePlacement:false))
        XCTAssertNil(LauncherBulkEdit.apply(.hide,paths:["bad"],apps:apps,organizer:old,freePlacement:false))
        XCTAssertNil(LauncherBulkEdit.apply(.moveToFolder("Work"),paths:["a"],apps:apps,organizer:old,freePlacement:false))
        let shown=try XCTUnwrap(LauncherBulkEdit.apply(.reveal,paths:["a","b"],apps:apps,organizer:old,freePlacement:false))
        XCTAssertTrue(shown.hidden.isEmpty);XCTAssertEqual(shown.folders,old.folders)
        let moved=try XCTUnwrap(LauncherBulkEdit.apply(.moveToFolder("Other"),paths:["a","b"],apps:apps,organizer:shown,freePlacement:false))
        XCTAssertEqual(moved.folders,["a":"Other","b":"Other","x":"Other"])
    }
}
