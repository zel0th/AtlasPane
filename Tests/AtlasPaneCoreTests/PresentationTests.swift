import XCTest
import Foundation
import CoreGraphics
@testable import AtlasPaneCore

final class PresentationTests:XCTestCase {
    func testSwitcherShortcutMigrationAndExactModifiers(){
        XCTAssertEqual(SwitcherShortcut.load(raw:nil,legacyAlternative:false),.option)
        XCTAssertEqual(SwitcherShortcut.load(raw:nil,legacyAlternative:true),.controlOption)
        XCTAssertEqual(SwitcherShortcut.load(raw:"command",legacyAlternative:true),.command)
        XCTAssertEqual(SwitcherShortcut.load(raw:"unknown",legacyAlternative:true),.controlOption)
        for command in [false,true] {for option in [false,true] {for control in [false,true] {
            let matching=SwitcherShortcut.allCases.filter{$0.matches(command:command,option:option,control:control)}
            XCTAssertLessThanOrEqual(matching.count,1)
            if let mode=matching.first {
                XCTAssertTrue(mode.held(command:command,option:option,control:control))
            }
        }}}
        XCTAssertTrue(SwitcherShortcut.command.matches(command:true,option:false,control:false))
        XCTAssertFalse(SwitcherShortcut.command.matches(command:true,option:true,control:false))
        XCTAssertFalse(SwitcherShortcut.command.matches(command:true,option:false,control:true))
        XCTAssertFalse(SwitcherShortcut.command.held(command:false,option:true,control:false))
        XCTAssertFalse(SwitcherShortcut.controlOption.held(command:false,option:true,control:false))
    }
    func testWindowSwitcherIsBoundedByUsableDisplay(){
        for n in [0,1,3,5,50,1000] {
            for style in SwitcherStyle.allCases {
                for display in [CGSize(width:1024,height:712),CGSize(width:1710,height:1072),CGSize(width:320,height:240)] {
                    let p=SwitcherGrid.panelSize(count:n,available:display,style:style)
                    XCTAssertGreaterThan(p.width,0);XCTAssertGreaterThan(p.height,0)
                    XCTAssertLessThanOrEqual(p.width,display.width)
                    XCTAssertLessThanOrEqual(p.height,display.height)
                    XCTAssertGreaterThanOrEqual(SwitcherGrid.columns(count:n,width:p.width,style:style),1)
                }
            }
        }
        XCTAssertEqual(SwitcherGrid.columns(count:5,width:1400,style:.titles),1)
        XCTAssertLessThan(SwitcherGrid.panelSize(count:2,available:CGSize(width:1710,height:1072),style:.thumbnails).width,980)
    }
    func testVisibilityFiltersDoNotConflateHiddenAndMinimized(){
        let visible=SwitcherVisibility(minimized:false,hidden:true,fullscreen:false)
        XCTAssertTrue(visible.includes(minimized:false,hidden:true,fullscreen:false))
        XCTAssertFalse(visible.includes(minimized:true,hidden:false,fullscreen:false))
        XCTAssertFalse(visible.includes(minimized:false,hidden:false,fullscreen:true))
        XCTAssertTrue(visible.includes(minimized:false,hidden:false,fullscreen:false))
        let all=SwitcherVisibility()
        XCTAssertTrue(all.includes(minimized:true,hidden:true,fullscreen:true))
    }
    func testSearchHeaderRemainsWithinDisplay(){
        let wide=CGSize(width:1710,height:1072)
        let compact=CGSize(width:320,height:240)
        let basic=SwitcherGrid.panelSize(count:2,available:wide,style:.thumbnails)
        let search=SwitcherGrid.panelSize(count:2,available:wide,style:.thumbnails,searchable:true)
        XCTAssertEqual(search.height-basic.height,38)
        XCTAssertLessThanOrEqual(SwitcherGrid.panelSize(count:2,available:compact,style:.thumbnails,searchable:true).height,compact.height)
    }
    func testGroupingDoesNotDuplicateOrReorderFolderMembers(){
        let a=AppEntry(path:"a",name:"A",bundleID:"a"),b=AppEntry(path:"b",name:"B",bundleID:"b")
        let c=AppEntry(path:"c",name:"C",bundleID:"c"),d=AppEntry(path:"d",name:"D",bundleID:"d")
        let result=LauncherItem.group(entries:[a,b,c,d],folderByID:["a":"Work","c":"Work"],groupFolders:true)
        XCTAssertEqual(result.map(\.id),["folder:Work","app:b","app:d"])
        XCTAssertEqual(result[0].members,[a,c])
        let search=LauncherItem.group(entries:[a,c],folderByID:["a":"Work","c":"Work"],groupFolders:false)
        XCTAssertEqual(search.map(\.id),["app:a","app:c"])
    }
    func testLauncherProjectionCacheMatchesReferenceAcrossKeysAndMutations(){
        var apps=(0..<220).map{AppEntry(path:"app-\($0)",name:"Application \($0)",bundleID:"fixture.\($0)")}
        var organizer=Organizer()
        organizer.folders=["app-1":"Work","app-2":"Work","app-3":"Other"]
        organizer.hidden=["app-2","app-7"];organizer.favorites=["app-1","app-9"]
        organizer.aliases=["app-5":"Renamed"];organizer.order=["app-9","app-3","app-1"]
        var cache=LauncherProjectionCache()
        func verify(){
            for q in ["","App","Renamed","fixture.2","no matches"]{
                for folder in [nil,"Work","Other"] as [String?] {
                    for hidden in [false,true]{
                        for searchHidden in [false,true] {
                            let source=hidden ? apps.filter{organizer.hidden.contains($0.id)}:apps
                            var entries=organizer.entries(source,query:q,folder:q.isEmpty && !hidden ? folder:nil,showHidden:hidden || (!q.isEmpty && searchHidden))
                            if folder != nil && q.isEmpty && !hidden {
                                let rank=Dictionary(uniqueKeysWithValues:organizer.order.enumerated().map{($0.element,$0.offset)})
                                entries=entries.enumerated().sorted{a,b in
                                    let ra=rank[a.element.id] ?? Int.max,rb=rank[b.element.id] ?? Int.max
                                    return ra==rb ? a.offset<b.offset:ra<rb
                                }.map(\.element)
                            }
                            let expected=LauncherItem.group(entries:entries,folderByID:organizer.folders,groupFolders:q.isEmpty && folder==nil && !hidden)
                            for _ in 0..<2{
                                XCTAssertEqual(cache.items(apps:apps,organizer:organizer,query:q,folder:folder,showHidden:hidden,searchHidden:searchHidden),expected)
                            }
                        }
                    }
                }
            }
        }
        verify()
        organizer.aliases["app-4"]="New name";organizer.hidden.remove("app-2")
        organizer.favorites.insert("app-11");organizer.folders["app-8"]="Work";organizer.order.reverse()
        cache.invalidate();verify()
        apps.removeFirst();apps.append(.init(path:"new",name:"New",bundleID:"new"))
        cache.invalidate();verify()
        cache.invalidate();verify()
    }
    func testLauncherProjectionRepeatedReadBenchmark(){
        // Actual native wall-clock measurement in XCTest, not whole-app CPU/RAM.
        // Alternating baseline/cache order reduces warm-up bias.
        for count in [220,1000] {
            let apps=(0..<count).map{AppEntry(path:"qa-\($0)",name:"Application \($0 % 71)-\($0)",bundleID:"qa.\($0)")}
            var organizer=Organizer()
            for i in 0..<count where i%5==0 {organizer.folders["qa-\(i)"]="Folder \(i%17)"}
            for i in 0..<count where i%13==0 {organizer.hidden.insert("qa-\(i)")}
            let expected=LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,showHidden:false,searchHidden:true)
            var before:[UInt64]=[],after:[UInt64]=[]
            for run in 0..<7 {
                for cached in (run%2==0 ? [false,true]:[true,false]) {
                    var cache=LauncherProjectionCache()
                    let start=DispatchTime.now().uptimeNanoseconds
                    var checksum=0
                    for _ in 0..<40 {
                        let result=cached ? cache.items(apps:apps,organizer:organizer,query:"",folder:nil,showHidden:false,searchHidden:true) :
                            LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,showHidden:false,searchHidden:true)
                        checksum+=result.count
                    }
                    let elapsed=DispatchTime.now().uptimeNanoseconds-start
                    XCTAssertEqual(checksum,expected.count*40)
                    if run>0 {if cached{after.append(elapsed)}else{before.append(elapsed)}}
                }
            }
            print("ATLAS_LAUNCHER_PROJECTION_BENCH count=\(count) reads=40 baseline_ns=\(before.sorted()[3]) cached_ns=\(after.sorted()[3]) samples=6")
        }
    }
    func testAlphabeticalLauncherPreservesCustomOrderAndCacheKey(){
        let apps=[AppEntry(path:"a",name:"Alpha",bundleID:"a"),AppEntry(path:"b",name:"Beta",bundleID:"b"),AppEntry(path:"z",name:"Zulu",bundleID:"z")]
        var organizer=Organizer()
        organizer.order=["b","a","z"];organizer.favorites=["z"]
        var cache=LauncherProjectionCache()
        func ids(_ custom:Bool)->[String]{
            cache.items(apps:apps,organizer:organizer,query:"",folder:nil,showHidden:false,searchHidden:true,customOrder:custom).map(\.id)
        }
        XCTAssertEqual(ids(true),["app:z","app:b","app:a"])
        XCTAssertEqual(ids(false),["app:a","app:b","app:z"])
        XCTAssertEqual(ids(true),["app:z","app:b","app:a"])
        XCTAssertEqual(organizer.order,["b","a","z"])
    }
    func testLauncherScreenAreaAlwaysReservesTopEdge(){
        let display=CGRect(x:-1200,y:-300,width:1200,height:800)
        let bottomDock=CGRect(x:-1200,y:-235,width:1200,height:706)
        XCTAssertEqual(LauncherDisplayArea.workArea.frame(display:display,visible:bottomDock),bottomDock)
        XCTAssertEqual(LauncherDisplayArea.includeDockArea.frame(display:display,visible:bottomDock),CGRect(x:-1200,y:-300,width:1200,height:771))
        let leftDock=CGRect(x:-1130,y:-300,width:1130,height:771)
        XCTAssertEqual(LauncherDisplayArea.includeDockArea.frame(display:display,visible:leftDock),CGRect(x:-1200,y:-300,width:1200,height:771))
        let noDock=CGRect(x:-1200,y:-300,width:1200,height:771)
        XCTAssertEqual(LauncherDisplayArea.workArea.frame(display:display,visible:noDock),noDock)
        XCTAssertEqual(LauncherDisplayArea.includeDockArea.frame(display:display,visible:noDock),noDock)
    }
    func testLauncherCoversOnlySelectedMenuBarAndPreservesDock(){
        let external=CGRect(x:-2560,y:420,width:2560,height:1440)
        let bottom=CGRect(x:-2560,y:500,width:2560,height:1324)
        let left=CGRect(x:-2490,y:420,width:2490,height:1404)
        let right=CGRect(x:-2560,y:420,width:2490,height:1404)
        let selector=LauncherDisplayArea.workArea
        XCTAssertEqual(selector.frame(display:external,visible:bottom,coverMenuBar:true),CGRect(x:-2560,y:500,width:2560,height:1360))
        XCTAssertEqual(selector.frame(display:external,visible:left,coverMenuBar:true),CGRect(x:-2490,y:420,width:2490,height:1440))
        XCTAssertEqual(selector.frame(display:external,visible:right,coverMenuBar:true),CGRect(x:-2560,y:420,width:2490,height:1440))
        XCTAssertEqual(LauncherDisplayArea.includeDockArea.frame(display:external,visible:bottom,coverMenuBar:true),external)
        let internalDisplay=CGRect(x:0,y:0,width:1440,height:932)
        XCTAssertTrue(selector.frame(display:external,visible:bottom,coverMenuBar:true).intersection(internalDisplay).isEmpty)
    }
    func testFreeGridMoveSwapAndStableHoles(){
        let apps=(0..<6).map{AppEntry(path:"a\($0)",name:"App \($0)",bundleID:"a\($0)")}
        let items=LauncherItem.group(entries:apps,folderByID:["a0":"Work","a1":"Work"],groupFolders:true)
        let cells=LauncherFreeGrid.cells(items:items,saved:[:],padding:7)
        XCTAssertEqual(cells.count,7)
        XCTAssertEqual(cells[0].item?.id,"folder:Work")
        let moved=LauncherFreeGrid.move("folder:Work",to:6,cells:cells)!
        let sparse=LauncherFreeGrid.cells(items:items,saved:moved,padding:7)
        XCTAssertNil(sparse[0].item)
        XCTAssertEqual(sparse[6].item?.id,"folder:Work")
        XCTAssertEqual(sparse[1].item,cells[1].item)
        let swapped=LauncherFreeGrid.move("folder:Work",to:1,cells:sparse)!
        let final=LauncherFreeGrid.cells(items:items,saved:swapped,padding:4)
        XCTAssertEqual(final[1].item?.id,"folder:Work")
        XCTAssertEqual(final[6].item,cells[1].item)
        XCTAssertNil(final[0].item)
        XCTAssertNil(LauncherFreeGrid.move("not-in-grid",to:0,cells:final))
        XCTAssertNil(LauncherFreeGrid.move("folder:Work",to:9999,cells:final))
    }
    func testFreeGridLegacyJSONAndBoundedImport() throws {
        let old=Organizer()
        var imported=try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(old))
        XCTAssertNil(imported.freeSlots)
        imported.freeSlots=["app:a":2399,"folder:Work":3]
        XCTAssertTrue(imported.validForImport)
        XCTAssertEqual(try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(imported)),imported)
        imported.freeSlots=["app:a":3,"folder:Work":3]
        XCTAssertFalse(imported.validForImport)
        imported.freeSlots=["app:a":Int.max]
        XCTAssertFalse(imported.validForImport)
        let apps=[AppEntry(path:"a",name:"A",bundleID:"a"),AppEntry(path:"b",name:"B",bundleID:"b")]
        let cells=LauncherFreeGrid.cells(items:LauncherItem.group(entries:apps,folderByID:[:],groupFolders:true),saved:["app:a":Int.max,"app:b":2399],padding:80)
        XCTAssertEqual(cells.count,2400)
        XCTAssertEqual(cells[2399].item?.id,"app:b")
        XCTAssertEqual(cells.compactMap(\.item).count,2)
    }
    func testPagination(){
        XCTAssertEqual(LauncherItem.pageCount(total:0,columns:7,rows:5),1)
        XCTAssertEqual(LauncherItem.pageCount(total:35,columns:7,rows:5),1)
        XCTAssertEqual(LauncherItem.pageCount(total:36,columns:7,rows:5),2)
        XCTAssertEqual(LauncherItem.pageCount(total:70,columns:7,rows:5),2)
        XCTAssertEqual(LauncherItem.pageCount(total:2,columns:0,rows:0),2)
    }
    func testImportValidation(){
        var o=Organizer()
        o.order=["app-a","app-b"];o.folders=["app-a":"Work"];o.aliases=["app-b":"Notes"]
        XCTAssertTrue(o.validForImport)
        o.order.append("app-a");XCTAssertFalse(o.validForImport)
        o.order=["app-a"];o.aliases["app-a"]=String(repeating:"x",count:81)
        XCTAssertFalse(o.validForImport)
    }
    func testBufferedWindowSelectionAppliesEveryStepOnce(){
        XCTAssertNil(SwitcherSelection.index(start:1,steps:0,count:0))
        let commands=[1,1,-1,1,-1]
        let pending=commands.reduce(0){SwitcherSelection.accumulate($0,delta:$1)}
        XCTAssertEqual(SwitcherSelection.index(start:1,steps:pending,count:4),2)
        XCTAssertEqual(SwitcherSelection.index(start:-1,steps:-1,count:4),2)
        XCTAssertEqual(SwitcherSelection.index(start:1,steps:6,count:4),3)
        XCTAssertEqual(SwitcherSelection.index(start:0,steps:-9,count:4),3)
        XCTAssertEqual(SwitcherSelection.index(start:1,steps:99,count:1),0)
    }
    func testSwitcherSelectionDoesNotOverflow(){
        XCTAssertEqual(SwitcherSelection.index(start:Int.max,steps:Int.max,count:Int.max),0)
        XCTAssertEqual(SwitcherSelection.index(start:Int.min,steps:-1,count:4),3)
        XCTAssertEqual(SwitcherSelection.accumulate(Int.max,delta:1),Int.max)
        XCTAssertEqual(SwitcherSelection.accumulate(Int.min,delta:-1),Int.min)
    }
    func testLauncherResumePolicyPreferencesRoundTrip() throws {
        let suite="AtlasPane.QA."+UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{store.removePersistentDomain(forName:suite)}
        XCTAssertEqual(LauncherResumePolicy.load(from:store),.afterFiveMinutes)
        for policy in LauncherResumePolicy.allCases {
            policy.save(to:store)
            let reopened=try XCTUnwrap(UserDefaults(suiteName:suite))
            XCTAssertEqual(LauncherResumePolicy.load(from:reopened),policy)
        }
        store.set("invalid",forKey:"launcherResumePolicy")
        XCTAssertEqual(LauncherResumePolicy.load(from:store),.afterFiveMinutes)
    }
    func testLauncherResumePolicyWithoutPolling(){
        let now=Date(timeIntervalSince1970:600)
        XCTAssertTrue(LauncherResumePolicy.afterFiveMinutes.resets(lastClosed:nil,now:now))
        XCTAssertTrue(LauncherResumePolicy.alwaysFirst.resets(lastClosed:now,now:now))
        XCTAssertFalse(LauncherResumePolicy.afterFiveMinutes.resets(lastClosed:now.addingTimeInterval(-299),now:now))
        XCTAssertTrue(LauncherResumePolicy.afterFiveMinutes.resets(lastClosed:now.addingTimeInterval(-300),now:now))
        XCTAssertFalse(LauncherResumePolicy.remember.resets(lastClosed:now.addingTimeInterval(-3600),now:now))
        XCTAssertTrue(LauncherResumePolicy.remember.resets(lastClosed:now.addingTimeInterval(1),now:now))
    }
    func testHiddenOnlyIncludesNoVisibleOrFolderTilesEvenInSearch(){
        let a=AppEntry(path:"a",name:"Foo visible",bundleID:"a"),b=AppEntry(path:"b",name:"Foo hidden",bundleID:"b")
        var org=Organizer();org.folders=["a":"Shared","b":"Shared"];org.hidden=["b"]
        for query in ["","Foo"] {
            let hidden=LauncherProjectionCache.project(apps:[a,b],organizer:org,query:query,folder:"Shared",
                showHidden:true,searchHidden:true,ordering:.alphabetical)
            XCTAssertEqual(hidden.map(\.id),["app:b"])
        }
        let ordinary=LauncherProjectionCache.project(apps:[a,b],organizer:org,query:"Foo",folder:nil,
            showHidden:false,searchHidden:false,ordering:.alphabetical)
        XCTAssertEqual(ordinary.map(\.id),["app:a"])
    }
    func testUsageAndAlphabeticalSortFolderNamesAndStableTies(){
        let apps=[AppEntry(path:"a",name:"Zulu",bundleID:"a"),AppEntry(path:"b",name:"Beta",bundleID:"b"),
                  AppEntry(path:"c",name:"Alpha",bundleID:"c"),AppEntry(path:"d",name:"Alpha",bundleID:"d")]
        var org=Organizer();org.folders=["a":"Work","b":"Work"];org.rootOrder=["app:d","folder:Work","app:c"]
        var cache=LauncherProjectionCache()
        func ids(_ mode:LauncherOrdering,_ folders:LauncherFolderPlacement,_ usage:[String:Int]=[:])->[String]{
            cache.items(apps:apps,organizer:org,query:"",folder:nil,showHidden:false,searchHidden:false,
                        ordering:mode,folderPlacement:folders,usage:usage).map(\.id)
        }
        XCTAssertEqual(ids(.custom,.mixed),["app:d","folder:Work","app:c"])
        XCTAssertEqual(ids(.alphabetical,.mixed),["app:c","app:d","folder:Work"])
        XCTAssertEqual(ids(.usage,.mixed,["a":3,"b":4,"c":6,"d":6]),["folder:Work","app:c","app:d"])
        cache.invalidate()
        XCTAssertEqual(ids(.usage,.mixed,["c":10,"d":1]),["app:c","app:d","folder:Work"])
        XCTAssertEqual(ids(.alphabetical,.foldersFirst),["folder:Work","app:c","app:d"])
        XCTAssertEqual(ids(.custom,.foldersFirst),["folder:Work","app:d","app:c"])
        XCTAssertEqual(ids(.custom,.mixed),["app:d","folder:Work","app:c"])
    }
    func testRootDropCreatesJoinsAndReordersWithStableTileOrder() throws {
        let apps=(0..<4).map{AppEntry(path:"a\($0)",name:"App \($0)",bundleID:"b\($0)")}
        var org=Organizer();org.rootOrder=["app:hidden","app:a3","app:a0","app:a1","app:a2"]
        org.folders["hidden"]="new folder" // ensure a case-insensitive name collision
        func project(_ o:Organizer)->[LauncherItem]{
            LauncherProjectionCache.project(apps:apps,organizer:o,query:"",folder:nil,showHidden:false,searchHidden:false,ordering:.custom)
        }
        let created=try XCTUnwrap(LauncherLayoutEdit.drop(source:"app:a0",target:"app:a1",zone:.center,items:project(org),organizer:org,inFolder:false,
            folderPlacement:.mixed,newFolderName:"New Folder",slots:["app:a0":2,"app:a1":8,"app:a2":11,"app:a3":1]))
        XCTAssertEqual(created.folders["a0"],"New Folder 2")
        XCTAssertEqual(created.folders["a1"],"New Folder 2")
        XCTAssertEqual(project(created).map(\.id),["app:a3","folder:New Folder 2","app:a2"])
        XCTAssertEqual(created.freeSlots,["folder:New Folder 2":8,"app:a2":11,"app:a3":1])
        let joined=try XCTUnwrap(LauncherLayoutEdit.drop(source:"app:a2",target:"folder:New Folder 2",zone:.center,items:project(created),organizer:created,inFolder:false,
            folderPlacement:.mixed,newFolderName:"New Folder"))
        XCTAssertEqual(project(joined).first(where:{$0.folder=="New Folder 2"})?.members.count,3)
        let moved=try XCTUnwrap(LauncherLayoutEdit.drop(source:"folder:New Folder 2",target:"app:a3",zone:.before,items:project(joined),organizer:joined,inFolder:false,
            folderPlacement:.mixed,newFolderName:"New Folder"))
        XCTAssertEqual(project(moved).map(\.id),["folder:New Folder 2","app:a3"])
        XCTAssertTrue(moved.rootOrder?.contains("app:hidden") == true)
        XCTAssertTrue(moved.validForImport)
        XCTAssertEqual(try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(moved)),moved)
        XCTAssertNil(LauncherLayoutEdit.drop(source:"missing",target:"app:a3",zone:.center,items:project(moved),organizer:moved,inFolder:false,folderPlacement:.mixed,newFolderName:"New Folder"))
    }
    func testFolderInteriorNeverCreatesNestedFolderAndOrdersFavorite(){
        let a=AppEntry(path:"a",name:"Alpha",bundleID:"a"),b=AppEntry(path:"b",name:"Beta",bundleID:"b")
        var org=Organizer();org.folders=["a":"Work","b":"Work"];org.favorites=["b"]
        let items=LauncherProjectionCache.project(apps:[a,b],organizer:org,query:"",folder:"Work",showHidden:false,searchHidden:false,ordering:.custom)
        XCTAssertEqual(items.map(\.id),["app:b","app:a"])
        let result=LauncherLayoutEdit.drop(source:"app:a",target:"app:b",zone:.center,items:items,organizer:org,inFolder:true,folderPlacement:.mixed,newFolderName:"New")
        XCTAssertEqual(result?.folders,org.folders)
        let reordered=LauncherProjectionCache.project(apps:[a,b],organizer:result ?? org,query:"",folder:"Work",showHidden:false,searchHidden:false,ordering:.custom)
        XCTAssertEqual(reordered.map(\.id),["app:a","app:b"])
    }
    func testDropZonesRejectExternalCoordinatesAndDistinguishEdges(){
        let size=CGSize(width:120,height:100)
        XCTAssertEqual(LauncherDropZone.at(location:CGPoint(x:60,y:50),size:size),.center)
        XCTAssertEqual(LauncherDropZone.at(location:CGPoint(x:5,y:50),size:size),.before)
        XCTAssertEqual(LauncherDropZone.at(location:CGPoint(x:113,y:50),size:size),.after)
        XCTAssertNil(LauncherDropZone.at(location:CGPoint(x:-1,y:50),size:size))
        XCTAssertNil(LauncherDropZone.at(location:CGPoint(x:60,y:CGFloat.infinity),size:size))
    }
    func testLauncherPointerHitUsesActualTileRectAndClippedViewport(){
        let viewport=CGRect(x:0,y:0,width:240,height:100)
        let tiles=["app:a":CGRect(x:0,y:0,width:90,height:100),
                   "app:b":CGRect(x:100,y:0,width:100,height:100),
                   "empty:4":CGRect(x:210,y:0,width:100,height:100),
                   "app:offscreen":CGRect(x:100,y:110,width:100,height:100)]
        func hit(_ x:CGFloat,_ y:CGFloat,tiles candidates:[String:CGRect]?=nil)->LauncherPointerHit?{
            LauncherPointerHit.resolve(point:CGPoint(x:x,y:y),viewport:viewport,tiles:candidates ?? tiles,excluding:"app:a")
        }
        XCTAssertEqual(hit(150,50)?.id,"app:b")
        XCTAssertEqual(hit(150,50)?.zone,.center)
        XCTAssertEqual(hit(105,50)?.zone,.before)
        XCTAssertEqual(hit(195,50)?.zone,.after)
        XCTAssertEqual(hit(225,50)?.id,"empty:4")
        XCTAssertNil(hit(250,50)) // clipped part of an instantiated cell
        XCTAssertNil(hit(150,150)) // offscreen lazy row
        XCTAssertNil(hit(45,50)) // source is not a target
        XCTAssertNil(hit(95,50)) // gap
        XCTAssertNil(hit(.infinity,50))
        var ambiguous=tiles
        ambiguous["folder:F"]=CGRect(x:120,y:0,width:100,height:100)
        XCTAssertNil(hit(150,50,tiles:ambiguous))
    }

    func testUsageCounterBoundedAndLocalPreferencesRoundTrip() throws{
        let old=["a":999_999]
        XCTAssertNil(LauncherUsageCounter.record("invalid",counts:old,valid:["a"]))
        let counted=try XCTUnwrap(LauncherUsageCounter.record("a",counts:old,valid:["a"]))
        XCTAssertEqual(counted,["a":1_000_000])
        XCTAssertNil(LauncherUsageCounter.record("a",counts:counted,valid:["a"]))
        let counts=Dictionary(uniqueKeysWithValues:(0..<1200).map{("app-"+String($0),1)})
        let added=try XCTUnwrap(LauncherUsageCounter.record("new",counts:counts,valid:["new"]))
        XCTAssertEqual(added,["new":1])
        let suite="AtlasPane.QA.LauncherPreferences."+UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{store.removePersistentDomain(forName:suite)}
        store.set(LauncherOrdering.usage.rawValue,forKey:"launcherOrdering")
        store.set(LauncherFolderPlacement.foldersFirst.rawValue,forKey:"launcherFolderPlacement")
        store.set(added,forKey:"launcherUsage")
        let reopened=try XCTUnwrap(UserDefaults(suiteName:suite))
        XCTAssertEqual(LauncherOrdering(rawValue:reopened.string(forKey:"launcherOrdering") ?? ""),.usage)
        XCTAssertEqual(LauncherFolderPlacement(rawValue:reopened.string(forKey:"launcherFolderPlacement") ?? ""),.foldersFirst)
        XCTAssertEqual(reopened.dictionary(forKey:"launcherUsage") as? [String:Int],added)
    }

    func testSparseManualRootReorderAcrossDenseModesPreservesActualGaps() throws {
        let apps=[AppEntry(path:"a",name:"Alpha",bundleID:"a"),AppEntry(path:"b",name:"Beta",bundleID:"b"),
                  AppEntry(path:"f1",name:"One",bundleID:"f1"),AppEntry(path:"f2",name:"Two",bundleID:"f2"),
                  AppEntry(path:"u",name:"Zulu",bundleID:"u")]
        var original=Organizer()
        original.folders=["f1":"Work","f2":"Work"]
        original.rootOrder=["app:a","folder:Work","app:b","app:u","app:hidden"]
        original.freeSlots=["app:a":2,"folder:Work":5,"app:b":8,"app:u":12,"app:hidden":17]
        func project(_ o:Organizer,_ order:LauncherOrdering,_ placement:LauncherFolderPlacement)->[LauncherItem]{
            LauncherProjectionCache.project(apps:apps,organizer:o,query:"",folder:nil,showHidden:false,searchHidden:false,
                ordering:order,folderPlacement:placement)
        }
        let oldMixed=project(original,.custom,.mixed)
        for (order,placement) in [(LauncherOrdering.custom,LauncherFolderPlacement.foldersFirst),(.alphabetical,.foldersFirst),(.alphabetical,.mixed)]{
            let before=original.freeSlots
            let dense=project(original,order,placement),mixed=project(original,order,.mixed)
            XCTAssertEqual(original.freeSlots,before) // mode projection alone never writes
            let edited=try XCTUnwrap(LauncherLayoutEdit.drop(source:"app:b",target:"app:a",zone:.before,items:dense,
                organizer:original,inFolder:false,folderPlacement:placement,newFolderName:"New Folder",
                slots:before,mixedItems:mixed,sparseItems:oldMixed))
            // A partitioned edit rotates only app cells, keeping the folder
            // in slot 5. Mixed mode permits a move across the folder: placing
            // Beta immediately before Alpha moves the intervening folder to 8.
            let expectedSlots = placement == .foldersFirst
                ? ["app:b":2,"folder:Work":5,"app:a":8,"app:u":12,"app:hidden":17]
                : ["app:b":2,"app:a":5,"folder:Work":8,"app:u":12,"app:hidden":17]
            XCTAssertEqual(edited.freeSlots,expectedSlots)
            XCTAssertTrue(edited.validForImport)
            let reopened=try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(edited))
            let returned=project(reopened,.custom,.mixed)
            let cells=LauncherFreeGrid.cells(items:returned,saved:reopened.freeSlots ?? [:],padding:7)
            XCTAssertEqual(cells[2].item?.id,"app:b")
            XCTAssertEqual(cells[5].item?.id,placement == .foldersFirst ? "folder:Work":"app:a")
            XCTAssertEqual(cells[8].item?.id,placement == .foldersFirst ? "app:a":"folder:Work")
            XCTAssertEqual(cells[12].item?.id,"app:u")
            for gap in [0,1,3,4,6,7,9,10,11]{XCTAssertNil(cells[gap].item)}
            let expectedOrder = order == .custom
                ? ["app:b","folder:Work","app:a","app:u"]
                : ["app:b","app:a","folder:Work","app:u"]
            XCTAssertEqual(returned.map(\.id),expectedOrder)
            // Round-trip preserves the selected sparse slot representation.
            XCTAssertEqual(reopened.freeSlots,expectedSlots)
            XCTAssertEqual(Set((reopened.freeSlots ?? [:]).values).count,(reopened.freeSlots ?? [:]).count)
        }
        XCTAssertEqual(original.freeSlots,["app:a":2,"folder:Work":5,"app:b":8,"app:u":12,"app:hidden":17])
    }

    func testSparseFolderCreationAndJoinKeepTargetSlotsAndUnrelatedGaps() throws{
        let apps=[AppEntry(path:"a",name:"Alpha",bundleID:"a"),AppEntry(path:"b",name:"Beta",bundleID:"b"),
                  AppEntry(path:"f",name:"Folder member",bundleID:"f"),AppEntry(path:"u",name:"Zulu",bundleID:"u")]
        var original=Organizer();original.folders=["f":"Work"]
        original.rootOrder=["app:a","folder:Work","app:b","app:u"]
        original.freeSlots=["app:a":2,"folder:Work":5,"app:b":8,"app:u":12,"app:unshown":17]
        func project(_ o:Organizer,_ placement:LauncherFolderPlacement)->[LauncherItem]{
            LauncherProjectionCache.project(apps:apps,organizer:o,query:"",folder:nil,showHidden:false,searchHidden:false,
                ordering:.custom,folderPlacement:placement)
        }
        func grouped(_ o:Organizer,source:String,target:String)throws->Organizer{
            try XCTUnwrap(LauncherLayoutEdit.drop(source:source,target:target,zone:.center,items:project(o,.foldersFirst),
                organizer:o,inFolder:false,folderPlacement:.foldersFirst,newFolderName:"New Folder",
                slots:o.freeSlots,mixedItems:project(o,.mixed),sparseItems:project(o,.mixed)))
        }
        let made=try grouped(original,source:"app:a",target:"app:b")
        XCTAssertEqual(made.freeSlots,["folder:Work":5,"folder:New Folder":8,"app:u":12,"app:unshown":17])
        let joined=try grouped(made,source:"app:u",target:"folder:New Folder")
        XCTAssertEqual(joined.freeSlots,["folder:Work":5,"folder:New Folder":8,"app:unshown":17])
        let reopened=try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(joined))
        let cells=LauncherFreeGrid.cells(items:project(reopened,.mixed),saved:reopened.freeSlots ?? [:],padding:14)
        XCTAssertEqual(cells[5].item?.id,"folder:Work");XCTAssertEqual(cells[8].item?.id,"folder:New Folder")
        XCTAssertEqual(cells[8].item?.members.count,3)
        for gap in [0,1,2,3,4,6,7,9,10,11,12]{XCTAssertNil(cells[gap].item)}
        XCTAssertTrue(reopened.validForImport)
    }

    func testFolderSuggestedNamesFromLocalCategoriesAndLegacyCatalog() throws{
        let a=AppEntry(path:"a",name:"A",bundleID:"a",category:"public.app-category.business")
        let b=AppEntry(path:"b",name:"B",bundleID:"b",category:"public.app-category.productivity")
        let c=AppEntry(path:"c",name:"C",bundleID:"c",category:"public.app-category.video")
        let d=AppEntry(path:"d",name:"D",bundleID:"d",category:"public.app-category.photography")
        let legacy=try JSONDecoder().decode(AppEntry.self,from:Data(#"{"path":"p","name":"P","bundleID":"p"}"#.utf8))
        XCTAssertNil(legacy.category)
        XCTAssertEqual(LauncherFolderCategory.suggestedName(a,b,russian:true),"Офис")
        XCTAssertEqual(LauncherFolderCategory.suggestedName(a,b,russian:false),"Office")
        XCTAssertEqual(LauncherFolderCategory.suggestedName(c,d,russian:true),"Медиа")
        XCTAssertNil(LauncherFolderCategory.suggestedName(a,c,russian:false))
        XCTAssertNil(LauncherFolderCategory.suggestedName(a,legacy,russian:true))
        XCTAssertEqual(LauncherLayoutEdit.uniqueFolderName("Офис",existing:["офис","Офис 2"]),"Офис 3")
        XCTAssertEqual(try JSONDecoder().decode(AppEntry.self,from:JSONEncoder().encode(a)),a)
    }

    func testFolderRenameAtomicForHiddenAndInactiveRecords() throws{
        var original=Organizer();original.folders=["a":"Work","b":"Work","hidden":"Work","u":"Other"]
        original.hidden=["hidden"];original.aliases=["a":"Alias"];original.order=["a","b"]
        original.rootOrder=["folder:New","folder:Work","app:x","folder:Other"]
        original.freeSlots=["folder:New":1,"folder:Work":5,"app:x":8,"folder:Other":12]
        for invalid in ["","  ","other","\u{0000}x","a\nb",String(repeating:"x",count:61)]{
            XCTAssertNil(LauncherLayoutEdit.renameFolder("Work",to:invalid,organizer:original))
        }
        XCTAssertNil(LauncherLayoutEdit.renameFolder("Missing",to:"New",organizer:original))
        let result=try XCTUnwrap(LauncherLayoutEdit.renameFolder("Work",to:"  New  ",organizer:original))
        XCTAssertEqual(result.folders,["a":"New","b":"New","hidden":"New","u":"Other"])
        XCTAssertEqual(result.rootOrder,["folder:New","app:x","folder:Other"])
        XCTAssertEqual(result.freeSlots,["folder:New":5,"app:x":8,"folder:Other":12])
        XCTAssertEqual(result.hidden,original.hidden);XCTAssertEqual(result.aliases,original.aliases)
        XCTAssertEqual(result.order,original.order);XCTAssertTrue(result.validForImport)
        let caseOnly=try XCTUnwrap(LauncherLayoutEdit.renameFolder("New",to:"new",organizer:result))
        XCTAssertEqual(caseOnly.freeSlots?["folder:new"],5)
        XCTAssertNil(caseOnly.freeSlots?["folder:New"])
        XCTAssertEqual(try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(result)),result)
    }

    func testMoveOutPreservesHiddenMembersAndSparseSlotsAndDissolvesLastFolder() throws{
        let apps=["a","b","h","x","y"].map{AppEntry(path:$0,name:$0,bundleID:$0)}
        var before=Organizer();before.folders=["a":"Work","b":"Work","h":"Work","y":"Next"]
        before.hidden=["h"];before.rootOrder=["app:x","folder:Work","folder:Next"];before.freeSlots=["app:x":2,"folder:Work":5,"folder:Next":8,"app:unavailable":6]
        func project(_ o:Organizer)->[LauncherItem]{
            LauncherProjectionCache.project(apps:apps,organizer:o,query:"",folder:nil,showHidden:false,searchHidden:false,
                ordering:.custom,folderPlacement:.mixed)
        }
        func extract(_ o:Organizer,_ id:String)throws->Organizer{
            let items=project(o)
            return try XCTUnwrap(LauncherLayoutEdit.moveOut("app:"+id,folder:"Work",organizer:o,mixedItems:items,sparseItems:items))
        }
        let first=try extract(before,"a")
        XCTAssertEqual(first.folders,["b":"Work","h":"Work","y":"Next"])
        XCTAssertEqual(first.rootOrder,["app:x","folder:Work","app:a","folder:Next"])
        XCTAssertEqual(first.freeSlots,["app:x":2,"folder:Work":5,"app:a":7,"folder:Next":8,"app:unavailable":6])
        let last=try extract(first,"b")
        // The only remaining member is hidden; dissolve membership without
        // revealing it. Its inherited sparse slot is restored upon unhide.
        XCTAssertEqual(last.folders,["y":"Next"])
        XCTAssertEqual(last.hidden,["h"])
        XCTAssertFalse(last.folders.values.contains("Work"))
        XCTAssertNil(last.freeSlots?["folder:Work"]);XCTAssertEqual(last.freeSlots?["app:h"],5)
        XCTAssertEqual(last.freeSlots?["app:a"],7);XCTAssertEqual(last.freeSlots?["app:b"],9)
        XCTAssertEqual(last.freeSlots?["folder:Next"],8);XCTAssertEqual(last.freeSlots?["app:unavailable"],6)
        XCTAssertFalse(project(last).contains(where:{$0.id=="app:h"}))
        var reveal=last;reveal.hidden=[]
        XCTAssertEqual(LauncherFreeGrid.snapshot(items:project(reveal),saved:reveal.freeSlots ?? [:])?["app:h"],5)
        XCTAssertTrue(last.validForImport);XCTAssertEqual(try JSONDecoder().decode(Organizer.self,from:JSONEncoder().encode(last)),last)
    }

    func testMoveOutDenseKeepsOriginalFolderOrderAndRejectsWrongSource() throws{
        let a=AppEntry(path:"a",name:"A",bundleID:"a"),b=AppEntry(path:"b",name:"B",bundleID:"b")
        var original=Organizer();original.folders=["a":"Work"];original.rootOrder=["folder:Work","app:b"]
        let items=LauncherProjectionCache.project(apps:[a,b],organizer:original,query:"",folder:nil,showHidden:false,
            searchHidden:false,ordering:.custom,folderPlacement:.mixed)
        XCTAssertNil(LauncherLayoutEdit.moveOut("app:b",folder:"Work",organizer:original,mixedItems:items))
        let result=try XCTUnwrap(LauncherLayoutEdit.moveOut("app:a",folder:"Work",organizer:original,mixedItems:items))
        XCTAssertEqual(result.rootOrder,["app:a","app:b"]);XCTAssertTrue(result.folders.isEmpty);XCTAssertNil(result.freeSlots)
    }

    func testSparseReconciliationRejectsNoOpCrossKindAndInvalidSlots(){
        let a=AppEntry(path:"a",name:"A",bundleID:"a"),b=AppEntry(path:"b",name:"B",bundleID:"b")
        var org=Organizer();org.folders=["b":"Work"];org.freeSlots=["app:a":2,"folder:Work":8]
        let displayed=LauncherProjectionCache.project(apps:[a,b],organizer:org,query:"",folder:nil,showHidden:false,
            searchHidden:false,ordering:.custom,folderPlacement:.foldersFirst)
        XCTAssertNil(LauncherLayoutEdit.drop(source:"app:a",target:"folder:Work",zone:.before,items:displayed,
            organizer:org,inFolder:false,folderPlacement:.foldersFirst,newFolderName:"New"))
        XCTAssertNil(LauncherLayoutEdit.drop(source:"app:a",target:"app:a",zone:.before,items:displayed,
            organizer:org,inFolder:false,folderPlacement:.foldersFirst,newFolderName:"New"))
        XCTAssertNil(LauncherFreeGrid.preservingInactive(active:["app:bad":2400],saved:[:]))
        XCTAssertNil(LauncherFreeGrid.preservingInactive(active:["app:a":2,"app:b":2],saved:[:]))
        XCTAssertEqual(LauncherFreeGrid.preservingInactive(active:["app:a":2],saved:["app:collision":2,"app:negative":-1,
            "app:valid":9,"app:z":9,"app:oversize":2401]),["app:a":2,"app:valid":9])
    }

}
