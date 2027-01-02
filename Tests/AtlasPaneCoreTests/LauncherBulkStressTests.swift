import Dispatch
import Foundation
import XCTest
@testable import AtlasPaneCore

/// Opt-in synthetic release-mode stress test. Never discovers applications,
/// writes defaults, opens windows, starts background jobs or uses user data.
final class LauncherBulkStressTests:XCTestCase {
    enum Scenario:String,CaseIterable { case group, moveRoot, moveFolder }
    func testSyntheticBulkStress() throws {
        guard ProcessInfo.processInfo.environment["ATLAS_BULK_STRESS"]=="1" else{
            throw XCTSkip("Opt-in: ATLAS_BULK_STRESS=1 swift test -c release --filter LauncherBulkStressTests")
        }
        for (size,selectionCount) in [(250,20),(250,100),(1200,20),(1200,100)] {
            for free in [false,true] {
                for scenario in Scenario.allCases {
                    try exercise(size:size,count:selectionCount,free:free,scenario:scenario)
                }
            }
        }
    }
    private func exercise(size:Int,count:Int,free:Bool,scenario:Scenario) throws {
        let apps=(0..<size).map{n in AppEntry(path:"/synthetic/\(n).app",name:String(format:"Fixture %04d",n),bundleID:"dev.fixture.\(n)")}
        let paths=Array(apps[10..<(10+count)].map(\.id)),selected=Set(paths)
        let hidden=apps[size-1].id,missing="/synthetic/unavailable.app",anchor=apps[0].id
        let destMembers=[apps[size-3].id,apps[size-2].id]
        var old=Organizer()
        old.order=apps.map(\.id)
        old.hidden=[hidden];old.favorites=[anchor];old.aliases=[paths[0]:"Alias",hidden:"Hidden alias",missing:"Unavailable alias"]
        old.folders=[hidden:"Inactive",missing:"Inactive"]
        if scenario != .group { for path in paths {old.folders[path]="Source"} }
        if scenario == .moveFolder { for path in destMembers {old.folders[path]="Destination"} }
        let initial=LauncherBulkEdit.rootProjection(apps,old)
        // Both dense and free placement use the migration path (nil rank) for
        // group; the move cases use persisted rank from the rendered root.
        if scenario != .group {old.rootOrder=initial.map(\.id)+["folder:Inactive"]}
        if free {
            old.freeSlots=Dictionary(uniqueKeysWithValues:initial.enumerated().map{($0.element.id,$0.offset*2)})
            // Max active count is 1199, plus one genuinely inactive folder.
            old.freeSlots?["folder:Inactive"]=LauncherFreeGrid.maxSlots-1
        }
        XCTAssertTrue(old.validForImport)
        let operation:LauncherBulkEdit.Operation
        switch scenario {case .group:operation = .group("New");case .moveRoot:operation = .moveToRoot;case .moveFolder:operation = .moveToFolder("Destination")}
        // Baseline is the ordinary production entry point (unobserved).
        let baseline=try XCTUnwrap(LauncherBulkEdit.apply(operation,paths:paths,apps:apps,organizer:old,freePlacement:free))
        var calls=0;var elapsed:[Double]=[]
        for _ in 0..<3 {
            calls=0
            let start=DispatchTime.now().uptimeNanoseconds
            let result=try XCTUnwrap(LauncherBulkEdit.apply(operation,paths:paths,apps:apps,organizer:old,freePlacement:free,projectRoot:{ entries,state in
                calls+=1;return LauncherBulkEdit.rootProjection(entries,state)
            }))
            elapsed.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000)
            XCTAssertEqual(result,baseline,"observer changed the transaction")
            let expected=count-(scenario == .moveRoot ? 1:0)+(free ? 1:0)+(old.rootOrder == nil ? 1:0)
            XCTAssertEqual(calls,expected,"actual root projection count")
        }
        XCTAssertTrue(baseline.validForImport)
        var expectedFolders=old.folders.filter{!selected.contains($0.key)}
        switch scenario {case .group:for path in paths {expectedFolders[path]="New"};case .moveRoot:break;case .moveFolder:for path in paths {expectedFolders[path]="Destination"}}
        XCTAssertEqual(baseline.folders,expectedFolders,"exact membership incl. hidden/unavailable")
        XCTAssertEqual(baseline.aliases,old.aliases);XCTAssertEqual(baseline.hidden,old.hidden)
        XCTAssertEqual(baseline.favorites,old.favorites);XCTAssertEqual(baseline.order,old.order)
        let beforeRoot=Set(initial.map(\.id)),afterRoot=Set(LauncherBulkEdit.rootProjection(apps,baseline).map(\.id))
        switch scenario {
        case .group:
            XCTAssertEqual(afterRoot,beforeRoot.subtracting(paths.map{"app:"+$0}).union(["folder:New"]))
        case .moveRoot:
            XCTAssertEqual(afterRoot,beforeRoot.subtracting(["folder:Source"]).union(paths.map{"app:"+$0}))
        case .moveFolder:
            XCTAssertEqual(afterRoot,beforeRoot.subtracting(["folder:Source"]))
        }
        if free {
            XCTAssertEqual(baseline.freeSlots?["folder:Inactive"],old.freeSlots?["folder:Inactive"],"inactive slot moved")
            XCTAssertEqual(baseline.freeSlots?["app:"+anchor],old.freeSlots?["app:"+anchor])
            let unaffected=beforeRoot.intersection(afterRoot)
            for id in unaffected {XCTAssertEqual(baseline.freeSlots?[id],old.freeSlots?[id],"untouched tile moved: \(id)")}
            if scenario == .group {XCTAssertEqual(baseline.freeSlots?["folder:New"],old.freeSlots?["app:"+paths[0]])}
            if scenario == .moveRoot {XCTAssertEqual(baseline.freeSlots?["app:"+paths[count-1]],old.freeSlots?["folder:Source"])}
            if scenario != .group {XCTAssertNil(baseline.freeSlots?["folder:Source"])}
            if scenario == .moveFolder {XCTAssertEqual(baseline.freeSlots?["folder:Destination"],old.freeSlots?["folder:Destination"])}
        }else{XCTAssertNil(baseline.freeSlots)}
        if scenario != .group {XCTAssertFalse(baseline.rootOrder?.contains("folder:Source") ?? false)}
        // This is the exact one-level undo record used by Model; verify it
        // restores everything and no longer matches after undo or new edits.
        let undo=LauncherUndoRecord(before:old,after:baseline,beforeOrdering:.alphabetical,afterOrdering:.custom)
        XCTAssertTrue(undo.matches(baseline,ordering:.custom));XCTAssertEqual(undo.before,old)
        XCTAssertEqual(undo.beforeOrdering,.alphabetical);XCTAssertFalse(undo.matches(undo.before,ordering:undo.beforeOrdering))
        var stale=baseline;stale.aliases[anchor]="Later edit"
        XCTAssertFalse(undo.matches(stale,ordering:.custom));XCTAssertFalse(undo.matches(baseline,ordering:.usage))
        let sorted=elapsed.sorted()
        print("BULK_STRESS catalog=\(size) selected=\(count) free=\(free) scenario=\(scenario.rawValue) projections=\(calls) elapsed_ms_min=\(sorted[0]) median=\(sorted[1]) max=\(sorted[2])")
    }
}
