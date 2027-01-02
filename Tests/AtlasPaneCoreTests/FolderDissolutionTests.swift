import XCTest
@testable import AtlasPaneCore

final class FolderDissolutionTests:XCTestCase {
    private let apps=["a","b","c","x","y"].map{AppEntry(path:$0,name:$0,bundleID:$0)}
    private func project(_ o:Organizer)->[LauncherItem]{
        LauncherProjectionCache.project(apps:apps,organizer:o,query:"",folder:nil,showHidden:false,searchHidden:false,
                                        ordering:.custom,folderPlacement:.mixed)
    }
    private func move(_ source:String,_ o:Organizer)throws->Organizer{
        let items=project(o)
        return try XCTUnwrap(LauncherLayoutEdit.moveOut("app:"+source,folder:"Work",organizer:o,mixedItems:items,sparseItems:items))
    }
    private func assign(_ source:String,_ destination:String?,_ o:Organizer)throws->Organizer{
        let items=project(o)
        return try XCTUnwrap(LauncherLayoutEdit.assignMembership(source,to:destination,organizer:o,mixedItems:items,sparseItems:items))
    }
    func testVisiblePenultimateMemberBecomesRootTileAndPreservesGaps() throws{
        var o=Organizer();o.folders=["a":"Work","b":"Work"];o.rootOrder=["app:x","folder:Work","app:y","app:c"]
        o.freeSlots=["app:x":2,"folder:Work":5,"app:y":8,"app:c":10,"app:missing":6];o.aliases=["a":"A+"];o.favorites=["b"]
        let result=try move("b",o)
        XCTAssertTrue(result.folders.isEmpty);XCTAssertEqual(result.rootOrder,["app:x","app:a","app:b","app:y","app:c"])
        XCTAssertEqual(result.freeSlots,["app:x":2,"app:a":5,"app:b":7,"app:y":8,"app:c":10,"app:missing":6])
        XCTAssertEqual(result.aliases,o.aliases);XCTAssertEqual(result.favorites,o.favorites);XCTAssertEqual(result.hidden,o.hidden)
    }
    func testAssignRemoveAndReassignDissolveOldFolder() throws{
        var o=Organizer();o.folders=["a":"Work","b":"Work","y":"Next"];o.rootOrder=["app:x","folder:Work","folder:Next","app:c"]
        o.freeSlots=["app:x":2,"folder:Work":5,"folder:Next":8,"app:c":10]
        let removed=try assign("a",nil,o)
        XCTAssertEqual(removed.folders,["y":"Next"]);XCTAssertEqual(removed.freeSlots?["app:b"],5);XCTAssertEqual(removed.freeSlots?["app:a"],6)
        let moved=try assign("a","Next",o)
        XCTAssertEqual(moved.folders,["a":"Next","y":"Next"]);XCTAssertEqual(moved.freeSlots?["app:b"],5);XCTAssertNil(moved.freeSlots?["app:a"])
        XCTAssertEqual(moved.freeSlots?["folder:Next"],8);XCTAssertNil(moved.freeSlots?["folder:Work"])
        let new=try assign("a","New",o)
        XCTAssertEqual(new.folders,["a":"New","y":"Next"]);XCTAssertEqual(new.freeSlots?["app:b"],5)
        XCTAssertEqual(new.freeSlots?["folder:New"],6);XCTAssertNil(new.freeSlots?["app:a"])
    }
    func testHiddenOnlyFolderDissolvesWithoutRevealingEitherApp() throws{
        var o=Organizer();o.folders=["a":"Work","b":"Work"];o.hidden=["a","b"]
        o.rootOrder=["app:x","folder:Work","app:y","app:c"];o.freeSlots=["app:x":2,"folder:Work":5,"app:y":8,"app:c":10]
        let next=try assign("a",nil,o)
        XCTAssertTrue(next.folders.isEmpty);XCTAssertEqual(next.hidden,o.hidden)
        XCTAssertEqual(next.freeSlots?["app:b"],5);XCTAssertEqual(next.freeSlots?["app:a"],6)
        XCTAssertEqual(project(next).map(\.id),["app:x","app:y","app:c"])
        XCTAssertEqual(next.freeSlots?["app:x"],2);XCTAssertEqual(next.freeSlots?["app:y"],8)
    }
    func testTwoRemainingMembersIncludingUnavailableAreNotDissolved() throws{
        var o=Organizer();o.folders=["a":"Work","b":"Work","missing":"Work"];o.hidden=["b"]
        let next=try move("a",o)
        XCTAssertEqual(next.folders,["b":"Work","missing":"Work"]);XCTAssertEqual(next.hidden,["b"])
    }
}
