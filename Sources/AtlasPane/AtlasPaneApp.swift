import AppKit
import SwiftUI
import Carbon
import Darwin
import AtlasPaneCore

private final class WorkspacePanel:NSPanel {
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{true}
}
@MainActor final class AtlasController:NSObject,NSApplicationDelegate,NSWindowDelegate{
    private var status:NSStatusItem?
    private var panel:WorkspacePanel?
    private var keys:HotKeys?
    private var local:Any?
    private var globalFlags:Any?
    private var heldSwitch=false
    private var commitPending=false
    private var isShowing=false
    private let fixture:Bool
    private let qaPath:String?
    private let profileCase:String?
    private let profileStart:TimeInterval
    private lazy var model=AtlasModel(fixture:fixture)
    init(fixture:Bool,qaPath:String?,profileCase:String?=nil,profileStart:TimeInterval=0){
        self.fixture=fixture;self.qaPath=qaPath;self.profileCase=profileCase;self.profileStart=profileStart;super.init()
    }

    func applicationDidFinishLaunching(_ notification:Notification){
        if fixture{
            NSApp.setActivationPolicy(.regular)
            guard let qaPath else{NSApp.terminate(nil);return}
            let folder=URL(fileURLWithPath:qaPath,isDirectory:true)
            if let profileCase { runProfileFixture(to:folder,variation:profileCase) }
            else { show(.windows); renderFixture(to:folder) }
            return
        }
        NSApp.setActivationPolicy(.accessory)
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status?.button?.image=NSImage(systemSymbolName:"rectangle.on.rectangle.angled",accessibilityDescription:"AtlasPane") ?? NSImage(systemSymbolName:"rectangle.on.rectangle",accessibilityDescription:"AtlasPane")
        if status?.button?.image == nil{status?.button?.title="AP"}
        status?.button?.toolTip="AtlasPane"
        let menu=NSMenu()
        add(menu,L("Windows","Окна"),#selector(windows))
        add(menu,L("Arrange windows","Расположить окна"),#selector(layout))
        add(menu,L("App launcher","Лаунчер приложений"),#selector(launcher))
        menu.addItem(.separator())
        add(menu,L("Settings…","Настройки…"),#selector(settings))
        menu.addItem(.separator())
        add(menu,L("Quit AtlasPane","Выйти из AtlasPane"),#selector(quit))
        status?.menu=menu
        model.settingsChanged={[weak self] in self?.registerKeys()}
        model.dismiss={[weak self] in self?.hide()}
        model.dismissAfterActivation={[weak self] in self?.hide(restorePrevious:false)}
        model.windowReady={[weak self] in
            guard let self,self.commitPending else{return}
            self.commitPending=false;self.model.focusSelection()
        }
        registerKeys()
        // Keep launch quiet. One explicit first-run panel; no automatic permission prompt.
        if !UserDefaults.standard.bool(forKey:"didShowFirstRun"){
            UserDefaults.standard.set(true,forKey:"didShowFirstRun");show(.settings)
        }
    }
    private func add(_ menu:NSMenu,_ title:String,_ selector:Selector){
        let item=NSMenuItem(title:title,action:selector,keyEquivalent:"");item.target=self;menu.addItem(item)
    }
    private func registerKeys(){
        keys?.stop();keys=nil;model.shortcutConflicts=0
        guard model.keysEnabled,!fixture else{return}
        let h=HotKeys{[weak self] command in
            Task{@MainActor [weak self] in self?.handle(command)}
        }
        model.shortcutConflicts=h.start(alternative:model.alternateKeys);keys=h
    }
    private func handle(_ command:Command){
        guard model.keysEnabled,!fixture else{return}
        switch command{
        case .windows,.windowsBack:
            let reverse=command == .windowsBack
            if isShowing && model.page == .windows{model.cycle(reverse ? -1:1)}
            else{heldSwitch=model.holdToSwitch;show(.windows,hotkey:true,reverse:reverse);if heldSwitch && !NSEvent.modifierFlags.contains(.option){commitOnRelease()}}
        case .launcher:if isShowing && model.page == .launcher{hide()}else{show(.launcher)}
        case .layout:if isShowing && model.page == .layout{hide()}else{show(.layout)}
        default:
            if let p=command.placement{model.move(p,fromHotkey:true)}
        }
    }
    @objc private func windows(){show(.windows)}
    @objc private func layout(){show(.layout)}
    @objc private func launcher(){show(.launcher)}
    @objc private func settings(){show(.settings)}
    @objc private func quit(){NSApp.terminate(nil)}

    private func makePanel()->WorkspacePanel{
        let p=WorkspacePanel(contentRect:NSRect(x:0,y:0,width:980,height:640),
                             styleMask:[.titled,.closable,.resizable,.fullSizeContentView],
                             backing:.buffered,defer:false)
        p.title="AtlasPane";p.titleVisibility = .hidden;p.titlebarAppearsTransparent=true
        p.isReleasedWhenClosed=false;p.hidesOnDeactivate=false;p.isFloatingPanel=true
        p.level = .floating
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        p.minSize=NSSize(width:680,height:480)
        p.delegate=self
        p.contentViewController=NSHostingController(rootView:Dashboard(model:model))
        return p
    }
    private func show(_ page:Page,hotkey:Bool=false,reverse:Bool=false){
        if !hotkey{heldSwitch=false;commitPending=false}
        if panel==nil{panel=makePanel()}
        guard let panel else{return}
        let display=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main ?? NSScreen.screens.first
        if let visible=display?.visibleFrame{
            let width=min(980,visible.width-32),height=min(640,visible.height-32)
            panel.setFrame(NSRect(x:visible.midX-width/2,y:visible.midY-height/2,width:width,height:height),display:true)
        }
        model.show(page,hotkey:hotkey,reverse:reverse);isShowing=true
        NSApp.activate(ignoringOtherApps:true);panel.makeKeyAndOrderFront(nil)
        if !fixture{installPanelMonitors()}
    }
    private func installPanelMonitors(){
        removeMonitors()
        local=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.flagsChanged]){[weak self] event in
            MainActor.assumeIsolated {
                guard let self,self.isShowing else{return event}
                if event.type == .flagsChanged {
                    if self.heldSwitch && !event.modifierFlags.contains(.option){self.commitOnRelease()}
                    return event
                }
                switch Int(event.keyCode){
                case kVK_Escape:self.hide();return nil
                case kVK_Return,kVK_ANSI_KeypadEnter:
                    if self.model.page == .windows{self.model.focusSelection();return nil}
                    if self.model.page == .launcher,let app=self.model.appEntries.first,!self.model.query.isEmpty{self.model.open(app);return nil}
                case kVK_LeftArrow,kVK_UpArrow:
                    if self.model.page == .windows && self.model.query.isEmpty{self.model.cycle(-1);return nil}
                case kVK_RightArrow,kVK_DownArrow:
                    if self.model.page == .windows && self.model.query.isEmpty{self.model.cycle(1);return nil}
                case kVK_Tab:
                    if self.model.page == .windows && event.modifierFlags.contains(.option){self.model.cycle(event.modifierFlags.contains(.shift) ? -1:1);return nil}
                default:break
                }
                return event
            }
        }
        // Only while the switcher is visible; no always-on keyboard listener.
        globalFlags=NSEvent.addGlobalMonitorForEvents(matching:.flagsChanged){[weak self] event in
            MainActor.assumeIsolated {if let self,self.heldSwitch && !event.modifierFlags.contains(.option){self.commitOnRelease()}}
        }
    }
    private func commitOnRelease(){
        guard heldSwitch,isShowing,model.page == .windows else{return}
        heldSwitch=false
        if model.loadingWindows{commitPending=true}else{model.focusSelection()}
    }
    private func removeMonitors(){
        if let local{NSEvent.removeMonitor(local);self.local=nil}
        if let globalFlags{NSEvent.removeMonitor(globalFlags);self.globalFlags=nil}
    }
    private func hide(restorePrevious:Bool=true){
        guard isShowing else{return}
        isShowing=false;heldSwitch=false;commitPending=false;removeMonitors();model.closePanel()
        panel?.orderOut(nil)
        // If no focus request preceded dismissal, don't leave an accessory app
        // holding activation. Previous front app is not raised by the normal close.
        if restorePrevious,let previous=model.engine.lastFront,NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier,!previous.isTerminated{previous.activate(options:[])}
    }
    func windowWillClose(_ notification:Notification){hide()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool{show(.launcher);return true}
    func applicationWillTerminate(_ notification:Notification){keys?.stop();removeMonitors();model.capture.stop();model.drag.stop()}
    // This branch is enabled only by the isolated synthetic QA entry point.
    // No AX, CG window enumeration, global hotkeys or real screen captures.
    private func runProfileFixture(to folder:URL,variation:String){
        guard fixture else{exit(2)}
        let count=variation.hasPrefix("large") ? 96:4
        let previews=variation.hasSuffix("previews")
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}catch{exit(2)}
        func mark(_ phase:String){
            let ms=(ProcessInfo.processInfo.systemUptime-profileStart)*1000
            do{try Data("\(ms)\n".utf8).write(to:folder.appendingPathComponent(phase+".ms"),options:.atomic)}catch{exit(2)}
        }
        func display(){
            panel?.displayIfNeeded();panel?.contentView?.layoutSubtreeIfNeeded();panel?.contentView?.displayIfNeeded()
        }
        mark("startup")
        model.populateProfileFixture(count:count,previews:previews)
        show(.windows)
        display()
        guard model.selected != nil,model.filtered.count==count,model.thumbnails.count==(previews ? min(count,16):0) else{exit(4)}
        mark("visible")
        func exercise(_ index:Int){
            if index==20{
                hide(restorePrevious:false);model.clearProfileFixture()
                mark("closed")
                DispatchQueue.main.asyncAfter(deadline:.now()+2){
                    self.model.populateProfileFixture(count:count,previews:previews)
                    self.show(.windows);display()
                    guard self.model.selected != nil,self.model.filtered.count==count else{exit(4)}
                    mark("reopen")
                    DispatchQueue.main.asyncAfter(deadline:.now()+2){
                        self.hide(restorePrevious:false);self.model.clearProfileFixture()
                        mark("idle")
                        DispatchQueue.main.asyncAfter(deadline:.now()+65){mark("done");exit(0)}
                    }
                }
                return
            }
            switch index%5 {
            case 0:model.page = .windows;model.query="";model.cycle(1)
            case 1:model.query="Fixture 1";model.cycle(1)
            case 2:model.page = .layout
            case 3:model.page = .launcher;model.query=""
            default:model.page = .settings
            }
            display()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5){exercise(index+1)}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+2){mark("active");exercise(0)}
    }
    private func renderFixture(to folder:URL){
        guard let panel,let view=panel.contentView else{exit(2)}
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}catch{exit(2)}
        var ok=true
        let pages:[Page]=[.windows,.layout,.launcher,.settings]
        func render(_ index:Int){
            if index==pages.count{print(ok ? "Synthetic dashboard renders: PASS":"Synthetic dashboard renders: FAIL");exit(ok ? 0:3)}
            model.page=pages[index]
            DispatchQueue.main.asyncAfter(deadline:.now()+0.65){
                panel.displayIfNeeded();view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bounds=view.bounds
                if let rep=view.bitmapImageRepForCachingDisplay(in:bounds){
                    view.cacheDisplay(in:bounds,to:rep)
                    if let data=rep.representation(using:.png,properties:[:]),data.count>4096{
                        do{try data.write(to:folder.appendingPathComponent(pages[index].rawValue+".png"),options:.atomic)}catch{ok=false}
                    }else{ok=false}
                }else{ok=false}
                render(index+1)
            }
        }
        render(0)
    }
}
@main struct AtlasPaneMain {
    @MainActor static func main(){
        let args=CommandLine.arguments
        let fixture=ProcessInfo.processInfo.environment["ATLAS_QA_FIXTURE"]=="1"
        let output=args.firstIndex(of:"--qa-dir").flatMap{args.indices.contains($0+1) ? args[$0+1]:nil}
        if fixture && output==nil{exit(2)}
        let profile=args.firstIndex(of:"--qa-profile-case").flatMap{args.indices.contains($0+1) ? args[$0+1]:nil}
        if args.contains("--qa-profile-case") {
            guard fixture,let profile,["small-icons","small-previews","large-icons","large-previews"].contains(profile) else{exit(2)}
        }
        let start=ProcessInfo.processInfo.systemUptime
        let app=NSApplication.shared
        let delegate=AtlasController(fixture:fixture,qaPath:output,profileCase:profile,profileStart:start)
        app.delegate=delegate;withExtendedLifetime(delegate){app.run()}
    }
}
