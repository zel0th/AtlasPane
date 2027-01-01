#if ATLAS_MODE_QA || ATLAS_FOCUS_QA || ATLAS_SWITCH_QA
import AppKit
import Darwin
import SwiftUI
import AtlasPaneCore

// Test-only process counters. CPU time is user+system for this process,
// physical footprint is TASK_VM_INFO (not RSS), sampled maxima are lower
// bounds. The measurement includes the test harness and excludes WindowServer,
// GPU and target/helper processes. No counters or timers ship in release builds.
struct ModeResourceSample {
    let uptime:Double, cpu:Double, footprint:UInt64, resident:UInt64, lifetimePeak:UInt64
    static func read()->Self? {
        var usage=rusage()
        guard getrusage(RUSAGE_SELF,&usage)==0 else{return nil}
        var vm=task_vm_info_data_t()
        var count=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size)
        let capacity=Int(count)
        let result=withUnsafeMutablePointer(to:&vm){p in
            p.withMemoryRebound(to:integer_t.self,capacity:capacity){task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)}
        }
        guard result==KERN_SUCCESS,vm.phys_footprint>0,vm.resident_size>0 else{return nil}
        func seconds(_ t:timeval)->Double{Double(t.tv_sec)+Double(t.tv_usec)/1e6}
        return Self(uptime:ProcessInfo.processInfo.systemUptime,cpu:seconds(usage.ru_utime)+seconds(usage.ru_stime),footprint:vm.phys_footprint,resident:vm.resident_size,lifetimePeak:UInt64(max(0,vm.ledger_phys_footprint_peak)))
    }
    static func interval(_ samples:[Self])->[String:Any]?{
        guard samples.count>=2,let first=samples.first,let last=samples.last,
              last.uptime>first.uptime,last.cpu>=first.cpu else{return nil}
        let elapsed=last.uptime-first.uptime,cpu=last.cpu-first.cpu
        return ["elapsed_s":elapsed,"cpu_seconds":cpu,"cpu_percent_one_core":cpu/elapsed*100,
                "footprint_start_bytes":first.footprint,"footprint_end_bytes":last.footprint,
                "footprint_sampled_peak_bytes":samples.map(\.footprint).max() ?? 0,
                "rss_sampled_peak_bytes":samples.map(\.resident).max() ?? 0,
                "lifetime_physical_peak_bytes":last.lifetimePeak,"samples":samples.count]
    }
}
#endif

#if ATLAS_MODE_QA
// Finite work with ordinary AppKit-backed views; no external input, no
// desktop/window enumeration, no user settings. Scene transitions use the
// same controller methods as production. Mode workloads are not frame-rate tests.
@MainActor final class ModePerfFixture {
    private let model:AtlasModel
    private let output:URL
    private let show:(Page)->Void
    private let hide:()->Void
    private let panel:()->NSWindow?
    private let retainClosedPanel:(Bool)->Void
    private let launcherState:()->[String:Any]
    private let seedWindows:[WindowEntry]
    private let entries:[AppEntry]
    private let names=["idle_before","switcher_thumbnails","switcher_icons","switcher_titles",
                       "layout_panel","snap_settings","launcher_wallpaper","launcher_glass",
                       "launcher_sort_search","launcher_folder_scroll","launcher_hidden",
                       "launcher_windowed_free","settings_sections","close_cycle_1","close_cycle_2","close_cycle_3","idle_retained_after",
                       "close_release_cycle_1","close_release_cycle_2","close_release_cycle_3","idle_after"]
    private var records:[String:[String:Any]]=[:]
    private var finished=false
    private var samples:[ModeResourceSample]=[]
    private var didWork=0
    private var scrollMoved=false
    private var checks:[String:Any]=[:]
    private var failureState:[String:Any]=[:]
    private let folder="Fixture Folder"
    init(model:AtlasModel,output:URL,show:@escaping(Page)->Void,hide:@escaping()->Void,panel:@escaping()->NSWindow?,retainClosedPanel:@escaping(Bool)->Void,launcherState:@escaping()->[String:Any]){
        self.model=model;self.output=output;self.show=show;self.hide=hide;self.panel=panel;self.retainClosedPanel=retainClosedPanel;self.launcherState=launcherState
        seedWindows=model.windows
        entries=(0..<128).map{AppEntry(path:"fixture:mode-\($0)",name:String(format:"QA item %03d",$0),bundleID:String(format:"demo.atlas.mode.%03d",$0))}
    }
    func start(){
        let env=ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true",env["RUNNER_ENVIRONMENT"]=="github-hosted",
              env["ATLAS_MODE_QA"]=="1",env["ATLAS_QA_FIXTURE"]=="1",
              Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QAMode",
              model.fixture else{exit(2)}
        model.qaModeCleanup=true
        model.apps=entries
        var org=Organizer()
        org.folders=Dictionary(uniqueKeysWithValues:entries.prefix(60).map{($0.id,folder)})
        org.hidden=Set(entries.suffix(12).map(\.id));model.organizer=org
        model.launcherOnCursorScreen=false;model.launcherPaged=false
        model.launcherResumePolicy = .remember
        // No screenshots are saved, no owned/native input is injected.
        next(0)
    }
    private func fail(_ reason:String){failureState=launcherState();failureState["reason"]=reason;failureState["modeChecks"]=checks;finish("failed_"+reason)}
    private func finish(_ outcome:String){
        guard !finished else{return};finished=true;hide()
        let report:[String:Any]=["schema":1,"outcome":outcome,
            "scope":"native_hosted_controller_panel_synthetic_windows_and_catalog_process_only",
            "limitations":["fixture excludes live application discovery and real window capture/placement","scroll uses native clip movement, not wheel event or FPS","CPU includes harness; GPU and WindowServer excluded",
                           "physical peak sampled per phase; lifetime peak is cumulative; repeat cycles are not leak proof","retained vs released panel cycles run in fixed order in one process; allocation reuse may affect comparison"],
            "appCount":entries.count,"windowCount":seedWindows.count,"modes":records,"failureState":failureState,
            "distinctSyntheticBundlePaths":model.icons.qaModeDistinctFiles.count,
            "iconCacheHits":model.icons.qaModeIconHits,"iconCacheMisses":model.icons.qaModeIconMisses,
            "launcherIconCompleted":model.icons.qaModeLauncherIconCompleted]
        do{try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
            let data=try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted])
            try data.write(to:output.appendingPathComponent("report.json"),options:.atomic)
            print(String(decoding:data,as:UTF8.self))
        }catch{exit(3)}
        exit(outcome=="measured_all_modes" ? 0:3)
    }
    private func sample()->Bool{
        guard let value=ModeResourceSample.read() else{return false}
        samples.append(value);return true
    }
    private func seedSwitcher(){
        model.windows=seedWindows;model.selected=seedWindows.first?.id
    }
    private func openLauncher(backdrop:LauncherBackdrop,fullscreen:Bool=true){
        model.query="";model.selectedFolder=nil;model.launcherFreePlacement=false;model.launcherFullscreen=fullscreen
        model.launcherOrdering = .custom;model.launcherFolderPlacement = .mixed;model.launcherBackdrop=backdrop
        show(.launcher)
    }
    private func begin(_ name:String)->Bool{
        switch name{
        case "idle_before","idle_retained_after","idle_after": hide();model.qaReleaseModeContent()
        case "switcher_thumbnails","switcher_icons","switcher_titles":
            seedSwitcher()
            model.switcherStyle=name=="switcher_thumbnails" ? .thumbnails : name=="switcher_icons" ? .icons:.titles
            model.holdToSwitch=false;show(.windows)
            // Mode fixture source data is prepared, never a real screen capture.
            if name=="switcher_thumbnails"{model.qaModeInstallThumbnails()}
        case "layout_panel":seedSwitcher();show(.layout)
        case "snap_settings":model.preferenceSection = .snapping;show(.settings)
        case "launcher_wallpaper","launcher_sort_search","launcher_folder_scroll","launcher_hidden":
            openLauncher(backdrop:.wallpaper)
            if name=="launcher_folder_scroll"{model.selectedFolder=folder;model.resetLauncherPosition()}
            if name=="launcher_hidden"{model.setHiddenLauncher(true)}
        case "launcher_glass":openLauncher(backdrop:.glass)
        case "launcher_windowed_free":
            openLauncher(backdrop:.glass,fullscreen:false);model.launcherFreePlacement=true
        case "settings_sections":model.preferenceSection = .general;show(.settings)
        case "close_cycle_1","close_cycle_2","close_cycle_3","close_release_cycle_1","close_release_cycle_2","close_release_cycle_3":
            // Open and close through the real controller once per cycle.
            openLauncher(backdrop:.wallpaper)
        default:return false
        }
        return true
    }
    private func scrollView(_ view:NSView)->NSScrollView?{
        if let s=view as? NSScrollView{return s}
        for c in view.subviews{if let s=scrollView(c){return s}}
        return nil
    }
    private func scroll(_ view:NSView){
        guard let s=scrollView(view) else{return}
        let clip=s.contentView, before=clip.bounds.origin
        let low=clip.documentRect.minY, high=max(low,clip.documentRect.maxY-clip.bounds.height)
        let y=before.y+240<=high ? before.y+240:max(low,before.y-240)
        clip.scroll(to:CGPoint(x:before.x,y:y));s.reflectScrolledClipView(clip)
        if abs(clip.bounds.origin.y-before.y)>1{scrollMoved=true}
    }
    private func tick(_ name:String,_ n:Int){
        if name.hasPrefix("switcher_"){
            model.cycle(n.isMultiple(of:2) ? 1:-1)
            if n==2{model.query="a"};if n==4{model.query=""}
        }else if name=="layout_panel"{
            model.gap=Double(n*3);model.customW=0.5+Double(n)*0.02
        }else if name=="snap_settings"{
            // Fixture deliberately does not install the global pointer monitor.
            model.dragEnabled=n.isMultiple(of:2);model.gap=Double(n*2)
        }else if name=="launcher_sort_search"{
            switch n%5 {case 0:model.launcherOrdering = .alphabetical
            case 1:model.query="QA item 01"
            case 2:model.query=""
            case 3:model.launcherOrdering = .usage
            default:model.launcherOrdering = .custom}
        }else if name=="settings_sections"{
            let all=PreferenceSection.allCases;model.preferenceSection=all[n%all.count]
        }else if name.hasPrefix("close_"),n==3{
            hide()
        }
        if let w=panel(),w.isVisible,let view=w.contentView{
            view.layoutSubtreeIfNeeded()
            if ["launcher_wallpaper","launcher_glass","launcher_folder_scroll","launcher_windowed_free"].contains(name){scroll(view)}
            view.displayIfNeeded()
        }
        didWork+=1
    }
    private func next(_ i:Int){
        guard !finished else{return}
        if i==names.count{
            guard model.icons.qaModeDistinctFiles.count>10,model.icons.qaModeLauncherIconCompleted>10 else{fail("distinct_icon_paths_or_completed_async_icons");return}
            finish("measured_all_modes");return
        }
        let name=names[i]
        hide();samples=[];didWork=0;scrollMoved=false;checks=[:]
        let retain=name.hasPrefix("close_cycle_") || name=="idle_retained_after"
        retainClosedPanel(retain)
        let iconsBefore=(model.icons.qaModeIconHits,model.icons.qaModeIconMisses)
        guard sample() else{fail("begin_"+name);return}
        let openStarted=ProcessInfo.processInfo.systemUptime
        guard begin(name) else{fail("begin_"+name);return}
        checks["open_call_ms"]=(ProcessInfo.processInfo.systemUptime-openStarted)*1000
        // The actual visible/key state must settle before the workload;
        // the interval includes this cold opening time. Eight steps yield
        // to AppKit, with no periodic production profiling.
        func step(_ n:Int){
            guard !self.finished else{return}
            if n==0 {
                let visible=self.panel()?.isVisible==true
                let expected = !name.hasPrefix("idle_")
                guard visible==expected else{self.fail("panel_visibility_"+name);return}
                if expected && (name.hasPrefix("launcher_") || name.hasPrefix("close_")) && self.model.launcherIsFullscreen{
                    guard self.launcherState()["scopeActive"] as? Bool == true,
                          self.panel()?.isKeyWindow==true else{self.fail("launcher_scope_"+name);return}
                }
                self.checks["visible_panel_at_start"]=visible
                if expected && (name.hasPrefix("launcher_") || name.hasPrefix("close_")) && self.model.launcherIsFullscreen{
                    self.checks["fullscreen_scope_verified"]=true
                }
            }
            self.tick(name,n)
            guard self.sample() else{self.fail("sample_"+name);return}
            if n<7 {DispatchQueue.main.asyncAfter(deadline:.now()+0.45){step(n+1)};return}
            let closed=name.hasPrefix("idle_") || name.hasPrefix("close_")
            let visible=self.panel()?.isVisible==true
            guard visible != closed, self.didWork==8,
                  let metrics=ModeResourceSample.interval(self.samples) else{self.fail("final_"+name);return}
            self.checks["steps"]=self.didWork
            self.checks["icon_cache_hits"]=self.model.icons.qaModeIconHits-iconsBefore.0
            self.checks["icon_cache_misses"]=self.model.icons.qaModeIconMisses-iconsBefore.1
            self.checks["visible_panel_at_end"]=visible
            self.checks["scroll_clip_moved"]=self.scrollMoved
            // Wallpaper and glass mode measurements reach the actual visible content.
            if name=="launcher_wallpaper"{self.checks["wallpaper_present"]=self.model.wallpaper != nil}
            if name=="launcher_glass"{self.checks["wallpaper_absent"]=self.model.wallpaper == nil}
            if name=="launcher_hidden"{self.checks["hidden_only"]=self.model.showHidden && self.model.launchItems.allSatisfy{item in item.app.map{self.model.organizer.hidden.contains($0.id)} ?? false}}
            if name=="launcher_folder_scroll"{self.checks["folder_items"]=self.model.launchItems.count}
            if closed{
                self.checks["launcher_pending_after_close"]=self.model.icons.qaModeLauncherPendingCount
                guard self.model.icons.qaModeLauncherPendingCount==0 else{self.fail("launcher_async_pending_"+name);return}
                self.checks["content_released"]=self.model.windows.isEmpty && self.model.thumbnails.isEmpty && self.model.wallpaper==nil
                self.checks["controller_released_panel"]=self.panel()==nil
                if name.hasPrefix("close_release_cycle_"),self.panel() != nil{self.fail("panel_retained_"+name);return}
                if name.hasPrefix("close_cycle_"),self.panel()==nil{self.fail("missing_retained_control_"+name);return}
            }
            if name=="switcher_thumbnails"{self.checks["fixture_thumbnail_count"]=self.model.thumbnails.count}
            if ["launcher_wallpaper","launcher_glass","launcher_folder_scroll"].contains(name),!self.scrollMoved{
                self.fail("programmatic_scroll_"+name);return
            }
            if name=="launcher_wallpaper",self.checks["wallpaper_present"] as? Bool != true{self.fail("wallpaper");return}
            if name=="launcher_glass",self.checks["wallpaper_absent"] as? Bool != true{self.fail("glass");return}
            if name=="launcher_hidden",self.checks["hidden_only"] as? Bool != true{self.fail("hidden");return}
            if closed,self.checks["content_released"] as? Bool != true{self.fail("cleanup_"+name);return}
            if name=="switcher_thumbnails",self.model.thumbnails.isEmpty{self.fail("thumbnail_fixture");return}
            var record=metrics;record["checks"]=self.checks
            self.records[name]=record
            self.next(i+1)
        }
        // Do not assume SwiftUI has opened a cold full-screen panel after a
        // fixed sleep. Observe the controller's native state, with a finite
        // start deadline after begin() returned; no hidden retries or new opens.
        let readyDeadline=ProcessInfo.processInfo.systemUptime+3
        func awaitReady(){
            guard !self.finished else{return}
            let idle=name.hasPrefix("idle_")
            let fullscreen=(name.hasPrefix("launcher_") || name.hasPrefix("close_")) && self.model.launcherIsFullscreen
            let visible=self.panel()?.isVisible==true
            let scopeReady = !fullscreen || (self.launcherState()["scopeActive"] as? Bool == true)
            let ready=idle ? !visible : (visible && self.panel()?.isKeyWindow==true && scopeReady)
            if ready{
                self.checks["open_until_ready_ms"]=(ProcessInfo.processInfo.systemUptime-openStarted)*1000
                step(0);return
            }
            guard ProcessInfo.processInfo.systemUptime<readyDeadline else{self.fail("native_ready_"+name);return}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.1){awaitReady()}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15){awaitReady()}
    }
}
#endif
