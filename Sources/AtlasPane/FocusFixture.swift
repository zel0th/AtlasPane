#if ATLAS_FOCUS_QA
import AppKit
import ApplicationServices
import Darwin

// Only compiled in the disposable hosted QA build. Never register shortcuts,
// request AX permission, enumerate other applications, or operate owner windows.
@MainActor enum FocusFixture {
    static let titleA="AtlasPane QA Window A",titleB="AtlasPane QA Window B"
    static func runIfRequested(_ args:[String])->Bool {
        guard ProcessInfo.processInfo.environment["ATLAS_FOCUS_QA"]=="1" else{return false}
        let app=NSApplication.shared
        if args.contains("--qa-focus-target"){
            let delegate=FocusTarget()
            app.delegate=delegate;withExtendedLifetime(delegate){app.run()}
            return true
        }
        guard let out=args.firstIndex(of:"--qa-focus-output"),args.indices.contains(out+1),
              let target=args.firstIndex(of:"--qa-focus-executable"),args.indices.contains(target+1) else{exit(2)}
        let executable=URL(fileURLWithPath:args[target+1]).standardizedFileURL
        let bundle=executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.lastPathComponent=="AtlasPaneFocusTarget.app",Bundle(url:bundle)?.bundleIdentifier=="com.zel0th.AtlasPane.QAFocusTarget",
              executable.lastPathComponent=="AtlasPane" else{exit(2)}
        let delegate=FocusDriver(output:URL(fileURLWithPath:args[out+1]),targetExecutable:executable)
        app.delegate=delegate;withExtendedLifetime(delegate){app.run()}
        return true
    }
}
@MainActor private final class FocusTarget:NSObject,NSApplicationDelegate {
    private var windows:[NSWindow]=[]
    func applicationDidFinishLaunching(_ notification:Notification){
        NSApp.setActivationPolicy(.regular)
        let a=NSWindow(contentRect:NSRect(x:100,y:180,width:320,height:220),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        let b=NSWindow(contentRect:NSRect(x:450,y:220,width:320,height:220),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
        a.title=FocusFixture.titleA;b.title=FocusFixture.titleB
        a.isReleasedWhenClosed=false;b.isReleasedWhenClosed=false
        windows=[a,b]
        b.orderFront(nil);NSApp.activate(ignoringOtherApps:true);a.makeKeyAndOrderFront(nil)
        // The helper always exits even if the driver is unexpectedly killed.
        DispatchQueue.main.asyncAfter(deadline:.now()+35){NSApp.terminate(nil)}
    }
}
@MainActor private final class FocusDriver:NSObject,NSApplicationDelegate {
    let output:URL,targetExecutable:URL
    private let engine=WindowEngine(observeWorkspace:false)
    private var driverWindow:NSWindow?
    private var target:Process?
    private var targetApp:NSRunningApplication?
    private var targetAX:AXUIElement?
    private var a:AXUIElement?,b:AXUIElement?
    private var entryB:WindowEntry?
    private var report:[String:Any]=["scope":"engine_only_disposable_same_application","schema":1]
    private var finished=false
    init(output:URL,targetExecutable:URL){self.output=output;self.targetExecutable=targetExecutable;super.init()}

    func applicationDidFinishLaunching(_ notification:Notification){
        NSApp.setActivationPolicy(.regular)
        report["axTrusted"]=WindowEngine.trusted
        guard WindowEngine.trusted else{finish("inconclusive_ax_not_trusted");return}
        let panel=NSWindow(contentRect:NSRect(x:100,y:80,width:240,height:120),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        panel.title="AtlasPane QA Driver";panel.isReleasedWhenClosed=false;driverWindow=panel
        panel.orderFront(nil)
        let proc=Process()
        proc.executableURL=targetExecutable;proc.arguments=["--qa-focus-target"]
        proc.environment=["ATLAS_FOCUS_QA":"1","PATH":"/usr/bin:/bin","HOME":NSHomeDirectory(),"TMPDIR":NSTemporaryDirectory()]
        do {try proc.run()}catch{report["launchError"]=error.localizedDescription;finish("inconclusive_launch_failed");return}
        target=proc;report["fixturePID"]=Int(proc.processIdentifier)
        let ax=AXUIElementCreateApplication(proc.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,0.12);targetAX=ax
        wait(5,condition:{[weak self] in self?.discover() ?? false}){[weak self] ready in
            guard let self else{return}
            guard ready else{self.finish("inconclusive_target_setup");return}
            self.preflightDriver()
        }
        // Bounded overall watchdog independent of each poll.
        DispatchQueue.main.asyncAfter(deadline:.now()+28){[weak self] in self?.finish("inconclusive_watchdog")}
    }

    private func fixtureWindows()->[AXUIElement]{
        guard let ax=targetAX,let proc=target,proc.isRunning,
              let rows=AX.get(ax,kAXWindowsAttribute) as? [AXUIElement] else{return []}
        return rows.prefix(8).filter{w in
            var owner:pid_t=0
            return AXUIElementGetPid(w,&owner) == .success && owner==proc.processIdentifier && AX.string(w,kAXRoleAttribute)==kAXWindowRole
        }.map{w in AXUIElementSetMessagingTimeout(w,0.12);return w}
    }
    private func discover()->Bool{
        guard let proc=target,proc.isRunning,let app=NSRunningApplication(processIdentifier:proc.processIdentifier),
              app.bundleIdentifier=="com.zel0th.AtlasPane.QAFocusTarget" else{return false}
        let rows=fixtureWindows()
        let aa=rows.filter{AX.string($0,kAXTitleAttribute)==FocusFixture.titleA}
        let bb=rows.filter{AX.string($0,kAXTitleAttribute)==FocusFixture.titleB}
        guard aa.count==1,bb.count==1,!CFEqual(aa[0],bb[0]),let ax=targetAX,
              let focused=AX.element(ax,kAXFocusedWindowAttribute),CFEqual(focused,aa[0]),
              NSWorkspace.shared.frontmostApplication?.processIdentifier==proc.processIdentifier else{return false}
        a=aa[0];b=bb[0];targetApp=app
        entryB=WindowEntry(app:app,element:bb[0],appName:"AtlasPane QA Target",bundleID:app.bundleIdentifier ?? "",title:FocusFixture.titleB,frame:AX.frame(bb[0]))
        report["twoDistinctAXWindows"]=true;report["initialTargetAFront"]=true
        return true
    }
    private func focusIs(_ window:AXUIElement?)->Bool{
        guard let window,let ax=targetAX,let focused=AX.element(ax,kAXFocusedWindowAttribute) else{return false}
        return CFEqual(focused,window)
    }
    private func targetIsFront()->Bool{
        guard let target else{return false}
        return NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier
    }
    private func driverIsFront()->Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier
    }
    private func bringDriverFront(){
        NSApp.activate(ignoringOtherApps:true);driverWindow?.makeKeyAndOrderFront(nil)
    }
    private func preflightDriver(){
        bringDriverFront()
        wait(3,condition:{[weak self] in self?.driverIsFront() ?? false}){[weak self] ok in
            guard let self else{return}
            guard ok,self.focusIs(self.a),let entry=self.entryB else{self.finish("inconclusive_driver_not_front_or_initial_focus");return}
            self.report["driverFrontBeforeSelection"]=true
            self.report["selectedBConfirmedDifferentFromA"]=true
            let result=self.engine.activate(entry)
            self.report["activateBReturn"]=result
            self.wait(3,condition:{[weak self] in guard let self else{return false};return self.targetIsFront() && self.focusIs(self.b)}){[weak self] exact in
                guard let self else{return}
                self.report["targetBExactFocus"]=exact
                self.report["targetAInstead"]=self.targetIsFront() && self.focusIs(self.a)
                if !exact {
                    let wrong=self.targetIsFront() && self.focusIs(self.a)
                    self.finish(result && wrong ? "reproduced_wrong_window_success":"inconclusive_target_focus_unverified")
                    return
                }
                guard result else{self.finish("reproduced_false_failure");return}
                self.closeBForStaleTest(entry)
            }
        }
    }
    private func closeBForStaleTest(_ entry:WindowEntry){
        // Only fixture B, already confirmed separate from A. No other windows.
        guard let b,let a,let app=targetApp,app.processIdentifier==target?.processIdentifier,
              !CFEqual(a,b),focusIs(b),targetIsFront(),engine.close(entry) else{finish("inconclusive_close_fixture_B");return}
        wait(3,condition:{[weak self] in
            guard let self,let a=self.a,let b=self.b else{return false}
            let rows=self.fixtureWindows()
            return rows.contains{CFEqual($0,a)} && !rows.contains{CFEqual($0,b)} && self.focusIs(a)
        }){[weak self] closed in
            guard let self else{return}
            self.report["BClosedAndAStillLive"]=closed
            guard closed else{self.finish("inconclusive_stale_precondition");return}
            self.bringDriverFront()
            self.wait(3,condition:{[weak self] in self?.driverIsFront() ?? false}){[weak self] front in
                guard let self else{return}
                guard front else{self.finish("inconclusive_driver_not_front_for_stale");return}
                let result=self.engine.activate(entry)
                self.report["activateStaleBReturn"]=result
                // Give activation request a bounded interval to settle.
                DispatchQueue.main.asyncAfter(deadline:.now()+1){
                    guard !self.finished else{return}
                    let wrong=self.targetIsFront() && self.focusIs(self.a)
                    self.report["staleSelectedAInstead"]=wrong
                    self.report["driverStillFront"]=self.driverIsFront()
                    if result && wrong{self.finish("reproduced_stale_window_false_success")}
                    else if result{self.finish("inconclusive_stale_return_true_unverified")}
                    else if wrong{self.finish("stale_refused_but_changed_foreground")}
                    else if self.driverIsFront(){self.finish("pass_target_focus_and_stale_refusal")}
                    else{self.finish("inconclusive_stale_foreground_unverified")}
                }
            }
        }
    }
    private func wait(_ seconds:Double,condition:@escaping()->Bool,completion:@escaping(Bool)->Void){
        let deadline=ProcessInfo.processInfo.systemUptime+seconds
        func poll(){
            guard !finished else{return}
            if condition(){completion(true);return}
            if ProcessInfo.processInfo.systemUptime>=deadline{completion(false);return}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.08){poll()}
        }
        poll()
    }
    private func finish(_ outcome:String){
        guard !finished else{return};finished=true
        report["outcome"]=outcome
        report["note"]="Direct WindowEngine.activate; not global shortcut, actual panel interaction, or performance validation."
        if let target,target.isRunning{target.terminate()}
        do {
            try FileManager.default.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
            let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
            try data.write(to:output,options:.atomic)
            print("AtlasPane focus fixture: \(outcome)")
        }catch{fputs("Focus fixture report failed\n",stderr);exit(2)}
        exit(0)
    }
}
#endif
