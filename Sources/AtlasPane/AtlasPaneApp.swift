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
    private var surface:Page?
    private var display:NSScreen?
    private var keys:HotKeys?
    private var local:Any?
    private var globalFlags:Any?
    private var heldSwitch=false
    private var commitPending=false
    private var isShowing=false
    private let fixture:Bool
    private let qaPath:String?
    private lazy var model=AtlasModel(fixture:fixture)
    init(fixture:Bool,qaPath:String?){self.fixture=fixture;self.qaPath=qaPath;super.init()}

    func applicationDidFinishLaunching(_ notification:Notification){
        if fixture{
            NSApp.setActivationPolicy(.regular)
            guard let qaPath else{NSApp.terminate(nil);return}
            model.navigate={[weak self] page in self?.show(page)}
            guard verifyFixtureMenu() else{exit(4)}
            show(.windows)
            renderFixture(to:URL(fileURLWithPath:qaPath,isDirectory:true))
            return
        }
        NSApp.setActivationPolicy(.accessory)
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status?.button?.image=NSImage(systemSymbolName:"rectangle.on.rectangle.angled",accessibilityDescription:"AtlasPane") ?? NSImage(systemSymbolName:"rectangle.on.rectangle",accessibilityDescription:"AtlasPane")
        if status?.button?.image == nil{status?.button?.title="AP"}
        status?.button?.toolTip="AtlasPane"
        status?.menu=makeStatusMenu()
        model.navigate={[weak self] page in self?.show(page)}
        model.settingsChanged={[weak self] in self?.registerKeys()}
        model.dismiss={[weak self] in self?.hide()}
        model.dismissAfterActivation={[weak self] in self?.hide(restorePrevious:false)}
        model.windowReady={[weak self] in
            guard let self else{return}
            if self.isShowing && self.model.page == .windows {self.resizePanel()}
            if self.commitPending {self.commitPending=false;self.model.focusSelection()}
        }
        registerKeys()
        // Keep launch quiet. One explicit first-run panel; no automatic permission prompt.
        if !UserDefaults.standard.bool(forKey:"didShowFirstRun"){
            UserDefaults.standard.set(true,forKey:"didShowFirstRun");show(.settings)
        }
    }
    private func makeStatusMenu()->NSMenu{
        let menu=NSMenu()
        let groups:[[Placement]]=[
            [.left,.right,.top,.bottom],
            [.upperLeft,.upperRight,.lowerLeft,.lowerRight],
            [.maximize,.center,.restore],
            [.leftThird,.middleThird,.rightThird,.leftTwoThirds,.rightTwoThirds],
            [.nextDisplay,.previousDisplay]]
        for (index,group) in groups.enumerated(){
            if index>0{menu.addItem(.separator())}
            for p in group{
                let item=NSMenuItem(title:p.text,action:#selector(placeFromMenu(_:)),keyEquivalent:"")
                item.target=self;item.representedObject=p.rawValue
                item.image=placementIcon(p)
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        add(menu,L("Save current layout…","Сохранить текущую раскладку…"),#selector(layout))
        add(menu,L("Settings…","Настройки…"),#selector(settings))
        menu.addItem(.separator())
        add(menu,L("Quit AtlasPane","Выйти из AtlasPane"),#selector(quit))
        return menu
    }
    private func placementIcon(_ placement:Placement)->NSImage?{
        if let fraction=placement.fraction{
            let glyph=NSImage(size:NSSize(width:19,height:14),flipped:true){rect in
                let bounds=rect.insetBy(dx:0.7,dy:0.7)
                NSColor.black.setStroke()
                let outline=NSBezierPath(roundedRect:bounds,xRadius:2,yRadius:2);outline.lineWidth=1;outline.stroke()
                let area=NSRect(x:bounds.minX+fraction.x*bounds.width,y:bounds.minY+fraction.y*bounds.height,
                                width:fraction.width*bounds.width,height:fraction.height*bounds.height).insetBy(dx:1.5,dy:1.5)
                NSColor.black.setFill()
                if area.width>0 && area.height>0{NSBezierPath(roundedRect:area,xRadius:1,yRadius:1).fill()}
                return true
            }
            glyph.isTemplate=true
            return glyph
        }
        return NSImage(systemSymbolName:placement.menuSymbol,accessibilityDescription:nil) ?? NSImage(systemSymbolName:"rectangle",accessibilityDescription:nil)
    }
    private func verifyFixtureMenu()->Bool{
        let items=makeStatusMenu().items.filter{!$0.isSeparatorItem}
        let placements=items.compactMap{$0.representedObject as? String}
        let actions=items.filter{$0.representedObject == nil}.map(\.title)
        let valid=placements.count == Placement.allCases.count && Set(placements)==Set(Placement.allCases.map(\.rawValue))
            && actions == [L("Save current layout…","Сохранить текущую раскладку…"),L("Settings…","Настройки…"),L("Quit AtlasPane","Выйти из AtlasPane")]
            && items.filter{$0.representedObject != nil}.allSatisfy{$0.image != nil}
        print(valid ? "Native status menu content: PASS":"Native status menu content: FAIL")
        return valid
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
        model.shortcutConflicts=h.start(alternative:model.alternateKeys,launcherF4:model.launcherF4);keys=h
    }
    private func handle(_ command:Command){
        guard model.keysEnabled,!fixture else{return}
        switch command{
        case .windows,.windowsBack:
            let reverse=command == .windowsBack
            if isShowing && model.page == .windows{model.cycle(reverse ? -1:1)}
            else{heldSwitch=model.holdToSwitch;show(.windows,hotkey:true,reverse:reverse);if heldSwitch && !NSEvent.modifierFlags.contains(.option){commitOnRelease()}}
        case .launcher,.launcherF4:if isShowing && model.page == .launcher{hide()}else{show(.launcher)}
        case .layout:if isShowing && model.page == .settings && model.preferenceSection == .layouts{hide()}else{show(.layout)}
        default:
            if let p=command.placement{model.move(p,fromHotkey:true)}
        }
    }
    @objc private func placeFromMenu(_ sender:NSMenuItem){
        guard let raw=sender.representedObject as? String,let placement=Placement(rawValue:raw) else{return}
        model.move(placement,fromHotkey:true)
    }
    @objc private func windows(){show(.windows)}
    @objc private func layout(){show(.layout)}
    @objc private func launcher(){show(.launcher)}
    @objc private func settings(){show(.settings)}
    @objc private func quit(){NSApp.terminate(nil)}

    private func makePanel(_ page:Page)->WorkspacePanel{
        let transient=page == .windows || page == .launcher
        let p=WorkspacePanel(contentRect:NSRect(x:0,y:0,width:980,height:640),
                             styleMask:transient ? [.borderless]:[.titled,.closable,.resizable,.fullSizeContentView],
                             backing:.buffered,defer:false)
        p.title="AtlasPane";p.titleVisibility = .hidden;p.titlebarAppearsTransparent=true
        p.isReleasedWhenClosed=false;p.hidesOnDeactivate=false;p.isFloatingPanel=true
        p.level = .floating
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        p.isOpaque = !transient;p.backgroundColor=transient ? .clear:.windowBackgroundColor
        p.hasShadow=true
        p.minSize=transient ? NSSize(width:1,height:1):NSSize(width:660,height:450)
        p.delegate=self
        let root:AnyView
        switch page {
        case .windows:root=AnyView(WindowSwitchSurface(model:model))
        case .launcher:root=AnyView(AppLaunchSurface(model:model))
        case .settings:root=AnyView(PreferencesSurface(model:model))
        case .layout:root=AnyView(PreferencesSurface(model:model))
        }
        p.contentViewController=NSHostingController(rootView:root)
        return p
    }
    private func resizePanel(){
        guard let panel,let display else{return}
        let visible=display.visibleFrame
        if model.page == .launcher && model.launcherFullscreen{
            panel.setFrame(visible,display:true);return
        }
        let size:NSSize
        if model.page == .windows {
            size=SwitcherGrid.panelSize(count:model.filtered.count,available:visible.size,style:model.switcherStyle,searchable:!model.holdToSwitch)
        } else if model.page == .launcher {
            size=NSSize(width:min(1100,visible.width-32),height:min(740,visible.height-32))
        } else {
            size=NSSize(width:min(980,visible.width-32),height:min(640,visible.height-32))
        }
        panel.setFrame(NSRect(x:visible.midX-size.width/2,y:visible.midY-size.height/2,width:size.width,height:size.height),display:true)
    }
    private func show(_ page:Page,hotkey:Bool=false,reverse:Bool=false){
        if page == .layout {
            model.preferenceSection = .layouts
            show(.settings,hotkey:hotkey,reverse:reverse);return
        }
        if !hotkey{heldSwitch=false;commitPending=false}
        if surface != page || panel==nil {
            panel?.orderOut(nil);panel?.delegate=nil
            panel=makePanel(page);surface=page
        }
        guard let panel else{return}
        let cursor=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)})
        display=(page == .launcher && !model.launcherOnCursorScreen ? NSScreen.screens.first:cursor) ?? NSScreen.main ?? NSScreen.screens.first
        model.show(page,hotkey:hotkey,reverse:reverse);isShowing=true
        if page == .settings && model.preferenceSection == .layouts {model.loadWindows()}
        if page == .launcher {model.loadWallpaper(url:display.flatMap{NSWorkspace.shared.desktopImageURL(for:$0)})}
        resizePanel()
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
                    if self.model.page == .launcher,let app=self.model.launchItems.compactMap({$0.app}).first,!self.model.query.isEmpty{self.model.open(app);return nil}
                case kVK_UpArrow:
                    if self.model.page == .windows{self.model.cycle(-1);return nil}
                case kVK_DownArrow:
                    if self.model.page == .windows{self.model.cycle(1);return nil}
                case kVK_LeftArrow:
                    if self.model.page == .windows && self.model.query.isEmpty{self.model.cycle(-1);return nil}
                case kVK_RightArrow:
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
    func applicationDidBecomeActive(_ notification:Notification){
        if !fixture,isShowing,model.page == .settings,model.preferenceSection == .general{model.refreshLoginItem()}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool{show(.launcher);return true}
    func applicationWillTerminate(_ notification:Notification){keys?.stop();removeMonitors();model.capture.stop();model.drag.stop()}
    private func renderFixture(to folder:URL){
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}catch{exit(2)}
        var ok=true
        let scenes:[(page:Page,section:PreferenceSection,name:String,keepOpen:Bool)]=[
            (.windows,.general,"windows",false),(.windows,.general,"windows-search",true),
            (.layout,.layouts,"layout",false),(.launcher,.launcher,"launcher",false),
            (.settings,.general,"settings",false),(.settings,.filters,"filters",false),
            (.settings,.launcher,"launcher-settings",false)]
        func render(_ index:Int){
            if index==scenes.count{print(ok ? "Synthetic surface renders: PASS":"Synthetic surface renders: FAIL");exit(ok ? 0:3)}
            let scene=scenes[index]
            model.holdToSwitch = !scene.keepOpen
            if scene.page == .settings {model.preferenceSection=scene.section}
            show(scene.page)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.65){
                guard let panel=self.panel,let view=panel.contentView else{ok=false;render(index+1);return}
                panel.displayIfNeeded();view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bounds=view.bounds
                if let rep=view.bitmapImageRepForCachingDisplay(in:bounds){
                    view.cacheDisplay(in:bounds,to:rep)
                    if let data=rep.representation(using:.png,properties:[:]),data.count>4096{
                        do{try data.write(to:folder.appendingPathComponent(scene.name+".png"),options:.atomic)}catch{ok=false}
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
#if ATLAS_FOCUS_QA
        if FocusFixture.runIfRequested(args){return}
#endif
        let fixture=ProcessInfo.processInfo.environment["ATLAS_QA_FIXTURE"]=="1"
        let output=args.firstIndex(of:"--qa-dir").flatMap{args.indices.contains($0+1) ? args[$0+1]:nil}
        if fixture && output==nil{exit(2)}
        let app=NSApplication.shared
        let delegate=AtlasController(fixture:fixture,qaPath:output)
        app.delegate=delegate;withExtendedLifetime(delegate){app.run()}
    }
}
