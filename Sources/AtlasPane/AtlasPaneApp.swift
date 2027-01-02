import AppKit
import SwiftUI
import Carbon
import Darwin
#if ATLAS_SWITCH_QA
import ApplicationServices
#endif
import AtlasPaneCore

@MainActor private func displayNumber(_ screen:NSScreen)->UInt32? {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
}
private final class WorkspacePanel:NSPanel {
    // This scope is set only for a fullscreen launcher, for one selected
    // display and its validated work-area/Dock policy; cleared on exit.
    var launcherFrameScope:(displayID:UInt32,displayFrame:NSRect,target:NSRect)?
    override var canBecomeKey:Bool{true}
    override var canBecomeMain:Bool{true}
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect {
        if let scope=launcherFrameScope,
           NSScreen.screens.contains(where:{displayNumber($0)==scope.displayID && $0.frame==scope.displayFrame}),
           screen.map({displayNumber($0)==scope.displayID}) ?? true,
           scope.displayFrame.contains(scope.target),
           abs(frameRect.width-scope.target.width)<1,abs(frameRect.height-scope.target.height)<1 {
            // Prevent AppKit from shifting this explicitly scoped full
            // screen frame under the system menu bar. No other window
            // or requested frame uses this constraint exception.
            return scope.target
        }
        return super.constrainFrameRect(frameRect,to:screen)
    }
}
@MainActor final class AtlasController:NSObject,NSApplicationDelegate,NSWindowDelegate,NSMenuDelegate{
    private var status:NSStatusItem?
    private var panel:WorkspacePanel?
    // Preferences is a normal persistent window. Keep its actual hosting
    // controller, frame and in-progress controls while a transient is open.
    private var parkedSettings:(window:WorkspacePanel,wasKey:Bool)?
    private var surface:Page?
    private var display:NSScreen?
    private var keys:HotKeys?
    private var commandTab:CommandTabMonitor?
    private var f4Monitor:F4LauncherMonitor?
    private var keyboardGeneration:UInt64=0
    private var permissionSessionObserver:NSObjectProtocol?
    private var permissionRefreshGeneration:UInt64=0
    private var awaitingPermissionReturn=false
    private var heldMode:SwitcherShortcut = .option
    private var local:Any?
    private var globalFlags:Any?
    private var switcherKeyboard=SwitcherKeyboardSession()
    private var heldSwitch:Bool{switcherKeyboard.releaseArmed}
    private var commitPending=false
    // An opening-only key-window repair is scoped to the explicit show()
    // invocation; a stale queued check cannot target a later panel.
    private var switcherKeyGeneration:UInt64=0
    private var isShowing=false
    private var launcherCoverActive=false
    private enum LauncherPhase {case closed,opening,visible,closing}
    private var launcherPhase:LauncherPhase = .closed
    private var launcherSelectedDisplayID:UInt32?
    private var launcherOpenGeneration:UInt64=0
    private var launcherOpenDeadline:TimeInterval=0
    private var launcherOpenRetryPending=false
    private var launcherGeometryCheckPending=false
    private var launcherOpenStableFrame:(display:NSRect,target:NSRect)?
    private let fixture:Bool
#if ATLAS_MODE_QA
    // Hosted A/B only; released app always tears down closed panel content.
    private var qaRetainClosedPanel=false
    private var qaModeLauncherTrace:[[String:Any]]=[]
#endif
#if ATLAS_LAUNCHER_QA
    private var qaLauncherTrace:[[String:Any]]=[]
#endif
#if ATLAS_SWITCH_QA
    private var interactiveFixture=false
    private var switchReport:[String:Any]=[:]
    private var switchPerfSamples:[ModeResourceSample]=[]
    private var switchTarget:NSRunningApplication?
    private var switchModifierDown=false
    private var switchMode:SwitcherShortcut = .option
    private var switchSearchFixture:Bool{ProcessInfo.processInfo.environment["ATLAS_SWITCH_SEARCH"]=="1"}
    private var switchModifierKey:Int{switchMode == .command ? kVK_Command:kVK_Option}
    private var switchModifierFlags:CGEventFlags{switchMode == .command ? .maskCommand:.maskAlternate}
    private var switchFinished=false
    private var switchPresses=0
    private var switchLocalTabs=0
    private var switchReleases=0
#endif
    private let qaPath:String?
    private lazy var model=AtlasModel(fixture:fixture)
    init(fixture:Bool,qaPath:String?){self.fixture=fixture;self.qaPath=qaPath;super.init()}

    func applicationDidFinishLaunching(_ notification:Notification){
        if fixture{
            NSApp.setActivationPolicy(.regular)
            guard let qaPath else{NSApp.terminate(nil);return}
            model.navigate={[weak self] page in self?.show(page)}
#if ATLAS_MODE_QA
            if ProcessInfo.processInfo.environment["ATLAS_MODE_QA"]=="1"{
                ModePerfFixture(model:model,output:URL(fileURLWithPath:qaPath,isDirectory:true),
                    show:{[weak self] page in self?.show(page)},hide:{[weak self] in self?.hide(restorePrevious:false)},
                    panel:{[weak self] in self?.panel},
                    retainClosedPanel:{[weak self] keep in
                        guard let self else{return}
                        self.qaRetainClosedPanel=keep
                        if !keep,!self.isShowing{self.releaseClosedPanel()}
                    },launcherState:{[weak self] in
                        guard let self else{return [:]}
                        return ["phase":String(describing:self.launcherPhase),"active":NSApp.isActive,
                                "showing":self.isShowing,"scopeActive":self.launcherCoverActive,
                                "visible":self.panel?.isVisible==true,"key":self.panel?.isKeyWindow==true,
                                "trace":self.qaModeLauncherTrace]
                    }).start()
                return
            }
#endif
#if ATLAS_SWITCH_QA
            if ProcessInfo.processInfo.environment["ATLAS_SWITCH_QA"]=="1" {
                renderSwitchFixture(to:URL(fileURLWithPath:qaPath,isDirectory:true));return
            }
#endif
#if ATLAS_LAUNCHER_QA
            if ProcessInfo.processInfo.environment["ATLAS_PREFERENCES_QA"]=="1" {
                renderAdaptivePreferencesOnly(to:URL(fileURLWithPath:qaPath,isDirectory:true));return
            }
            if ProcessInfo.processInfo.environment["ATLAS_LAUNCHER_PERF_QA"]=="1" {
                LauncherPerfFixture.run(to:URL(fileURLWithPath:qaPath,isDirectory:true));return
            }
            if ProcessInfo.processInfo.environment["ATLAS_LAUNCHER_QA"]=="1" {
                renderLauncherFixture(to:URL(fileURLWithPath:qaPath,isDirectory:true));return
            }
#endif
#if ATLAS_GLASS_QA
            if ProcessInfo.processInfo.environment["ATLAS_GLASS_QA"]=="1" {
                renderGlassFixture(to:URL(fileURLWithPath:qaPath,isDirectory:true))
                return
            }
#endif
            guard verifyFixtureMenu(),model.verifyFixturePermissionState() else{exit(4)}
            print("Synthetic permission status transitions and exclusive request/settings routing: PASS")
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
        model.permissionRefreshRequested={[weak self] in
            self?.awaitingPermissionReturn=true
            self?.schedulePermissionRefresh()
        }
        permissionSessionObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.sessionDidBecomeActiveNotification,object:nil,queue:.main){[weak self] _ in
            Task{@MainActor [weak self] in
                self?.refreshPermissionState(reloadScoped:true)
                self?.schedulePermissionRefresh()
            }
        }
        model.dismiss={[weak self] in self?.hide()}
        model.dismissAfterActivation={[weak self] in
            guard let self,self.surface == .windows || self.surface == .launcher else{return}
            self.hide(restorePrevious:false)
        }
        model.windowReady={[weak self] in
            guard let self else{return}
            if self.isShowing && self.model.page == .windows {self.resizePanel()}
            if self.commitPending && self.isShowing && self.model.page == .windows {self.commitPending=false;self.model.focusSelection()}
        }
        registerKeys()
        // The model's initial preflights may precede the settled AppKit session.
        // Recheck once after startup without prompting or polling.
        schedulePermissionRefresh()
        // Keep launch quiet. One explicit first-run panel; no automatic permission prompt.
        if !UserDefaults.standard.bool(forKey:"didShowFirstRun"){
            UserDefaults.standard.set(true,forKey:"didShowFirstRun");show(.settings)
        }
    }
    private func makeStatusMenu()->NSMenu{
        let menu=NSMenu();menu.delegate=self
        // The launcher remains one click away even when macOS owns the
        // Spotlight key or global shortcuts are disabled.
        add(menu,L("Application launcher","Меню приложений"),#selector(launcher))
        menu.addItem(.separator())
        appendPlacements([.left,.right,.top,.bottom],to:menu)
        menu.addItem(.separator())
        appendPlacements([.maximize,.center,.shrink,.enlarge,.restore],to:menu)
        let more=NSMenuItem(title:L("Other layouts","Другие раскладки"),action:nil,keyEquivalent:"")
        more.image=NSImage(systemSymbolName:"rectangle.split.2x2",accessibilityDescription:nil)
        let submenu=NSMenu()
        appendPlacements([.upperLeft,.upperRight,.lowerLeft,.lowerRight],to:submenu)
        submenu.addItem(.separator())
        appendPlacements([.leftThird,.middleThird,.rightThird,.leftTwoThirds,.rightTwoThirds],to:submenu)
        submenu.addItem(.separator())
        appendPlacements([.nextDisplay,.previousDisplay],to:submenu)
        more.submenu=submenu;menu.addItem(more)
        menu.addItem(.separator())
        add(menu,L("Settings…","Настройки…"),#selector(settings))
        menu.addItem(.separator())
        add(menu,L("Quit AtlasPane","Выйти из AtlasPane"),#selector(quit))
        rebuildSavedLayoutsMenu(menu)
        return menu
    }
    private static let savedLayoutMenuTag = -90141
    private static let savedLayoutFavoriteTag = -90142
    private static let savedLayoutAllTag = -90143
    private static let savedLayoutMenuTags:Set<Int> = [savedLayoutMenuTag,savedLayoutFavoriteTag,savedLayoutAllTag]
    private func rebuildSavedLayoutsMenu(_ menu:NSMenu){
        // Only our generated items are removed; the built-in quick-layout
        // controls and their existing Carbon shortcuts remain unchanged.
        for item in menu.items.filter({Self.savedLayoutMenuTags.contains($0.tag)}){
            menu.removeItem(item)
        }
        let presets=model.windowPresets.map{(LayoutFavorite(.preset,id:$0.id),$0.name)}
        let workspaces=model.layouts.map{(LayoutFavorite(.workspace,id:$0.id),$0.name)}
        let records=presets+workspaces
        guard !records.isEmpty,let settingsIndex=menu.items.firstIndex(where:{$0.action == #selector(settings)}) else{return}
        var index=settingsIndex
        if index>0,menu.items[index-1].isSeparatorItem{index-=1}
        func insert(_ item:NSMenuItem,_ tag:Int){
            item.tag=tag;menu.insertItem(item,at:index);index+=1
        }
        let separator=NSMenuItem.separator();insert(separator,Self.savedLayoutMenuTag)
        for favorite in model.layoutFavorites.items.prefix(LayoutFavoriteBook.limit){
            if let record=records.first(where:{$0.0==favorite}){
                insert(savedLayoutMenuItem(record.0,name:record.1,favorite:true),Self.savedLayoutFavoriteTag)
            }
        }
        let all=NSMenuItem(title:L("Saved layouts & presets","Сохранённые раскладки и шаблоны"),action:nil,keyEquivalent:"")
        all.image=NSImage(systemSymbolName:"rectangle.split.2x2",accessibilityDescription:nil)
        let submenu=NSMenu()
        for (ref,name) in presets{submenu.addItem(savedLayoutMenuItem(ref,name:name,favorite:model.isLayoutFavorite(ref)))}
        if !presets.isEmpty && !workspaces.isEmpty{submenu.addItem(.separator())}
        for (ref,name) in workspaces{submenu.addItem(savedLayoutMenuItem(ref,name:name,favorite:model.isLayoutFavorite(ref)))}
        all.submenu=submenu;insert(all,Self.savedLayoutAllTag)
    }
    private func savedLayoutMenuItem(_ ref:LayoutFavorite,name:String,favorite:Bool)->NSMenuItem {
        let fullName=name.split(whereSeparator:\.isNewline).joined(separator:" ")
        let singleLine=fullName.count>72 ? String(fullName.prefix(71))+"…":fullName
        let title=(ref.kind == .preset ? L("Preset: ","Шаблон: "):L("Workspace: ","Раскладка окон: "))+singleLine
        let selector:Selector=ref.kind == .preset ? #selector(applyWindowPresetFromMenu(_:)):#selector(applyWorkspaceFromMenu(_:))
        let item=NSMenuItem(title:title,action:selector,keyEquivalent:"")
        item.target=self;item.representedObject=ref.id as NSUUID;item.toolTip=fullName
        item.image=NSImage(systemSymbolName:favorite ? "star.fill":(ref.kind == .preset ? "rectangle":"rectangle.on.rectangle"),accessibilityDescription:nil)
        return item
    }
    private func appendPlacements(_ placements:[Placement],to menu:NSMenu){
        for placement in placements{
            let item=NSMenuItem(title:placementMenuTitle(placement),action:#selector(placeFromMenu(_:)),keyEquivalent:"")
            item.target=self;item.representedObject=placement.rawValue;item.image=placementIcon(placement)
            menu.addItem(item)
        }
    }
    private func placementItems(in menu:NSMenu)->[NSMenuItem]{
        menu.items.flatMap{item->[NSMenuItem] in
            if let submenu=item.submenu{return placementItems(in:submenu)}
            return item.representedObject is String ? [item]:[]
        }
    }
    private func placementMenuTitle(_ placement:Placement)->String{
        // Carbon is the only keyboard handler; menu suffixes are explanatory
        // text so they cannot create a competing key equivalent.
        guard model.keysEnabled,let action=ShortcutAction(rawValue:placement.rawValue),
              (fixture || model.registeredShortcutActions.contains(action)),let keys=model.shortcutLabel(action) else{return placement.text}
        return placement.text+"    "+keys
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
        let menu=makeStatusMenu()
        let top=menu.items.filter{!$0.isSeparatorItem}
        let items=placementItems(in:menu)
        let placements=items.compactMap{$0.representedObject as? String}
        let actions=top.filter{$0.representedObject==nil && $0.submenu==nil}.map(\.title)
        let valid=placements.count == Placement.allCases.count && Set(placements)==Set(Placement.allCases.map(\.rawValue))
            && top.count==13 && top.filter{$0.submenu != nil}.count==1
            && top.filter{$0.representedObject is String}.count==9
            && actions == [L("Application launcher","Меню приложений"),L("Settings…","Настройки…"),L("Quit AtlasPane","Выйти из AtlasPane")]
            && items.allSatisfy{item in
                guard let raw=item.representedObject as? String,let placement=Placement(rawValue:raw) else{return false}
                return item.image != nil && item.keyEquivalent.isEmpty && item.title==placementMenuTitle(placement)
            }
        // Synthetic menu evidence uses the real production model and menu
        // rebuild, but never applies a window action.
        let prior=model.customFrame
        let f=FractionFrame(x:0.1,y:0.2,width:0.6,height:0.7)
        model.setCustomFrame(f)
        guard model.saveWindowPreset("Fixture preset"),let preset=model.windowPresets.last else{return false}
        let stored=SavedLayout(name:"Fixture workspace",slots:[LayoutSlot(bundleID:"fixture.app",title:"Fixture",displayIndex:0,fraction:f,displayID:1)])
        model.layouts.append(stored)
        let p=LayoutFavorite(.preset,id:preset.id),w=LayoutFavorite(.workspace,id:stored.id)
        model.toggleLayoutFavorite(p);model.toggleLayoutFavorite(w)
        model.setCustomFrame(.init(x:0,y:0,width:1,height:1));model.loadWindowPreset(preset.id)
        let previewOK=model.customFrame==f
        rebuildSavedLayoutsMenu(menu)
        let pinned=menu.items.filter{$0.tag==Self.savedLayoutFavoriteTag}
        let all=menu.items.first(where:{$0.tag==Self.savedLayoutAllTag})?.submenu
        let favoriteOK=pinned.count==2 && pinned[0].action==#selector(applyWindowPresetFromMenu(_:)) &&
            pinned[1].action==#selector(applyWorkspaceFromMenu(_:)) &&
            pinned.allSatisfy{$0.representedObject is NSUUID && $0.keyEquivalent.isEmpty} &&
            all?.items.filter{!$0.isSeparatorItem}.count==2 && placementItems(in:menu).count==Placement.allCases.count
        model.removeWindowPreset(preset.id);model.removeSavedLayout(stored.id);model.setCustomFrame(prior)
        rebuildSavedLayoutsMenu(menu)
        let removed=menu.items.allSatisfy{!Self.savedLayoutMenuTags.contains($0.tag)}
        let result=valid && previewOK && favoriteOK && removed
        print(result ? "Native status menu content: PASS":"Native status menu content: FAIL")
        print(previewOK && favoriteOK && removed ? "Native saved layout favorites: PASS":"Native saved layout favorites: FAIL")
        return result
    }
    private func add(_ menu:NSMenu,_ title:String,_ selector:Selector){
        let item=NSMenuItem(title:title,action:selector,keyEquivalent:"");item.target=self;menu.addItem(item)
    }
    private func registerKeys(preferF4Tap:Bool=true){
        keyboardGeneration &+= 1
        let generation=keyboardGeneration
        keys?.stop();keys=nil;commandTab?.stop();commandTab=nil;f4Monitor?.stop();f4Monitor=nil
        model.shortcutConflicts=0;model.commandTabReady=false
        model.launcherF4Ready=false;model.launcherF4UsesTap=false;model.launcherShortcutReady=false
        model.registeredShortcutActions=[];model.switcherRouteRegistered=false
        guard model.keysEnabled,!fixture,model.recordingShortcut==nil else{return}
        if model.launcherF4 && preferF4Tap {
            let tap=F4LauncherMonitor(onPress:{[weak self] in
                MainActor.assumeIsolated {
                    guard let self,self.keyboardGeneration==generation,self.model.launcherF4UsesTap else{return}
                    self.handle(.launcherF4)
                }
            },onUnavailable:{[weak self] in
                MainActor.assumeIsolated {
                    guard let self,self.keyboardGeneration==generation,self.model.launcherF4UsesTap else{return}
                    // On an OS-disabled/revoked interception, stop it and
                    // fall back to Carbon. Never silently re-enable that tap.
                    self.registerKeys(preferF4Tap:false)
                }
            })
            if tap.start(){f4Monitor=tap;model.launcherF4UsesTap=true}
        }
        let h=HotKeys{[weak self] command in
            Task{@MainActor [weak self] in
                guard let self,self.keyboardGeneration==generation else{return}
                self.handle(command)
            }
        }
        // Exactly one route for F4: never double-toggle by registering the
        // same key in Carbon and the consuming event tap simultaneously.
        model.shortcutConflicts=h.start(shortcut:model.switcherShortcut,launcherF4:model.launcherF4 && !model.launcherF4UsesTap,profile:model.shortcutProfile);keys=h
        model.launcherF4Ready=model.launcherF4UsesTap || h.registered.contains(.launcherF4)
        model.launcherShortcutReady=h.registered.contains(.launcher)
        model.registeredShortcutActions=Set(ShortcutAction.allCases.filter{a in Command(action:a).map{h.registered.contains($0)}==true})
        model.switcherRouteRegistered=h.registered.contains(.windows) && h.registered.contains(.windowsBack)
        if model.switcherShortcut == .command{
            let tap=makeCommandTabMonitor()
            if tap.start(){commandTab=tap;model.commandTabReady=true;model.switcherRouteRegistered=true}
            else{model.shortcutConflicts+=1}
        }
    }
    private func makeCommandTabMonitor()->CommandTabMonitor {
        CommandTabMonitor(onPress:{[weak self] command in
            // A queued press must not fire after the mode changed or stopped.
            MainActor.assumeIsolated {
                guard let self,self.model.switcherShortcut == .command,self.model.commandTabReady else{return}
                self.handle(command)
            }
        },onUnavailable:{[weak self] in
            MainActor.assumeIsolated {
                guard let self,self.model.commandTabReady else{return}
                self.model.commandTabReady=false;self.model.switcherRouteRegistered=false;self.model.shortcutConflicts+=1
                self.commandTab?.stop();self.commandTab=nil
            }
        })
    }
    func menuWillOpen(_ menu:NSMenu){
        if !fixture{model.engine.rememberFrontmost();refreshPermissionState()}
        rebuildSavedLayoutsMenu(menu)
        for item in placementItems(in:menu){
            if let raw=item.representedObject as? String,let placement=Placement(rawValue:raw){
                item.title=placementMenuTitle(placement)
            }
        }
    }
    private func refreshPermissionState(reloadScoped:Bool=false){
        guard !fixture else{return}
        let previous=model.windowAccessScope
        model.refreshPermissions()
        if isShowing,previous != model.windowAccessScope || (reloadScoped && model.windowAccessScope == .selectedApplications),
           model.page == .windows || (model.page == .settings && model.preferenceSection == .layouts){
            model.reloadWindowsAfterPermissionReturn()
            if model.page == .windows{resizePanel()}
        }
    }
    private func schedulePermissionRefresh(){
        guard !fixture else{return}
        permissionRefreshGeneration &+= 1
        let generation=permissionRefreshGeneration
        // At most one effective delayed preflight, coalesced per observed event.
        // No periodic TCC probes or background capture.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35){[weak self] in
            guard let self,self.permissionRefreshGeneration==generation else{return}
            self.refreshPermissionState(reloadScoped:self.awaitingPermissionReturn)
        }
    }
    private func performQuickPlacement(_ placement:Placement){
        guard !model.move(placement,fromHotkey:true) else{return}
        let explanation=model.message
        let section:PreferenceSection=model.trusted ? .layouts:.general
        model.preferenceSection=section;show(.settings)
        // The panel is deliberately visible on rejection; never leave the
        // only error in a model rendered by a closed settings window.
        model.message=explanation
        DispatchQueue.main.async{[weak self] in
            guard let self,self.isShowing,self.model.page == .settings,
                  self.model.preferenceSection==section else{return}
            self.model.message=explanation
        }
    }
    private func handle(_ command:Command){
        guard model.keysEnabled,model.recordingShortcut==nil else{return}
#if ATLAS_SWITCH_QA
        guard !fixture || interactiveFixture else{return}
        if interactiveFixture {
            guard command == .windows || command == .windowsBack else{return}
            switchPresses+=1
        }
#else
        guard !fixture else{return}
#endif
        switch command{
        case .windows,.windowsBack:
            let reverse=command == .windowsBack
            if isShowing && model.page == .windows{model.cycle(reverse ? -1:1)}
            else{switcherKeyboard.begin(holdToCommit:model.holdToSwitch);heldMode=model.switcherShortcut;show(.windows,hotkey:true,reverse:reverse);if heldSwitch && !heldMode.held(NSEvent.modifierFlags){commitOnRelease()}}
        case .launcher:toggleLauncher()
        case .launcherF4:if model.launcherF4{toggleLauncher()}
        case .layout:show(.layout)
        default:
            if let p=command.placement{performQuickPlacement(p)}
        }
    }
    private func toggleLauncher(){
        if isShowing && model.page == .launcher{hide()}else{show(.launcher)}
    }
    @objc private func placeFromMenu(_ sender:NSMenuItem){
        guard let raw=sender.representedObject as? String,let placement=Placement(rawValue:raw) else{return}
        performQuickPlacement(placement)
    }
    @objc private func applyWindowPresetFromMenu(_ sender:NSMenuItem){
        guard let id=sender.representedObject as? NSUUID else{return}
        if !model.applyWindowPreset(id as UUID,fromMenu:true){showSavedLayoutResult()}
    }
    @objc private func applyWorkspaceFromMenu(_ sender:NSMenuItem){
        guard let id=sender.representedObject as? NSUUID else{return}
        model.applySavedLayout(id as UUID){[weak self] success in if !success{self?.showSavedLayoutResult()}}
    }
    private func showSavedLayoutResult(){
        let explanation=model.message
        let section:PreferenceSection=model.trusted ? .layouts:.general
        model.preferenceSection=section;show(.settings);model.message=explanation
        DispatchQueue.main.async{[weak self] in
            guard let self,self.isShowing,self.model.page == .settings,self.model.preferenceSection==section else{return}
            self.model.message=explanation
        }
    }
    @objc private func windows(){show(.windows)}
    @objc private func layout(){show(.layout)}
    @objc private func launcher(){show(.launcher)}
    @objc private func settings(){show(.settings)}
    @objc private func quit(){NSApp.terminate(nil)}

    private static let preferenceContentMinimum=NSSize(width:620,height:400)
    private func makePanel(_ page:Page)->WorkspacePanel{
        let transient=page == .windows || page == .launcher
        let p=WorkspacePanel(contentRect:NSRect(x:0,y:0,width:980,height:640),
                             styleMask:transient ? [.borderless]:[.titled,.closable,.resizable],
                             backing:.buffered,defer:false)
        p.title=transient ? "AtlasPane":L("AtlasPane Settings","Настройки AtlasPane")
        p.titleVisibility = transient ? .hidden:.visible;p.titlebarAppearsTransparent=transient
        p.isReleasedWhenClosed=false;p.hidesOnDeactivate=false
        if page == .windows{p.becomesKeyOnlyIfNeeded=false}
        // A full-screen launcher is not a floating tool palette; AppKit
        // may restore a palette's standard level during activation.
        p.isFloatingPanel = transient && !(page == .launcher && model.launcherIsFullscreen)
        p.level = transient ? .floating:.normal
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        p.isOpaque = !transient;p.backgroundColor=transient ? .clear:.windowBackgroundColor
        p.hasShadow=true
        if transient{p.minSize=NSSize(width:1,height:1)}
        p.delegate=self
        let root:AnyView
        switch page {
        case .windows:root=AnyView(WindowSwitchSurface(model:model))
        case .launcher:root=AnyView(AppLaunchSurface(model:model))
        case .settings,.layout:
            root=AnyView(PreferencesSurface(model:model)
                .frame(minWidth:Self.preferenceContentMinimum.width,minHeight:Self.preferenceContentMinimum.height))
        }
        let hosting=NSHostingController(rootView:root)
        // SwiftUI can reset contentMinSize on its first layout, even with
        // sizingOptions empty. Derive only the minimum from the explicit
        // flexible root frame above; never impose an intrinsic or maximum
        // size that could prevent native edge resizing.
        if !transient{hosting.sizingOptions=[.minSize]}
        p.contentViewController=hosting
        if !transient{p.contentMinSize=Self.preferenceContentMinimum}
        return p
    }
    // AppKit presentationOptions hide the Dock whenever they hide the
    // menu bar. Scope coverage to the selected launcher window instead.
    private var launcherCoverLevel:NSWindow.Level {
        NSWindow.Level(rawValue:max(NSWindow.Level.mainMenu.rawValue,NSWindow.Level.statusBar.rawValue)+1)
    }
    private func traceLauncher(_ event:String){
#if ATLAS_MODE_QA
        if fixture,ProcessInfo.processInfo.environment["ATLAS_MODE_QA"]=="1"{
            if qaModeLauncherTrace.count>=32{qaModeLauncherTrace.removeFirst()}
            qaModeLauncherTrace.append(["event":event,"uptime":ProcessInfo.processInfo.systemUptime,
                "phase":String(describing:launcherPhase),"active":NSApp.isActive,
                "visible":panel?.isVisible==true,"key":panel?.isKeyWindow==true])
        }
#endif
#if ATLAS_LAUNCHER_QA
        guard fixture,ProcessInfo.processInfo.environment["ATLAS_LAUNCHER_QA"]=="1",qaLauncherTrace.count<64 else{return}
        var item:[String:Any]=["event":event,"active":NSApp.isActive,"showing":isShowing,
                              "launcher":model.page == .launcher,"scopeActive":launcherCoverActive,
                              "phase":String(describing:launcherPhase),
                              "frameScopePresent":panel?.launcherFrameScope != nil]
        if let id=launcherSelectedDisplayID{item["selectedDisplayID"]=id}
        if let scope=panel?.launcherFrameScope{
            item["targetFrame"]=[scope.target.minX,scope.target.minY,scope.target.width,scope.target.height]
        }
        if let panel{
            item["key"]=panel.isKeyWindow;item["visible"]=panel.isVisible;item["level"]=panel.level.rawValue
            let f=panel.frame;item["frame"]=[f.minX,f.minY,f.width,f.height]
        }
        qaLauncherTrace.append(item)
#endif
    }
    private var launcherOpening:Bool{launcherPhase == .opening}
    private func startLauncherOpening(on screen:NSScreen?){
        launcherOpenGeneration &+= 1
        launcherOpenRetryPending=false;launcherGeometryCheckPending=false;launcherOpenStableFrame=nil
        launcherSelectedDisplayID=screen.flatMap{displayNumber($0)}
        launcherOpenDeadline=0 // arm only after the synchronous native ordering call returns
        launcherPhase = .opening
        traceLauncher("opening_started")
    }
    private func armLauncherOpening(){
        guard launcherOpening else{return}
        // Cold view construction/order-front can be synchronous. The
        // bounded settling interval belongs to the live activation phase,
        // not the time spent constructing the view before ordering.
        launcherOpenDeadline=ProcessInfo.processInfo.systemUptime+2
        scheduleLauncherOpening()
    }
    private func scheduleLauncherOpening(){
        guard launcherOpening,launcherOpenDeadline>0,!launcherOpenRetryPending else{return}
        let generation=launcherOpenGeneration
        launcherOpenRetryPending=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.06){[weak self] in
            guard let self,self.launcherOpenGeneration==generation,self.launcherOpening else{return}
            self.launcherOpenRetryPending=false
            self.advanceLauncherOpening()
        }
    }
    private func advanceLauncherOpening(){
        guard launcherOpening,isShowing,model.page == .launcher,model.launcherIsFullscreen,
              let panel else{return}
        guard ProcessInfo.processInfo.systemUptime<launcherOpenDeadline else{
            traceLauncher("opening_timeout");hide(restorePrevious:false);return
        }
        // Activation can change work-area geometry and send screen notifications
        // before makeKey takes effect. Never elevate or dismiss on that transient.
        guard NSApp.isActive,panel.isVisible else{
            launcherOpenStableFrame=nil;scheduleLauncherOpening();return
        }
        if !panel.isKeyWindow{
            launcherOpenStableFrame=nil
            panel.makeKeyAndOrderFront(nil)
            scheduleLauncherOpening();return
        }
        guard let id=launcherSelectedDisplayID,
              let current=NSScreen.screens.first(where:{displayNumber($0)==id}) else{
            launcherOpenStableFrame=nil;scheduleLauncherOpening();return
        }
        let target=model.launcherDisplayArea.frame(display:current.frame,visible:current.visibleFrame,coverMenuBar:true)
        guard !target.isEmpty,current.frame.contains(target) else{
            launcherOpenStableFrame=nil;scheduleLauncherOpening();return
        }
        // Require two consecutive active/key observations of the same selected
        // display/work area. No retargeting to a different display.
        guard let stable=launcherOpenStableFrame,stable.display==current.frame,stable.target==target else{
            launcherOpenStableFrame=(current.frame,target);scheduleLauncherOpening();return
        }
        display=current
        model.launcherTopInset=current.safeAreaInsets.top
        let sizeChanged=panel.frame.size != target.size
        panel.launcherFrameScope=(id,current.frame,target)
        panel.isFloatingPanel=false
        if panel.frame != target{panel.setFrame(target,display:true)}
        guard panel.frame==target,NSApp.isActive,panel.isVisible,panel.isKeyWindow else{
            traceLauncher("cover_frame_rejected");scheduleLauncherOpening();return
        }
        if panel.level != launcherCoverLevel{panel.level=launcherCoverLevel}
        launcherCoverActive=true
        launcherPhase = .visible
        launcherOpenStableFrame=nil
        traceLauncher("cover_applied")
        if sizeChanged{
            model.loadWallpaper(url:NSWorkspace.shared.desktopImageURL(for:current),targetSize:panel.contentView?.bounds.size ?? target.size)
        }
    }
    private func resetLauncherCover(_ panel:WorkspacePanel?){
        launcherPhase = .closing
        launcherOpenGeneration &+= 1
        launcherOpenRetryPending=false;launcherGeometryCheckPending=false;launcherOpenStableFrame=nil
        launcherSelectedDisplayID=nil
        launcherCoverActive=false
        panel?.launcherFrameScope=nil
        if let panel{
            let transient = !panel.styleMask.contains(.titled)
            let targetLevel:NSWindow.Level=transient ? .floating:.normal
            // Avoid reapplying the same palette role/level during a
            // screen-parameter or thumbnail-size notification.
            if panel.isFloatingPanel != transient{panel.isFloatingPanel=transient}
            if panel.level != targetLevel{panel.level=targetLevel}
        }
        launcherPhase = .closed
    }
    private func resizePanel(){
        // Refresh the selected display's live work area when resizing the
        // switcher. If disconnected, use the display under the cursor.
        // Never retarget the scoped fullscreen launcher via this path.
        if model.page == .windows {
            let id=display.flatMap{displayNumber($0)}
            display=NSScreen.screens.first(where:{id != nil && displayNumber($0)==id})
                ?? NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)})
                ?? NSScreen.main ?? NSScreen.screens.first
        }
        guard let panel,let display else{return}
        let visible=display.visibleFrame
        if model.page == .launcher && model.launcherIsFullscreen{
            let target=model.launcherDisplayArea.frame(display:display.frame,visible:visible,coverMenuBar:true)
            panel.isFloatingPanel=false
            if let id=displayNumber(display),display.frame.contains(target),!target.isEmpty {
                panel.launcherFrameScope=(id,display.frame,target)
                panel.setFrame(target,display:true)
            }else{
                // Retain the opening generation while the selected display
                // is being resolved; the bounded active/key check will either
                // validate a fresh scope or close the panel.
                panel.launcherFrameScope=nil;panel.setFrame(visible,display:true)
            }
            traceLauncher("resize_fullscreen")
            return
        }
        resetLauncherCover(panel)
        let size:NSSize
        if model.page == .windows {
            let normal=SwitcherGrid.panelSize(count:model.filtered.count,available:visible.size,style:model.switcherStyle,searchable:true,thumbnailPercent:model.switcherThumbnailPercent)
            if !model.trusted || (model.windowAccessScope == .selectedApplications && model.filtered.isEmpty){
                // Enough room for the permission explanation/actions even
                // when the compact title/icon layout would be very short.
                size=NSSize(width:min(max(1,visible.width-48),max(420,normal.width)),height:min(max(1,visible.height-48),max(220,normal.height)))
            }else if model.windowAccessScope == .selectedApplications{
                size=NSSize(width:normal.width,height:min(max(1,visible.height-48),normal.height+26))
            }else{size=normal}
        } else if model.page == .launcher {
            size=NSSize(width:min(1100,visible.width-32),height:min(740,visible.height-32))
        } else {
            size=NSSize(width:min(980,visible.width-32),height:min(640,visible.height-32))
        }
        let target=NSRect(x:visible.midX-size.width/2,y:visible.midY-size.height/2,width:size.width,height:size.height)
        if panel.frame != target{panel.setFrame(target,display:true)}
        if model.page == .windows{model.switcherGridWidth=panel.contentView?.bounds.width ?? target.width}
    }
    // Entering hidden-only browsing from a window-sized launcher temporarily
    // uses the same scoped fullscreen panel. The saved display preference is
    // untouched and the previous selected display is retained.
    private func resizeLauncherForHiddenMode(){
        guard isShowing,model.page == .launcher,let panel,let display else{return}
        if model.launcherIsFullscreen{startLauncherOpening(on:display)}
        else{resetLauncherCover(panel);panel.isFloatingPanel=true}
        model.launcherTopInset=model.launcherIsFullscreen ? display.safeAreaInsets.top:0
        resizePanel()
        model.loadWallpaper(url:NSWorkspace.shared.desktopImageURL(for:display),targetSize:panel.contentView?.bounds.size ?? panel.frame.size)
        panel.makeKeyAndOrderFront(nil)
        armLauncherOpening()
    }
    private func show(_ page:Page,hotkey:Bool=false,reverse:Bool=false){
        if page != .settings{model.cancelShortcutRecording()}
        switcherKeyGeneration &+= 1
        let keyGeneration=switcherKeyGeneration
        model.launcherHiddenChanged={[weak self] in self?.resizeLauncherForHiddenMode()}
        model.switcherThumbnailSizeChanged={[weak self] in
            guard let self,self.isShowing,self.model.page == .windows else{return}
            self.resizePanel()
        }
        if page == .layout {
            model.preferenceSection = .layouts
            show(.settings,hotkey:hotkey,reverse:reverse);return
        }
        if !fixture{model.engine.rememberFrontmost()}
        if !hotkey{switcherKeyboard.begin(holdToCommit:false);commitPending=false}
        model.switcherSearchBegan={[weak self] in
            guard let self else{return}
            self.switcherKeyboard.enterSearch(modifierHeld:self.heldMode.held(NSEvent.modifierFlags))
            self.commitPending=false
        }
        if page == .settings,isShowing,surface == .settings,let panel {
            // Reopening preferences must not recreate it or recenter a window
            // the user has just moved or resized.
            if model.preferenceSection == .layouts{model.loadWindows()}
            if model.preferenceSection == .apps{model.loadApps()}
            NSApp.activate(ignoringOtherApps:true);panel.makeKeyAndOrderFront(nil)
            return
        }
        var restoredPreferences=false
        if surface != page || panel==nil {
            removeMonitors()
            let old=panel
            resetLauncherCover(old)
            if isShowing,surface == .settings,page != .settings,let old {
                parkedSettings=(old,old.isKeyWindow && NSApp.isActive)
            }
            if page == .settings,let parked=parkedSettings {
                panel=parked.window;parkedSettings=nil;restoredPreferences=true
            }else{
                panel=makePanel(page)
            }
            surface=page
            if let old,old !== parkedSettings?.window{
                old.delegate=nil;old.orderOut(nil)
                DispatchQueue.main.async{old.contentViewController=nil}
            }
        }
        guard let panel else{return}
        let cursor=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)})
        display=(page == .launcher && !model.launcherOnCursorScreen ? NSScreen.screens.first:cursor) ?? NSScreen.main ?? NSScreen.screens.first
        if page == .launcher && model.launcherIsFullscreen{startLauncherOpening(on:display)}
        else{resetLauncherCover(panel)}
        model.launcherTopInset=page == .launcher && model.launcherIsFullscreen ? display?.safeAreaInsets.top ?? 0:0
        model.show(page,hotkey:hotkey,reverse:reverse);isShowing=true
        if page == .settings && model.preferenceSection == .layouts {model.loadWindows()}
        if page == .settings && model.preferenceSection == .apps {model.loadApps()}
        if !restoredPreferences{resizePanel()}
        if page == .launcher {model.loadWallpaper(url:display.flatMap{NSWorkspace.shared.desktopImageURL(for:$0)},targetSize:panel.contentView?.bounds.size ?? panel.frame.size)}
        traceLauncher("before_activate")
        NSApp.activate(ignoringOtherApps:true);panel.makeKeyAndOrderFront(nil)
        traceLauncher("after_make_key")
        armLauncherOpening()
#if ATLAS_SWITCH_QA
        if !fixture || interactiveFixture{installPanelMonitors()}
#else
        if !fixture{installPanelMonitors()}
#endif
#if ATLAS_LAUNCHER_QA
        if fixture,ProcessInfo.processInfo.environment["ATLAS_LAUNCHER_QA"]=="1"{installPanelMonitors()}
#endif
        if page == .windows,keyGeneration==switcherKeyGeneration {
            traceSwitcherKeyRepair("armed",panel:panel)
            scheduleSwitcherKeyRepair(panel,generation:keyGeneration,deadline:ProcessInfo.processInfo.systemUptime+1.5,
                                      previouslyOwnActive:switcherOwnActive,previouslyKey:false)
        }
    }
    private var switcherOwnActive:Bool {
        NSApp.isActive && !NSApp.isHidden &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier
    }
    private func traceSwitcherKeyRepair(_ event:String,panel:WorkspacePanel){
#if ATLAS_SWITCH_QA
        guard interactiveFixture else{return}
        var trace=switchReport["switcherKeyRepairTrace"] as? [[String:Any]] ?? []
        guard trace.count<32 else{return}
        trace.append(["event":event,"active":NSApp.isActive,"ownFront":switchFixtureOwnFront(),
                      "visible":panel.isVisible,"key":panel.isKeyWindow])
        switchReport["switcherKeyRepairTrace"]=trace
#endif
    }
    // AppKit activation may settle after the initial makeKeyAndOrderFront.
    // Retry keying only the already visible, explicitly opened switcher and
    // only when this app is itself active and foreground. No activation,
    // input injection, other-app focus, or recurring idle checks here.
    private func scheduleSwitcherKeyRepair(_ expected:WorkspacePanel,generation:UInt64,deadline:TimeInterval,
                                           previouslyOwnActive:Bool,previouslyKey:Bool){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.06){[weak self,weak expected] in
            guard let self,let expected,self.switcherKeyGeneration==generation,self.panel===expected,
                  self.isShowing,self.surface == .windows,self.model.page == .windows,!self.commitPending,
                  expected.isVisible,!NSApp.isHidden else{return}
            guard !self.heldSwitch || self.heldMode.held(NSEvent.modifierFlags) else{return}
            guard ProcessInfo.processInfo.systemUptime<deadline else{
                self.traceSwitcherKeyRepair("timeout",panel:expected);return
            }
            guard self.switcherOwnActive else{
                // Once we owned activation, a later loss is not permission
                // to raise the switcher again. During the original deferred
                // activation simply wait, without changing focus.
                guard !previouslyOwnActive else{
                    self.traceSwitcherKeyRepair("activation_lost",panel:expected);return
                }
                self.traceSwitcherKeyRepair("waiting_own_activation",panel:expected)
                self.scheduleSwitcherKeyRepair(expected,generation:generation,deadline:deadline,
                                                previouslyOwnActive:false,previouslyKey:false)
                return
            }
            // Do not steal a Preferences window, a sheet or other own key
            // window that may have been intentionally focused meanwhile.
            guard NSApp.modalWindow==nil,expected.attachedSheet==nil,
                  NSApp.keyWindow.map({$0===expected}) ?? true else{
                self.traceSwitcherKeyRepair("other_own_key_or_modal",panel:expected);return
            }
            let key=expected.isKeyWindow
            if key && previouslyKey{
                self.traceSwitcherKeyRepair("settled",panel:expected);return
            }
            if !key{
                self.traceSwitcherKeyRepair("make_key_again",panel:expected)
                expected.makeKey()
            }
            self.scheduleSwitcherKeyRepair(expected,generation:generation,deadline:deadline,
                                            previouslyOwnActive:true,previouslyKey:key)
        }
    }
    // Existing local monitor only. No global text monitor, no extra polling.
    private func handleSwitcherKey(_ event:NSEvent)->Bool {
        let flags=event.modifierFlags
        let plain=flags.intersection([.command,.option,.control]).isEmpty
        let heldText=(heldSwitch || switcherKeyboard.acceptsHeldText) && heldMode.matches(flags)
        let key=Int(event.keyCode)
        switch key {
        case kVK_Escape:
            switch switcherKeyboard.escape(hasQuery:!model.query.isEmpty){
            case .clearQuery:model.setSwitcherQuery("")
            case .leaveSearch:model.leaveSwitcherSearch()
            case .dismiss:hide()
            }
            return true
        case kVK_Return,kVK_ANSI_KeypadEnter:
            commitSwitcherSelection();return true
        case kVK_ANSI_Minus,kVK_ANSI_KeypadMinus,kVK_ANSI_Equal,kVK_ANSI_KeypadPlus:
            if model.switcherStyle == .thumbnails && flags.contains(.command) && flags.contains(.shift){
                model.adjustSwitcherThumbnailSize(larger:key == kVK_ANSI_Equal || key == kVK_ANSI_KeypadPlus)
                return true
            }
        case kVK_UpArrow,kVK_DownArrow,kVK_LeftArrow,kVK_RightArrow:
            // Plain arrows always navigate the visible result grid; modified
            // editing shortcuts remain native after the hotkey is released.
            if plain || heldText {
                let direction:SwitcherArrow=key==kVK_UpArrow ? .up:key==kVK_DownArrow ? .down:key==kVK_LeftArrow ? .left:.right
                model.moveSwitcherSelection(direction);return true
            }
        case kVK_Tab:
            if plain || (model.switcherShortcut != .command && model.switcherShortcut.matches(flags)){
#if ATLAS_SWITCH_QA
                if interactiveFixture {switchLocalTabs+=1}
#endif
                model.cycle(flags.contains(.shift) ? -1:1);return true
            }
        case kVK_Delete:
            if heldText {
                model.beginSwitcherSearch();model.setSwitcherQuery(String(model.query.dropLast()));return true
            }
        default:break
        }
        guard model.trusted else{return false}
        // During the held hotkey, ignore only the triggering modifier(s), not
        // Shift/Caps or the active keyboard layout. After release the native
        // field editor receives composition, paste and editing shortcuts.
        let fieldEditing=panel?.firstResponder is NSTextView
        guard heldText || (plain && (!model.switcherSearchActive || !fieldEditing)) else{return false}
        let text=heldText ? event.charactersIgnoringModifiers:event.characters
        guard let text,!text.isEmpty,text.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value)
        }) else{return false}
        model.beginSwitcherSearch();model.setSwitcherQuery(model.query+text);return true
    }
    private func installPanelMonitors(){
        removeMonitors()
        // Escape and held-switch release belong to transient surfaces only.
        // Preferences closes using the ordinary window close control.
        guard surface == .windows || surface == .launcher else{return}
        local=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.flagsChanged]){[weak self] event in
            MainActor.assumeIsolated {
                guard let self,self.isShowing else{return event}
                if event.type == .flagsChanged {
                    if self.model.page == .windows && !self.heldMode.held(event.modifierFlags){self.commitOnRelease()}
                    return event
                }
                // Alerts/other own windows keep their native keyboard handling.
                guard NSApp.modalWindow==nil,self.panel?.attachedSheet==nil,
                      event.window.map({$0===self.panel}) ?? true else{return event}
                if self.model.page == .windows{return self.handleSwitcherKey(event) ? nil:event}
                if self.model.page == .launcher {
                    // Local launcher panel only: do not consume sheet/rename
                    // text editing, modifier chords for other apps or the switcher.
                    guard let panel=self.panel,panel.isKeyWindow,event.windowNumber==panel.windowNumber,!self.model.launcherTextEntryActive else{return event}
                    let key=Int(event.keyCode)
                    let flags=event.modifierFlags.intersection([.command,.control,.option,.shift])
                    let editingText=panel.firstResponder is NSTextView
                    if key==kVK_ANSI_Z,flags == .command,!editingText,self.model.launcherCanUndo{
                        self.model.undoLauncherEdit();return nil
                    }
                    if flags.isEmpty{
                        if key==kVK_Escape,self.model.launcherEditing{
                            self.model.toggleLauncherEditing();return nil
                        }
                        let direction:LauncherNavigation.Direction?
                        switch key{
                        case kVK_LeftArrow:direction = .left
                        case kVK_RightArrow:direction = .right
                        case kVK_UpArrow:direction = .up
                        case kVK_DownArrow:direction = .down
                        default:direction=nil
                        }
                        if let direction{
                            // A search caret keeps left/right editing until the
                            // user deliberately enters the grid with Up/Down.
                            if editingText && !self.model.query.isEmpty && (direction == .left || direction == .right){return event}
                            self.model.moveLauncherFocus(direction);return nil
                        }
                        if key==kVK_Return || key==kVK_ANSI_KeypadEnter{
                            if self.model.activateLauncherFocus(){return nil}
                        }
                        if key==kVK_Space,self.model.launcherEditing,!editingText,let id=self.model.launcherFocusedID{
                            self.model.toggleLauncherSelection(id);return nil
                        }
                    }
                    if key != kVK_Escape{return event}
                }
                switch Int(event.keyCode){
                case kVK_Escape:
                    if self.model.page == .launcher && self.model.showHidden{
                        self.model.setHiddenLauncher(false)
                    }else if self.model.page == .launcher && self.model.selectedFolder != nil && self.model.query.isEmpty{
                        self.model.selectedFolder=nil;self.model.resetLauncherPosition()
                    }else{self.hide()}
                    return nil
                default:break
                }
                return event
            }
        }
        // Only while the switcher is visible; no always-on keyboard listener.
        if surface == .windows{
            globalFlags=NSEvent.addGlobalMonitorForEvents(matching:.flagsChanged){[weak self] event in
                MainActor.assumeIsolated {if let self,!self.heldMode.held(event.modifierFlags){self.commitOnRelease()}}
            }
        }
    }
    private func commitOnRelease(){
        guard isShowing,model.page == .windows,switcherKeyboard.modifierReleased() else{return}
#if ATLAS_SWITCH_QA
        if interactiveFixture {switchReleases+=1}
#endif
        commitSwitcherSelection()
    }
    private func commitSwitcherSelection(){
        guard isShowing,model.page == .windows else{return}
        switcherKeyGeneration &+= 1
        switcherKeyboard.explicitCommit()
        if model.loadingWindows{commitPending=true}
        else{commitPending=false;model.focusSelection()}
    }
    private func removeMonitors(){
        if let local{NSEvent.removeMonitor(local);self.local=nil}
        if let globalFlags{NSEvent.removeMonitor(globalFlags);self.globalFlags=nil}
    }
    private func hide(restorePrevious:Bool=true){
        guard isShowing else{return}
        model.cancelShortcutRecording()
        switcherKeyGeneration &+= 1
        traceLauncher("hide")
        isShowing=false;switcherKeyboard.begin(holdToCommit:false);commitPending=false;removeMonitors();model.closePanel()
        resetLauncherCover(panel);panel?.orderOut(nil)
        if let parked=parkedSettings {
            releaseClosedPanel();parkedSettings=nil
            panel=parked.window;surface = .settings
            model.show(.settings);isShowing=true
            if model.preferenceSection == .layouts{model.loadWindows()}
            if model.preferenceSection == .apps{model.loadApps()}
            // Escape/toggle returns to Preferences if it initiated the
            // transient. An app-launch/focus callback never steals focus.
            if restorePrevious,parked.wasKey,NSApp.isActive,!NSApp.isHidden{
                parked.window.makeKeyAndOrderFront(nil);return
            }
        }else{
#if ATLAS_MODE_QA
            if !qaRetainClosedPanel{releaseClosedPanel()}
#else
            releaseClosedPanel()
#endif
        }
        // If no focus request preceded dismissal, don't leave an accessory app
        // holding activation. Previous front app is not raised by the normal close.
        if restorePrevious,let previous=model.engine.lastFront,NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier,!previous.isTerminated{previous.activate(options:[])}
    }
    private func releaseClosedPanel(){
        // The model owns persisted preferences, folder/page/anchor and pending
        // catalogue generation. A closed NSHostingController need not retain
        // its layer tree and previously visible icon/image surfaces.
        let old=panel
        panel=nil;surface=nil;old?.delegate=nil
        // Let an action originating inside the hosted view return before
        // detaching it. No later opener can target this retired panel.
        if let old{DispatchQueue.main.async{old.contentViewController=nil}}
    }
    func windowWillClose(_ notification:Notification){
        guard let window=notification.object as? WorkspacePanel else{return}
        if window===parkedSettings?.window{
            parkedSettings=nil;window.delegate=nil
            DispatchQueue.main.async{window.contentViewController=nil}
        }else if window===panel{hide()}
    }
    func windowDidResignKey(_ notification:Notification){
        guard let window=notification.object as? NSWindow,window===panel,surface == .settings else{return}
        model.cancelShortcutRecording()
    }
    func windowDidBecomeKey(_ notification:Notification){
        guard isShowing,let window=notification.object as? NSWindow else{return}
        if window===parkedSettings?.window {
            // AppKit may promote Preferences as the old transient orders out.
            // Defer, and only act if the user really focused the still-parked
            // window; a synchronous restoration already removed the parking.
            DispatchQueue.main.async{[weak self,weak window] in
                guard let self,let window,window===self.parkedSettings?.window,window.isKeyWindow,NSApp.isActive,!self.launcherOpening else{return}
                self.show(.settings)
            }
            return
        }
        guard window===panel else{return}
        traceLauncher("window_became_key")
        scheduleLauncherOpening()
        if !fixture{
            refreshPermissionState()
            if model.page == .settings,model.preferenceSection == .general{schedulePermissionRefresh()}
        }
    }
    func applicationDidResignActive(_ notification:Notification){
        traceLauncher("application_resigned")
        // A queued notification after reacquiring activation is stale.
        guard !NSApp.isActive,isShowing,model.page == .launcher,model.launcherIsFullscreen else{return}
        if launcherOpening{launcherOpenStableFrame=nil;scheduleLauncherOpening();return}
        hide(restorePrevious:false)
    }
    func applicationDidHide(_ notification:Notification){
        traceLauncher("application_hidden")
        if isShowing,model.page == .launcher,model.launcherIsFullscreen{hide(restorePrevious:false)}
    }
    func applicationDidChangeScreenParameters(_ notification:Notification){
        traceLauncher("screen_parameters")
        if isShowing,model.page == .windows{resizePanel();return}
        guard isShowing,model.page == .launcher,model.launcherIsFullscreen else{return}
        if launcherOpening{
            // The state machine validates the live selected display after
            // activation. A stale pre-activation NSScreen is not authoritative.
            launcherOpenStableFrame=nil;scheduleLauncherOpening();return
        }
        guard launcherPhase == .visible,let scope=panel?.launcherFrameScope else{return}
        // A genuine disconnect cannot be retargeted to another screen.
        guard NSScreen.screens.contains(where:{displayNumber($0)==scope.displayID}) else{
            traceLauncher("screen_disconnected");hide(restorePrevious:false);return
        }
        // Coalesce a burst of post-activation notifications; validate the
        // live geometry once, never reposition a raised panel on scroll.
        guard !launcherGeometryCheckPending else{return}
        launcherGeometryCheckPending=true
        let generation=launcherOpenGeneration
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12){[weak self] in
            guard let self,self.launcherOpenGeneration==generation,self.launcherPhase == .visible else{return}
            self.launcherGeometryCheckPending=false
            guard let scope=self.panel?.launcherFrameScope,
                  let current=NSScreen.screens.first(where:{displayNumber($0)==scope.displayID}),
                  current.frame==scope.displayFrame,
                  self.model.launcherDisplayArea.frame(display:current.frame,visible:current.visibleFrame,coverMenuBar:true)==scope.target else{
                self.traceLauncher("screen_geometry_changed");self.hide(restorePrevious:false);return
            }
            self.display=current
        }
    }
    func applicationDidBecomeActive(_ notification:Notification){
        traceLauncher("application_became_active")
        scheduleLauncherOpening()
        guard !fixture else{return}
        let returned=awaitingPermissionReturn
        awaitingPermissionReturn=false
        // A normal switcher open is already fetching a fresh list; do not
        // redundantly scan it when its accessory panel becomes active.
        refreshPermissionState(reloadScoped:returned || (model.page == .settings && model.preferenceSection == .layouts))
        if isShowing,model.page == .settings,model.preferenceSection == .general {
            model.refreshLoginItem()
            schedulePermissionRefresh()
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool{show(.launcher);return true}
    func applicationWillTerminate(_ notification:Notification){
        permissionRefreshGeneration &+= 1
        if let permissionSessionObserver{NSWorkspace.shared.notificationCenter.removeObserver(permissionSessionObserver)}
        if let parked=parkedSettings{
            parkedSettings=nil;parked.window.delegate=nil;parked.window.orderOut(nil);parked.window.contentViewController=nil
        }
        hide(restorePrevious:false);keyboardGeneration &+= 1
        keys?.stop();commandTab?.stop();f4Monitor?.stop();removeMonitors();model.capture.stop();model.drag.stop()
    }
    private func renderFixture(to folder:URL){
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}catch{exit(2)}
        var ok=true
        let baseApps=model.apps
        let scenes:[(page:Page,section:PreferenceSection,name:String,keepOpen:Bool)]=[
            (.windows,.general,"windows",false),(.windows,.general,"windows-search",true),
            (.layout,.layouts,"layout",false),(.launcher,.launcher,"launcher",false),
            (.launcher,.launcher,"launcher-scroll",false),(.launcher,.launcher,"launcher-free-grid",false),(.launcher,.launcher,"launcher-folder",false),
            (.launcher,.launcher,"launcher-hidden",false),
            (.settings,.general,"settings",false),(.settings,.general,"settings-denied",false),
            (.settings,.general,"settings-dark",false),(.settings,.general,"settings-denied-dark",false),
            (.settings,.switcher,"switcher-shortcuts",false),(.settings,.snapping,"settings-shortcuts",false),(.settings,.filters,"filters",false),
            (.settings,.launcher,"launcher-settings",false),(.settings,.launcherBehavior,"launcher-behavior",false)]
        func render(_ index:Int){
            if index==scenes.count{print(ok ? "Synthetic surface renders: PASS":"Synthetic surface renders: FAIL");exit(ok ? 0:3)}
            let scene=scenes[index]
            model.apps=scene.name=="launcher-scroll" ? baseApps+(0..<90).map{AppEntry(path:"fixture:overflow-"+String($0),name:"QA "+String($0),bundleID:"demo.atlas")} : baseApps
            model.holdToSwitch = !scene.keepOpen
            if scene.page == .settings {model.preferenceSection=scene.section}
            model.trusted = !scene.name.contains("denied");model.screenGranted = model.trusted
            model.switcherShortcut=scene.name=="switcher-shortcuts" ? .command:.option
            model.commandTabReady=false
            model.launcherFreePlacement=scene.name=="launcher-free-grid"
            show(scene.page)
            if scene.name=="windows-search"{model.beginSwitcherSearch()}
            panel?.appearance=scene.name.contains("dark") ? NSAppearance(named:.darkAqua) :
                (scene.section == .general && scene.page == .settings ? NSAppearance(named:.aqua):nil)
            if scene.name=="launcher-free-grid"{
                if let id=model.launchItems.first?.id,let vacancy=model.freeGridCells.first(where:{$0.item==nil})?.index{
                    model.moveFreeItem(id,to:vacancy)
                }
            }
            if scene.name=="launcher-hidden"{
                model.organizer.hidden=Set(model.apps.prefix(3).map(\.id))
                model.setHiddenLauncher(true)
            }
            if scene.name=="launcher-folder"{
                let title=L("Applications","Программы")
                for app in model.apps.prefix(10){model.organizer.folders[app.id]=title}
                model.selectedFolder=title;model.resetLauncherPosition()
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.65){
                guard let panel=self.panel,let view=panel.contentView else{ok=false;render(index+1);return}
                panel.displayIfNeeded();view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bounds=view.bounds
                if let rep=view.bitmapImageRepForCachingDisplay(in:bounds){
                    view.cacheDisplay(in:bounds,to:rep)
                    if scene.name=="launcher-scroll"{
                        // This overflow fixture has a saturated desktop image.
                        // A legacy opaque white track covers most of the right
                        // edge. Sample centrally along that edge (away from
                        // the search field/corners), independent of scale.
                        let w=rep.pixelsWide,h=rep.pixelsHigh
                        var sampled=0,neutralBright=0
                        if w>16,h>32 {
                            for x in (w-8)..<(w-2){
                                for y in stride(from:h*15/100,to:h*85/100,by:4){
                                    if let c=rep.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB){
                                        let lo=min(c.redComponent,min(c.greenComponent,c.blueComponent))
                                        let hi=max(c.redComponent,max(c.greenComponent,c.blueComponent))
                                        sampled+=1
                                        if lo>0.86,hi-lo<0.08 {neutralBright+=1}
                                    }
                                }
                            }
                        }
                        let noOpaqueTrack=sampled>100 && Double(neutralBright)/Double(sampled)<0.20
                        print("Launcher overflow right-edge opaque white track: \(noOpaqueTrack ? "PASS":"FAIL") (\(neutralBright)/\(sampled) bright neutral pixels)")
                        if !noOpaqueTrack{ok=false}
                    }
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

#if ATLAS_LAUNCHER_QA
// This code is compiled only into the disposable hosted launcher fixture.
// Public Quartz session event observation is optional; it records only the
// three tagged synthetic mouse event types and never unrelated input.
private final class LauncherHIDWitness{
    let tag:Int64
    private(set) var down=0,drag=0,up=0
    private(set) var disabled=false
    private var port:CFMachPort?
    private var source:CFRunLoopSource?
    init(tag:Int64){self.tag=tag}
    deinit{stop()}
    func start()->Bool{
        guard CGPreflightListenEventAccess() else{return false}
        let types:[CGEventType]=[.leftMouseDown,.leftMouseDragged,.leftMouseUp]
        let mask=types.reduce(CGEventMask(0)){$0 | (CGEventMask(1)<<$1.rawValue)}
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.listenOnly,
            eventsOfInterest:mask,callback:{_,type,event,context in
                guard let context else{return Unmanaged.passUnretained(event)}
                let witness=Unmanaged<LauncherHIDWitness>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput{witness.disabled=true}
                if event.getIntegerValueField(.eventSourceUserData)==witness.tag{
                    switch type{
                    case .leftMouseDown:witness.down+=1
                    case .leftMouseDragged:witness.drag+=1
                    case .leftMouseUp:witness.up+=1
                    default:break
                    }
                }
                return Unmanaged.passUnretained(event)
            },userInfo:Unmanaged.passUnretained(self).toOpaque()) else{return false}
        guard let runSource=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0) else{CFMachPortInvalidate(tap);return false}
        port=tap;source=runSource
        CFRunLoopAddSource(CFRunLoopGetMain(),runSource,.commonModes)
        CGEvent.tapEnable(tap:tap,enable:true)
        if !CGEvent.tapIsEnabled(tap:tap){stop();return false}
        return true
    }
    func stop(){
        if let source{CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes)}
        if let port{CGEvent.tapEnable(tap:port,enable:false);CFMachPortInvalidate(port)}
        source=nil;port=nil
    }
}

private struct LauncherHIDDriveResult:Sendable{
    var outcome="not_started",cleanup="none"
    var initialPathOwned=false,cursorVerified=false,observedButtonDown=false,observedButtonReleased=false
    var postedMove=0,postedDown=0,postedDrag=0,postedUp=0
    var json:[String:Any]{[
        "driveOutcome":outcome,"cleanup":cleanup,"initialPathOwned":initialPathOwned,
        "cursorVerified":cursorVerified,"observedButtonDown":observedButtonDown,
        "observedButtonReleased":observedButtonReleased,
        "postedMove":postedMove,"postedDown":postedDown,"postedDrag":postedDrag,"postedUp":postedUp
    ]}
}
private enum LauncherHostedHID{
    static var permitted:Bool{
#if arch(arm64)
        let env=ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true",env["RUNNER_ENVIRONMENT"]=="github-hosted",
              env["ATLAS_LAUNCHER_HID_QA"]=="1",env["ATLAS_QA_FIXTURE"]=="1",env["ATLAS_LAUNCHER_QA"]=="1",
              Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher",
              Bundle.main.bundleURL.lastPathComponent=="AtlasPaneLauncher.app",
              let exactPath=env["ATLAS_LAUNCHER_FIXTURE_PATH"] else{return false}
        let bundle=Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let expected=URL(fileURLWithPath:exactPath).resolvingSymlinksInPath().standardizedFileURL.path
        let temp=FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        return bundle==expected && bundle.hasPrefix(temp.hasSuffix("/") ? temp:temp+"/")
#else
        return false
#endif
    }
    static func foreground(_ pid:pid_t)->Bool{
        NSWorkspace.shared.frontmostApplication?.processIdentifier==pid
    }
    // The WindowServer result is front-to-back. Only bounds/owner/number and
    // alpha are inspected, never other windows' names, images or contents.
    static func owns(_ points:[CGPoint],pid:pid_t,window:Int,strict:Bool)->Bool{
        guard foreground(pid),let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else{return false}
        func bounds(_ row:[String:Any])->CGRect?{
            guard let raw=row[kCGWindowBounds as String] as? NSDictionary else{return nil}
            return CGRect(dictionaryRepresentation:raw as CFDictionary)
        }
        guard let panel=rows.first(where:{
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==pid &&
            ($0[kCGWindowNumber as String] as? NSNumber)?.intValue==window
        }),let panelBounds=bounds(panel),points.allSatisfy({panelBounds.contains($0)}) else{return false}
        return points.allSatisfy{point in
            guard let top=rows.first(where:{row in
                guard let rect=bounds(row),rect.contains(point),!rect.isEmpty else{return false}
                return ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1)>0.01
            }),let owner=top[kCGWindowOwnerPID as String] as? NSNumber,
               let number=top[kCGWindowNumber as String] as? NSNumber else{return false}
            // Before pressing, the exact panel must be topmost. While the
            // drag is tracking, an overlay from the same fixture is allowed.
            return owner.int32Value==pid && (!strict || number.intValue==window)
        }
    }
    static func leftDown()->Bool{CGEventSource.buttonState(.combinedSessionState,button:.left)}
    static func drive(from:CGPoint,to:CGPoint,pid:pid_t,window:Int,tag:Int64)->LauncherHIDDriveResult{
        var result=LauncherHIDDriveResult()
        let path=(1...16).map{step->CGPoint in
            let t=CGFloat(step)/16
            return CGPoint(x:from.x+(to.x-from.x)*t,y:from.y+(to.y-from.y)*t)
        }
        guard permitted,pid==ProcessInfo.processInfo.processIdentifier,CGPreflightPostEventAccess(),
              !leftDown(),!CGEventSource.buttonState(.combinedSessionState,button:.right),
              !CGEventSource.buttonState(.combinedSessionState,button:.center),
              owns([from]+path,pid:pid,window:window,strict:true),
              let eventSource=CGEventSource(stateID:.combinedSessionState) else{
            result.outcome="host_or_initial_ownership_preflight";return result
        }
        result.initialPathOwned=true
        eventSource.userData=tag
        let deadline=ProcessInfo.processInfo.systemUptime+12
        func event(_ kind:CGEventType,_ point:CGPoint)->CGEvent?{
            guard let event=CGEvent(mouseEventSource:eventSource,mouseType:kind,mouseCursorPosition:point,mouseButton:.left) else{return nil}
            event.setIntegerValueField(.eventSourceUserData,value:tag)
            event.setIntegerValueField(.mouseEventClickState,value:kind == .mouseMoved ? 0:1)
            event.setDoubleValueField(.mouseEventPressure,value:(kind == .leftMouseDown || kind == .leftMouseDragged) ? 1:0)
            return event
        }
        guard let move=event(.mouseMoved,from),let down=event(.leftMouseDown,from),
              let up=event(.leftMouseUp,to) else{result.outcome="event_creation";return result}
        let tracked=path.compactMap{event(.leftMouseDragged,$0)}
        guard tracked.count==path.count else{result.outcome="path_creation";return result}
        // Move the cursor first so WindowServer establishes real mouse focus.
        // No mouse-down is allowed until it is observed at the intended point
        // and the complete route is independently proven to remain owned.
        move.post(tap:.cghidEventTap);result.postedMove=1
        Thread.sleep(forTimeInterval:0.22)
        guard ProcessInfo.processInfo.systemUptime<deadline,let pointer=CGEvent(source:nil)?.location,
              abs(pointer.x-from.x)<=3,abs(pointer.y-from.y)<=3,
              !leftDown(),owns([from]+path,pid:pid,window:window,strict:true) else{
            result.outcome="cursor_or_prepress_ownership";return result
        }
        result.cursorVerified=true
        var last=from
        down.post(tap:.cghidEventTap);result.postedDown=1
        Thread.sleep(forTimeInterval:0.23)
        result.observedButtonDown=leftDown()
        // Abort cleanup is only a release, not another click or gesture.
        // Route it through the session only at a still-owned point. If
        // foreground/safety has been lost, release only to this fixture PID.
        func abort(_ why:String)->LauncherHIDDriveResult{
            let release=event(.leftMouseUp,last) ?? up
            release.location=last
            if owns([last],pid:pid,window:window,strict:false){
                release.post(tap:.cghidEventTap);result.cleanup="owned_session_release"
            }else{release.postToPid(pid);result.cleanup="targeted_fixture_release"}
            Thread.sleep(forTimeInterval:0.12)
            result.observedButtonReleased = !leftDown()
            result.outcome=why;return result
        }
        for (index,point) in path.enumerated(){
            guard ProcessInfo.processInfo.systemUptime<deadline,
                  owns([point,to],pid:pid,window:window,strict:false) else{return abort("ownership_or_deadline_lost_during_drag")}
            tracked[index].post(tap:.cghidEventTap);last=point;result.postedDrag+=1
            Thread.sleep(forTimeInterval:0.065)
        }
        Thread.sleep(forTimeInterval:0.28)
        guard ProcessInfo.processInfo.systemUptime<deadline,
              owns([to],pid:pid,window:window,strict:false) else{return abort("ownership_or_deadline_lost_before_release")}
        up.post(tap:.cghidEventTap);result.postedUp=1
        Thread.sleep(forTimeInterval:0.30)
        result.observedButtonReleased = !leftDown()
        result.outcome=result.observedButtonReleased ? "posted_owned_hid_sequence":"button_release_not_observed"
        return result
    }
}

// Hosted-only test. Real SwiftUI/AppKit panels, bounded in-process input,
// and explicitly authorized HID injection on the disposable hosted fixture.
// synthetic catalog only. No own-device input, permission requests or apps launched.
@MainActor private extension AtlasController {
    func renderAdaptivePreferencesOnly(to folder:URL){
        let env=ProcessInfo.processInfo.environment
        guard fixture,Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher",
              env["GITHUB_ACTIONS"]=="true",env["RUNNER_ENVIRONMENT"]=="github-hosted" else{exit(4)}
        show(.settings)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8){[weak self] in
            guard let self,let settings=self.panel else{exit(4)}
            self.verifyAdaptivePreferences(settings,to:folder){report in
                do{
                    let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
                    try data.write(to:folder.appendingPathComponent("adaptive-report.json"),options:.atomic)
                    print(String(decoding:data,as:UTF8.self))
                }catch{exit(4)}
                exit(report["outcome"] as? String=="pass_native_preferences_resize_and_exclusions" ? 0:4)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+40){exit(4)}
    }
    // Programmatic frame changes exercise real AppKit resizing and actual
    // SwiftUI layout; they do not claim physical edge-drag delivery.
    func verifyAdaptivePreferences(_ settings:WorkspacePanel,to folder:URL,complete:@escaping([String:Any])->Void){
        var report:[String:Any]=["language":String((Locale.preferredLanguages.first ?? "").prefix(2))]
        var cases:[[String:Any]]=[]
        let oldFrame=settings.frame,oldAppearance=settings.appearance,oldSection=model.preferenceSection
        let oldApps=model.apps,oldWindows=model.windows,oldExcluded=model.excluded,oldQuery=model.query
        func finish(_ outcome:String){
            model.apps=oldApps;model.windows=oldWindows;model.excluded=oldExcluded;model.query=oldQuery
            model.preferenceSection=oldSection;settings.appearance=oldAppearance
            settings.setFrame(oldFrame,display:true)
            report["outcome"]=outcome;report["cases"]=cases;complete(report)
        }
        let hosting=settings.contentViewController as? NSHostingController<AnyView>
        let minimum=Self.preferenceContentMinimum
        func sizeValues(_ value:NSSize)->[Double]{[Double(value.width),Double(value.height)]}
        func rectValues(_ value:NSRect)->[Double]{[Double(value.minX),Double(value.minY),Double(value.width),Double(value.height)]}
        func minimumAndLevelValid()->Bool{
            hosting?.sizingOptions == [.minSize] && settings.contentMinSize==minimum &&
                settings.level == .normal && !settings.isFloatingPanel
        }
        let checks:[String:Bool]=["fixture":fixture,"ownedPanel":settings===panel,"visible":settings.isVisible,
            "key":settings.isKeyWindow,"resizable":settings.styleMask.contains(.resizable),
            "titled":settings.styleMask.contains(.titled),"hostingController":hosting != nil,
            "minimumSizingOnly":hosting?.sizingOptions == [.minSize],"contentMinimum":settings.contentMinSize==minimum,
            "normalLevel":settings.level == .normal,"notFloating":!settings.isFloatingPanel,"screenPresent":settings.screen != nil]
        report["nativeResizeConfiguration"]=["checks":checks,"styleMask":Int(settings.styleMask.rawValue),
            "level":settings.level.rawValue,"contentMinSize":sizeValues(settings.contentMinSize),
            "frameMinSize":sizeValues(settings.minSize),"hostingSizingOptions":hosting.map{Int($0.sizingOptions.rawValue)} ?? -1,
            "initialFrame":rectValues(settings.frame)] as [String:Any]
        guard checks.values.allSatisfy({$0}),let screen=settings.screen else{finish("fail_native_resize_configuration");return}
        report["nativeResizableConfiguration"]=true
        let visible=screen.visibleFrame
        let wide=NSSize(width:min(1100,visible.width-32),height:min(680,visible.height-32))
        let narrow=NSSize(width:640,height:460)
        guard wide.width-narrow.width>=160,wide.height>=narrow.height,visible.contains(CGRect(origin:visible.origin,size:narrow)) else{
            finish("fail_host_display_too_small");return
        }
        // Real model filtering with only invented entries. No installed-app
        // chooser or native files are accessed by this disposable test.
        let sample=AppEntry(path:"fixture:preference-qa",name:L("Long application name for the exclusion settings","Очень длинное название приложения для проверки исключений"),
                            bundleID:"demo.preferences.excluded")
        let sampleWindow=WindowEntry(app:nil,element:nil,appName:sample.name,bundleID:sample.bundleID,title:"QA",frame:nil)
        model.apps=oldApps+[sample];model.windows=oldWindows+[sampleWindow];model.query=""
        model.excluded="Safari, unknown.legacy.preference"
        model.addWindowExclusion(sample)
        let added=model.windowExclusions.contains(where:{$0.token==sample.bundleID && $0.app==sample})
        let excluded = !model.filtered.contains(where:{$0.id==sampleWindow.id})
        if let rule=model.windowExclusions.first(where:{$0.token==sample.bundleID}){model.removeWindowExclusion(rule)}
        let removed=model.filtered.contains(where:{$0.id==sampleWindow.id})
        model.addWindowExclusion(sample)
        report["exclusionAddRemoveAndLegacy"]=added && excluded && removed &&
            model.windowExclusions.contains(where:{$0.token=="unknown.legacy.preference"}) &&
            model.windowExclusions.contains(where:{$0.token=="Safari"})
        guard report["exclusionAddRemoveAndLegacy"] as? Bool==true else{finish("fail_exclusion_model");return}

        let sections=PreferenceSection.allCases
        let appearances:[(name:String,value:NSAppearance.Name)]=[("light",.aqua),("dark",.darkAqua)]
        let sizes:[(name:String,value:NSSize)]=[("compact",narrow),("wide",wide)]
        let work=appearances.flatMap{appearance in sections.flatMap{section in sizes.map{(appearance,section,$0)}}}
        var widths:[String:CGFloat]=[:]
        func horizontalInside(_ inner:CGRect,_ outer:CGRect)->Bool{
            inner.width>0 && inner.minX>=outer.minX-2 && inner.maxX<=outer.maxX+2
        }
        func run(_ index:Int){
            if index==work.count{
                report["adaptedAllSections"]=cases.count==32
                finish(cases.count==32 ? "pass_native_preferences_resize_and_exclusions":"fail_missing_resize_cases");return
            }
            guard settings===self.panel,settings.isVisible,settings.isKeyWindow,let view=settings.contentView else{
                finish("fail_owned_preferences_lost");return
            }
            let (appearance,section,size)=work[index]
            settings.appearance=NSAppearance(named:appearance.value)
            self.model.preferenceSection=section
            let target=NSRect(x:visible.midX-size.value.width/2,y:visible.midY-size.value.height/2,
                              width:size.value.width,height:size.value.height)
            settings.setFrame(target,display:true)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.40){
                settings.displayIfNeeded();view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let rects=self.model.qaPreferenceRects
                guard let root=rects["root"],let side=rects["sidebar"],let viewport=rects["viewport"],
                      let content=rects["content."+section.rawValue] else{
                    finish("fail_missing_preference_geometry_"+section.rawValue);return
                }
                let actual=settings.frame
                let constraintsStable=minimumAndLevelValid()
                let fits=constraintsStable && abs(actual.width-target.width)<2 && abs(actual.height-target.height)<2 &&
                    abs(root.width-view.bounds.width)<3 && abs(root.height-view.bounds.height)<3 &&
                    horizontalInside(side,root) && horizontalInside(viewport,root) &&
                    side.maxX<=viewport.minX+2 && horizontalInside(content,viewport) &&
                    content.width>=viewport.width-64 && content.height>0
                let appearanceOK=settings.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua])==appearance.value
                let key=appearance.name+"."+section.rawValue
                var changed=true
                if size.name=="compact"{widths[key]=content.width}
                else{changed=content.width-(widths[key] ?? content.width)>100}
                var exclusionsOK=true
                if section == .filters {
                    if let list=rects["exclusions.list"],let row=rects["exclusions.row."+sample.bundleID],
                       let remove=rects["exclusions.remove."+sample.bundleID],let add=rects["exclusions.add"]{
                        exclusionsOK=horizontalInside(list,content) && horizontalInside(row,list) &&
                            horizontalInside(remove,row) && horizontalInside(add,content) && remove.width>8 && add.width>20
                    }else{exclusionsOK=false}
                }
                cases.append(["appearance":appearance.name,"section":section.rawValue,"size":size.name,
                              "frameWidth":Double(actual.width),"frameHeight":Double(actual.height),
                              "viewportWidth":Double(viewport.width),"contentWidth":Double(content.width),
                              "targetFrame":rectValues(target),"actualFrame":rectValues(actual),"hostingBounds":rectValues(view.bounds),
                              "rootRect":rectValues(root),"sidebarRect":rectValues(side),"viewportRect":rectValues(viewport),
                              "contentRect":rectValues(content),"contentMinSize":sizeValues(settings.contentMinSize),
                              "constraintsStable":constraintsStable,"fits":fits,"appearanceMatched":appearanceOK,
                              "widthAdapted":changed,"exclusionControlsFit":exclusionsOK])
                guard fits,appearanceOK,changed,exclusionsOK else{
                    finish("fail_adaptive_preference_geometry_"+key+"."+size.name);return
                }
                if section == .general || section == .filters{
                    let bounds=view.bounds
                    guard let rep=view.bitmapImageRepForCachingDisplay(in:bounds) else{finish("fail_preference_bitmap");return}
                    view.cacheDisplay(in:bounds,to:rep)
                    guard let png=rep.representation(using:.png,properties:[:]),png.count>4096 else{finish("fail_preference_png");return}
                    do{
                        try png.write(to:folder.appendingPathComponent("preferences-"+appearance.name+"-"+section.rawValue+"-"+size.name+".png"),options:.atomic)
                    }catch{finish("fail_preference_png_write");return}
                }
                run(index+1)
            }
        }
        run(0)
    }
    // Actual focused recorder control and actual Carbon registration on the
    // disposable hosted fixture. No user text or global recording monitor.
    func verifyEditableShortcutRecorder(_ settings:WorkspacePanel,complete:@escaping([String:Any])->Void){
        var result:[String:Any]=[:]
        let savedSection=model.preferenceSection,original=model.shortcutProfile
        let pid=ProcessInfo.processInfo.processIdentifier
        func owns()->Bool{
            fixture && Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher" && LauncherHostedHID.permitted &&
            settings===panel && settings.isVisible && settings.isKeyWindow && NSApp.isActive &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier==pid
        }
        func finish(_ outcome:String){
            model.cancelShortcutRecording();model.resetCustomShortcuts();model.preferenceSection=savedSection
            result["outcome"]=outcome;complete(result)
        }
        func find(_ view:NSView)->ShortcutRecorderControl?{
            if let capture=view as? ShortcutRecorderControl{return capture}
            return view.subviews.lazy.compactMap{find($0)}.first
        }
        func send(_ code:UInt16,_ flags:NSEvent.ModifierFlags)->Bool{
            guard owns(),let root=settings.contentView,let capture=find(root),settings.firstResponder===capture,
                  let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,
                      windowNumber:settings.windowNumber,context:nil,characters:"",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code) else{return false}
            NSApp.sendEvent(event);return true
        }
        guard owns(),original==ShortcutProfile() else{finish("fail_recorder_fixture_owner");return}
        model.preferenceSection = .snapping
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){
            guard owns() else{finish("fail_recorder_owner_before_recording");return}
            self.model.beginShortcutRecording(.launcher)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.42){
                result["focusedRecorder"]=settings.firstResponder is ShortcutRecorderControl
                guard send(UInt16(kVK_LeftArrow),[.control,.option]) else{finish("fail_recorder_focus_or_event");return}
                result["actualDuplicateRejected"]=self.model.recordingShortcut == .launcher && self.model.shortcutProfile==original && !self.model.shortcutEditMessage.isEmpty
                guard result["actualDuplicateRejected"] as? Bool==true else{finish("fail_recorder_duplicate");return}
                let expected=ShortcutChord(key:UInt32(kVK_ANSI_J),modifiers:ShortcutChord.control|ShortcutChord.option|ShortcutChord.command|ShortcutChord.shift)
                guard send(UInt16(kVK_ANSI_J),[.control,.option,.command,.shift]) else{finish("fail_recorder_valid_event");return}
                result["actualChordRecorded"]=self.model.recordingShortcut==nil && self.model.shortcutProfile.binding(.launcher)==expected
                guard result["actualChordRecorded"] as? Bool==true else{finish("fail_recorder_binding");return}
                // Actual registered command uses the recorded physical chord; the
                // isolated test registers no other new global command.
                let hot=HotKeys{_ in}
                let conflicts=hot.start(shortcut:.option,profile:self.model.shortcutProfile,onlyAction:.launcher)
                result["actualCarbonRegistration"]=conflicts==0 && hot.registered==Set([.launcher]);hot.stop()
                guard result["actualCarbonRegistration"] as? Bool==true else{finish("fail_recorded_shortcut_registration");return}
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25){
                    guard owns() else{finish("fail_recorder_owner_before_cancel");return}
                    self.model.beginShortcutRecording(.launcher)
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.42){
                        guard send(UInt16(kVK_Escape),[]) else{finish("fail_recorder_cancel_event");return}
                        result["actualEscapePreservedBinding"]=self.model.recordingShortcut==nil && self.model.shortcutProfile.binding(.launcher)==expected
                        self.model.clearShortcut(.launcher)
                        result["clearUnassigns"]=self.model.shortcutProfile.binding(.launcher)==nil
                        self.model.restoreShortcutDefault(.launcher)
                        result["defaultRestores"]=self.model.shortcutProfile==original
                        let pass=["focusedRecorder","actualDuplicateRejected","actualChordRecorded","actualCarbonRegistration","actualEscapePreservedBinding","clearUnassigns","defaultRestores"].allSatisfy{result[$0] as? Bool==true}
                        finish(pass ? "pass_owned_recorder_validation_and_registration":"fail_recorder_reset_or_cancel")
                    }
                }
            }
        }
    }
    // Owned native preferences, standard F4 on a disposable hosted runner,
    // and the production toggle function. Not a physical media-key test.
    func verifyPreferencesF4(_ settings:WorkspacePanel,complete:@escaping([String:Any])->Void){
        var result:[String:Any]=[:]
        let originalSection=model.preferenceSection
        let originalFrame=settings.frame
        var posts=0,callbacks=0,presses=0,unavailable=false
        var tap:F4LauncherMonitor?
        var hotkeys:HotKeys?
        func finish(_ outcome:String){
            result["postedPresses"]=posts;result["callbackPresses"]=callbacks;result["acceptedPresses"]=presses
            result["tapUnavailable"]=unavailable
            if let tap{result["tapEvents"]=tap.qaEvents}
            tap?.stop();hotkeys?.stop()
            model.launcherF4=false;model.preferenceSection=originalSection
            result["outcome"]=outcome;complete(result)
        }
        let pid=ProcessInfo.processInfo.processIdentifier
        func ownFront()->Bool{
            LauncherHostedHID.permitted && NSApp.isActive &&
            NSWorkspace.shared.frontmostApplication?.processIdentifier==pid && self.panel?.isKeyWindow==true
        }
        guard fixture,Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher",
              settings===panel,settings.isVisible,settings.isKeyWindow,ownFront(),
              settings.level == .normal,!settings.isFloatingPanel,!settings.hidesOnDeactivate else{
            finish("fail_initial_owned_preferences");return
        }
        model.preferenceSection = .launcherBehavior
        let host=NSWindow(contentRect:NSRect(x:settings.frame.midX-80,y:settings.frame.midY-60,width:160,height:120),
                          styleMask:[.titled,.closable],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false
        host.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25){
            result["focusLossPreservesWindow"]=host.isKeyWindow && !settings.isKeyWindow &&
                settings.isVisible && self.panel===settings && self.isShowing && self.model.page == .settings
            host.orderOut(nil);settings.makeKeyAndOrderFront(nil)
            guard result["focusLossPreservesWindow"] as? Bool==true else{finish("fail_focus_loss");return}
            self.show(.settings)
            result["reopenPreservesFrame"]=self.panel===settings && settings.frame==originalFrame
            self.model.launcherF4=true
            let onPress:()->Void={
                MainActor.assumeIsolated {
                    callbacks+=1
                    guard ownFront(),self.model.launcherF4 else{return}
                    presses+=1;self.toggleLauncher()
                }
            }
            let eventTap=F4LauncherMonitor(onPress:onPress,onUnavailable:{unavailable=true})
            if eventTap.start(){tap=eventTap;result["route"]="consuming_standard_F4"}
            else{
                let carbon=HotKeys{command in if command == .launcherF4{onPress()}}
                let conflicts=carbon.start(shortcut:.option,launcherF4:true,launcherF4Only:true)
                guard conflicts==0,carbon.registered==Set([Command.launcherF4]) else{finish("fail_standard_F4_registration");return}
                hotkeys=carbon;result["route"]="Carbon_standard_F4"
            }
            @MainActor func postF4()->Bool{
                guard ownFront(),CGPreflightPostEventAccess(),
                      !CGEventSource.keyState(.combinedSessionState,key:CGKeyCode(kVK_F4)),
                      let down=CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_F4),keyDown:true),
                      let up=CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(kVK_F4),keyDown:false) else{return false}
                down.flags=[];up.flags=[]
                // Each fixture injection is a distinct physical-style press,
                // not an autorepeat. No retry or substitute local callback.
                down.setIntegerValueField(.keyboardEventAutorepeat,value:0)
                let matchesPlain=F4LauncherMonitor.unmodifiedF4(down)
                down.flags=[.maskShift]
                let rejectsShift = !F4LauncherMonitor.unmodifiedF4(down)
                down.flags=[]
                result["matchesOnlyStandardF4"]=matchesPlain && rejectsShift
                guard matchesPlain,rejectsShift else{return false}
                posts+=1;down.post(tap:.cghidEventTap);up.post(tap:.cghidEventTap)
                return true
            }
            guard postF4() else{finish("fail_F4_post_preflight");return}
            let deadline=ProcessInfo.processInfo.systemUptime+3
            @MainActor func afterOpen(){
                // Wait for the first native launcher transition to settle,
                // not just the transient window becoming key. The second
                // press is still posted only once through the same route.
                let openSettled=self.model.page == .launcher && self.panel?.isKeyWindow==true &&
                    (!self.model.launcherIsFullscreen || (self.launcherPhase == .visible && self.launcherCoverActive))
                if ProcessInfo.processInfo.systemUptime<deadline,presses==0 || !openSettled{
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:afterOpen);return
                }
                result["opensOnce"]=posts==1 && callbacks==1 && presses==1 && openSettled
                result["firstLauncherSettled"]=openSettled
                result["parkedPreferencesVisible"]=self.parkedSettings?.window===settings && settings.isVisible &&
                    settings.frame==originalFrame && self.model.preferenceSection == .launcherBehavior
                guard !unavailable,result["opensOnce"] as? Bool==true,
                      result["parkedPreferencesVisible"] as? Bool==true,
                      postF4() else{finish("fail_F4_open_or_park");return}
                let closeDeadline=ProcessInfo.processInfo.systemUptime+3
                @MainActor func afterClose(){
                    // Await an actual delivered callback, not a second post.
                    // A missing event/ownership still fails the gate.
                    let restored=self.panel===settings && self.parkedSettings==nil && settings.isVisible &&
                        settings.isKeyWindow && self.isShowing && self.launcherPhase == .closed && !self.launcherCoverActive &&
                        settings.frame==originalFrame && self.model.page == .settings &&
                        self.model.preferenceSection == .launcherBehavior
                    if ProcessInfo.processInfo.systemUptime<closeDeadline,!unavailable,
                       callbacks<2 || (presses==2 && !restored){
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:afterClose);return
                    }
                    result["secondF4RestoresPreferences"]=posts==2 && callbacks==2 && presses==2 && restored
                    result["restoreState"]=["page":String(describing:self.model.page),"phase":String(describing:self.launcherPhase),
                        "sameWindow":self.panel===settings,"parkingCleared":self.parkedSettings==nil,"visible":settings.isVisible,
                        "key":settings.isKeyWindow,"showing":self.isShowing,"sameFrame":settings.frame==originalFrame,
                        "sameSection":self.model.preferenceSection == .launcherBehavior,"active":NSApp.isActive]
                    guard !unavailable,result["secondF4RestoresPreferences"] as? Bool==true else{
                        finish("fail_F4_toggle_or_restore");return
                    }
                    settings.performClose(nil)
                    result["explicitCloseReleasesSettings"]=self.panel==nil && self.surface==nil &&
                        self.parkedSettings==nil && !settings.isVisible && !self.isShowing
                    let pass=(result["reopenPreservesFrame"] as? Bool==true) &&
                        (result["explicitCloseReleasesSettings"] as? Bool==true)
                    finish(pass ? "pass_persistent_preferences_and_owned_standard_F4":"fail_settings_explicit_close")
                }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:afterClose)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:afterOpen)
        }
    }
    func renderLauncherFixture(to folder:URL){
        var report:[String:Any]=["schema":2,"scope":"actual_owned_panel_appkit_dispatch_hosted_hid_and_rendered_geometry_synthetic_catalog"]
        var finished=false,hostedDragActive=false
        var deferredFinish:String?
        var downs=0,ups=0,scrolls=0,drags=0
        var monitor:Any?
        func finish(_ outcome:String){
            guard !finished else{return}
            // Never exit while the worker may have a pressed mouse button.
            if hostedDragActive{deferredFinish=outcome;return}
            finished=true;report["outcome"]=outcome
            report["launcherLifecycleTrace"]=qaLauncherTrace
            if let monitor{NSEvent.removeMonitor(monitor)}
            hide(restorePrevious:false)
            do{
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
                try data.write(to:folder.appendingPathComponent("report.json"),options:.atomic)
                print(String(decoding:data,as:UTF8.self))
            }catch{exit(3)}
            exit(0)
        }
        report["hostedHIDPermitted"]=LauncherHostedHID.permitted
        guard LauncherHostedHID.permitted,Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher" else{
            finish("inconclusive_fixture_identity_or_isolated_host");return
        }
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.leftMouseDragged,.scrollWheel]){[weak self] event in
            MainActor.assumeIsolated{
                guard let self,let panel=self.panel,panel.isKeyWindow,
                      event.windowNumber==panel.windowNumber else{return event}
                switch event.type {
                case .leftMouseDown:downs+=1
                case .leftMouseUp:ups+=1
                case .leftMouseDragged:drags+=1
                case .scrollWheel:scrolls+=1
                default:break
                }
                return event
            }
        }
        guard monitor != nil else{finish("inconclusive_event_monitor");return}
        let folderOutputURL=folder
        let folderName="QA Folder"
        let entries=(0..<220).map{i in
            AppEntry(path:String(format:"fixture:%03d",i),name:String(format:"QA %03d",i),bundleID:"demo.atlas",
                     category:i==82 ? "public.app-category.productivity":i==83 ? "public.app-category.business":nil)
        }
        model.apps=entries
        var organizer=Organizer()
        organizer.folders=Dictionary(uniqueKeysWithValues:entries.prefix(80).map{($0.id,folderName)})
        model.organizer=organizer
        model.launcherFullscreen=true;model.launcherOnCursorScreen=false
        model.launcherPaged=true;model.columns=7;model.launcherRows=5
        model.launcherResumePolicy = .remember
        model.launcherBackdrop = .wallpaper
        model.dismiss={[weak self] in self?.hide()}
        model.dismissAfterActivation={[weak self] in self?.hide(restorePrevious:false)}
        let originalPresentation=NSApp.presentationOptions
        let folderID="launcher.item.folder:"+folderName
        func tileID(_ i:Int)->String{"launcher.item.app:"+entries[i].id}
        func settle(_ step:@escaping()->Void){
            let deadline=ProcessInfo.processInfo.systemUptime+2.4
            func afterLayout(){
                guard !finished else{return}
                if self.launcherOpening,ProcessInfo.processInfo.systemUptime<deadline{
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:afterLayout)
                }else{step()}
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8,execute:afterLayout)
        }
        func probe(_ action:String,_ id:String,_ label:String,_ completion:@escaping()->Void){
            guard !finished,isShowing,model.page == .launcher,let panel,panel.isVisible,panel.isKeyWindow,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier,
                  let view=panel.contentView,let root=model.qaLauncherRects["launcher.root"],
                  abs(root.width-view.bounds.width)<3,abs(root.height-view.bounds.height)<3,
                  let rect=model.qaLauncherRects[id],rect.width>1,rect.height>1 else{
                finish("inconclusive_rendered_control_"+label);return
            }
            let center=CGPoint(x:rect.midX,y:rect.midY)
            guard root.contains(center) else{finish("inconclusive_outside_root_"+label);return}
            if id.hasPrefix("launcher.item."){
                guard let scroll=model.qaLauncherRects["launcher.scroll"],scroll.contains(center) else{
                    finish("inconclusive_outside_scroll_"+label);return
                }
            }
            // Convert actual SwiftUI rendered center from top-left coordinates
            // to AppKit window coordinates.
            let local=CGPoint(x:view.bounds.minX+center.x-root.minX,
                y:view.isFlipped ? view.bounds.minY+center.y-root.minY : view.bounds.maxY-(center.y-root.minY))
            let windowPoint=view.convert(local,to:nil)
            guard view.bounds.contains(local),view.hitTest(local) != nil else{
                finish("inconclusive_owned_view_hit_"+label);return
            }
            let before=(downs,ups,scrolls)
            report[label]=["id":id,"frame":[Double(rect.minX),Double(rect.minY),Double(rect.width),Double(rect.height)],
                           "renderedVisible":true,"ownedKeyPanel":true,"action":action]
            if action=="press"{
                let now=ProcessInfo.processInfo.systemUptime
                guard let down=NSEvent.mouseEvent(with:.leftMouseDown,location:windowPoint,modifierFlags:[],timestamp:now,
                    windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1),
                      let up=NSEvent.mouseEvent(with:.leftMouseUp,location:windowPoint,modifierFlags:[],timestamp:now+0.04,
                    windowNumber:panel.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:0),
                      down.windowNumber==panel.windowNumber,up.windowNumber==panel.windowNumber else{
                    finish("inconclusive_pointer_create");return
                }
                // In-process actual AppKit dispatch, not WindowServer input.
                NSApp.sendEvent(down)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.06){
                    guard !finished,panel.isKeyWindow else{return}
                    NSApp.sendEvent(up)
                }
            }else if action=="scroll"{
                // An in-process NSEvent constructed from CGEvent has no
                // WindowServer window number on this runner. Route the
                // actual scroll to this disposable fixture's own PID, then
                // require the local monitor to confirm the owned key panel.
                let screenPoint=panel.convertPoint(toScreen:windowPoint)
                guard CGPreflightPostEventAccess(),let primary=NSScreen.screens.first,
                      let cg=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:-780,wheel2:0,wheel3:0) else{
                    finish("inconclusive_scroll_preflight_or_create");return
                }
                cg.location=CGPoint(x:screenPoint.x,y:primary.frame.maxY-screenPoint.y)
                report["scrollDispatch"]="targeted_coregraphics_owned_process"
                cg.postToPid(ProcessInfo.processInfo.processIdentifier)
            }
            settle{
                let delivered=action=="press" ? downs>before.0 && ups>before.1 : action=="scroll" ? scrolls>before.2:true
                if var evidence=report[label] as? [String:Any]{
                    evidence["deliveredOwnedPanel"]=delivered
                    report[label]=evidence
                }
                guard delivered else{finish("inconclusive_targeted_event_not_delivered_"+label);return}
                completion()
            }
        }
        func dragProbe(_ source:String,_ target:String,targetX:CGFloat,label:String,_ completion:@escaping()->Void){
            guard LauncherHostedHID.permitted,!finished,isShowing,model.page == .launcher,let panel,panel.isVisible,panel.isKeyWindow,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier,
                  let view=panel.contentView,let root=model.qaLauncherRects["launcher.root"],
                  abs(root.width-view.bounds.width)<3,abs(root.height-view.bounds.height)<3,
                  let scroll=model.qaLauncherRects["launcher.scroll"],let from=model.qaLauncherRects[source],let to=model.qaLauncherRects[target],
                  from.width>1,from.height>1,to.width>1,to.height>1,
                  CGPreflightPostEventAccess(),let primary=NSScreen.screens.first else{
                finish("inconclusive_owned_drag_preflight_"+label);return
            }
            let start=CGPoint(x:from.midX,y:from.midY),end=CGPoint(x:to.minX+targetX*to.width,y:to.midY)
            let folderExit=target=="launcher.folder.move-out"
            guard scroll.contains(start),(folderExit ? !scroll.contains(end):scroll.contains(end)),root.contains(start),root.contains(end) else{
                finish("inconclusive_owned_drag_target_"+label);return
            }
            func quartz(_ p:CGPoint)->CGPoint?{
                let local=CGPoint(x:view.bounds.minX+p.x-root.minX,
                    y:view.isFlipped ? view.bounds.minY+p.y-root.minY:view.bounds.maxY-(p.y-root.minY))
                guard view.bounds.contains(local),view.hitTest(local) != nil else{return nil}
                let screen=panel.convertPoint(toScreen:view.convert(local,to:nil))
                return CGPoint(x:screen.x,y:primary.frame.maxY-screen.y)
            }
            guard let fromPoint=quartz(start),let toPoint=quartz(end) else{
                finish("inconclusive_owned_drag_events_"+label);return
            }
            let pid=ProcessInfo.processInfo.processIdentifier,number=panel.windowNumber,before=(downs,drags,ups)
            let topmost=LauncherHostedHID.owns([fromPoint,toPoint],pid:pid,window:number,strict:true)
            report[label]=["source":source,"target":target,"targetX":Double(targetX),
                           "action":"hosted_owned_hid_pointer_drag","ownedKeyPanel":true,
                           "sourceAndTargetPanelTopmost":topmost]
            guard topmost else{finish("inconclusive_owned_drag_topmost_"+label);return}
            model.qaLauncherPointerDrop=[:]
            let tag=Int64.random(in:100_000...(Int64.max-1))
            let witness=LauncherHIDWitness(tag:tag),witnessActive=witness.start()
            if var evidence=report[label] as? [String:Any]{
                evidence["taggedWitnessAvailable"]=witnessActive;report[label]=evidence
            }
            // Make all CGEvents on the worker, not by moving AppKit or
            // non-Sendable CGEvents across actor boundaries. The native drag
            // tracking loop runs normally on the main thread.
            hostedDragActive=true
            DispatchQueue.global(qos:.userInitiated).async{
                let result=LauncherHostedHID.drive(from:fromPoint,to:toPoint,pid:pid,window:number,tag:tag)
                DispatchQueue.main.async{
                    hostedDragActive=false
                    if let deferredFinish{witness.stop();finish(deferredFinish);return}
                    settle{
                        let localDown=downs-before.0,localDrag=drags-before.1,localUp=ups-before.2
                        let sessionDown=witness.down,sessionDrag=witness.drag,sessionUp=witness.up
                        let witnessComplete=witnessActive && !witness.disabled && sessionDown>0 && sessionDrag>0 && sessionUp>0
                        witness.stop()
                        // AppKit may consume the drag/up while tracking the
                        // native drag session. Require the exact owned panel
                        // to receive the down and prove drag/up either by its
                        // local monitor or the complete tagged session stream.
                        // The caller independently asserts actual UI mutation.
                        let panelRetained=self.panel===panel && panel.isKeyWindow && panel.isVisible &&
                            LauncherHostedHID.foreground(pid)
                        let delivered=result.outcome=="posted_owned_hid_sequence" && result.cursorVerified &&
                            result.initialPathOwned && result.observedButtonReleased && panelRetained &&
                            localDown>0 && (localDrag>0 || witnessComplete) && (localUp>0 || witnessComplete)
                        if var evidence=report[label] as? [String:Any]{
                            evidence.merge(result.json,uniquingKeysWith:{_,new in new})
                            evidence["localDown"]=localDown;evidence["localDrag"]=localDrag;evidence["localUp"]=localUp
                            evidence["taggedSessionDown"]=sessionDown;evidence["taggedSessionDrag"]=sessionDrag;evidence["taggedSessionUp"]=sessionUp
                            evidence["taggedWitnessComplete"]=witnessComplete
                            evidence["ownedPanelRetained"]=panelRetained;evidence["deliveredOwnedPanel"]=delivered
                            evidence["localPointerDrop"]=self.model.qaLauncherPointerDrop
                            report[label]=evidence
                        }
                        guard delivered else{
                            finish("inconclusive_hosted_hid_drag_delivery_"+label);return
                        }
                        let localDrop=self.model.qaLauncherPointerDrop
                        guard localDrop["gestureSource"] as? String == String(source.dropFirst("launcher.item.".count)),
                              localDrop["source"] as? String == String(source.dropFirst("launcher.item.".count)),
                              localDrop["target"] as? String == (folderExit ? "folder.move-out":String(target.dropFirst("launcher.item.".count))),
                              localDrop["accepted"] as? Bool == true else{
                            finish("fail_local_pointer_drop_"+label);return
                        }
                        completion()
                    }
                }
            }
        }
        func recreateLauncher(){
            hide(restorePrevious:false)
            show(.settings)
            // Recreate the actual hosting view, not just order the same panel in.
            model.qaLauncherRects.removeAll()
            show(.launcher)
        }
        func scrollGate(){
            hide(restorePrevious:false);show(.settings)
            model.launcherPaged=false;model.launcherResumePolicy = .remember
            model.qaLauncherRects.removeAll()
            show(.launcher)
            settle{
                let initial=self.model.launcherAnchor
                probe("scroll","launcher.scroll","actualScroll"){
                    let anchor=self.model.launcherAnchor
                    if let anchor{report["scrollAnchorAfterGesture"]=anchor}
                    if let initial{report["scrollInitialAnchor"]=initial}
                    guard let anchor,anchor != initial,
                          let index=self.model.launchItems.firstIndex(where:{$0.id==anchor}),index>=7 else{
                        finish("inconclusive_scroll_anchor_not_advanced");return
                    }
                    probe("visible","launcher.item."+anchor,"scrolledTileVisible"){
                        recreateLauncher()
                        settle{
                            guard self.model.launcherAnchor==anchor else{finish("fail_scroll_anchor_restoration");return}
                            probe("visible","launcher.item."+anchor,"restoredScrollTileVisible"){
                                keyboardEditGate()
                            }
                        }
                    }
                }
            }
        }
        func keyboardEditGate(){
            // Run after the existing pointer/scroll suite on a fresh synthetic
            // catalog. Send ordinary local key events only to our owned panel.
            var fresh=Organizer()
            let sample=Array(entries.prefix(16)),keyboardFolder="QA Keyboard"
            fresh.folders=[sample[0].id:keyboardFolder,sample[1].id:keyboardFolder]
            fresh.hidden=[sample[14].id,sample[15].id]
            self.model.apps=sample;self.model.organizer=fresh
            self.model.selectedFolder=nil;self.model.query="";self.model.launcherFreePlacement=false
            self.model.launcherPaged=true;self.model.columns=4;self.model.launcherRows=3
            self.model.launcherOrdering = .alphabetical;self.model.launcherFolderPlacement = .foldersFirst
            self.model.resetLauncherSelection(endEditing:true);self.model.resetLauncherPosition()
            recreateLauncher()
            func key(_ code:Int,flags:NSEvent.ModifierFlags=[],characters:String="")->Bool{
                guard !finished,let panel=self.panel,panel.isKeyWindow,self.model.page == .launcher,
                      let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                        timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,
                        characters:characters,charactersIgnoringModifiers:characters,isARepeat:false,keyCode:UInt16(code)) else{return false}
                NSApp.sendEvent(event);return true
            }
            settle{
                guard key(kVK_DownArrow),self.model.launcherFocusedID=="folder:"+keyboardFolder,
                      key(kVK_Return,characters:"\r"),self.model.selectedFolder==keyboardFolder else{finish("fail_keyboard_folder_open");return}
                settle{
                    guard key(kVK_DownArrow),self.model.launcherFocusedID=="app:"+sample[0].id,
                          key(kVK_RightArrow),self.model.launcherFocusedID=="app:"+sample[1].id,
                          key(kVK_Return,characters:"\r"),self.model.qaLauncherActivationID==sample[1].id,
                          key(kVK_Escape,characters:"\u{1B}"),self.model.selectedFolder==nil else{finish("fail_keyboard_folder_activation");return}
                    report["keyboardFolderAndActivation"]=true
                    settle{
                        probe("press","launcher.search","keyboardSearchField"){
                            guard let panel=self.panel,let editor=panel.firstResponder as? NSTextView,editor.isFieldEditor else{
                                finish("fail_keyboard_search_field");return
                            }
                            editor.selectAll(nil);editor.insertText("QA 013",replacementRange:editor.selectedRange())
                            settle{
                                guard self.model.query=="QA 013",self.model.launchItems.map(\.id)==["app:"+sample[13].id],
                                      key(kVK_DownArrow),self.model.launcherFocusedID=="app:"+sample[13].id,
                                      key(kVK_Return,characters:"\r"),self.model.qaLauncherActivationID==sample[13].id else{
                                    finish("fail_keyboard_search_activation");return
                                }
                                report["keyboardSearchActivation"]=true
                                probe("press","launcher.search.clear","keyboardClearSearch"){
                                    guard self.model.query.isEmpty else{finish("fail_keyboard_search_clear");return}
                                    testMultiSelection()
                                }
                            }
                        }
                    }
                }
            }
            func testMultiSelection(){
                        // Enter edit mode through its actual rendered button,
                        // then use keyboard focus/Enter for multiple apps.
                        probe("press","launcher.edit","keyboardEditButton"){
                            guard self.model.launcherEditing,key(kVK_DownArrow),
                                  key(kVK_RightArrow),self.model.launcherFocusedID=="app:"+sample[2].id,
                                  key(kVK_Return,characters:"\r"),key(kVK_RightArrow),
                                  self.model.launcherFocusedID=="app:"+sample[3].id,
                                  key(kVK_Return,characters:"\r"),
                                  self.model.launcherSelectedIDs==Set(["app:"+sample[2].id,"app:"+sample[3].id]) else{finish("fail_keyboard_multi_selection");return}
                            report["keyboardMultiSelection"]=true
                            settle{
                                if let view=self.panel?.contentView,let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds){
                                    view.cacheDisplay(in:view.bounds,to:bitmap)
                                    if let png=bitmap.representation(using:.png,properties:[:]){
                                        do{try FileManager.default.createDirectory(at:folderOutputURL,withIntermediateDirectories:true)
                                            try png.write(to:folderOutputURL.appendingPathComponent("launcher-keyboard-edit.png"),options:.atomic)
                                            report["keyboardEditCaptured"]=png.count>4096
                                        }catch{}
                                    }
                                }
                                guard report["keyboardEditCaptured"] as? Bool==true else{finish("fail_keyboard_edit_capture");return}
                                probe("press","launcher.edit.group","keyboardGroupAction"){
                                    guard let group=self.model.organizer.folders[sample[2].id],
                                          self.model.organizer.folders[sample[3].id]==group,
                                          self.model.launcherOrdering == .custom,self.model.launcherCanUndo else{finish("fail_keyboard_group");return}
                                    report["keyboardGroupActionAccepted"]=true
                                    probe("press","launcher.undo","keyboardUndoAction"){
                                        guard self.model.organizer==fresh,self.model.launcherOrdering == .alphabetical,
                                              !self.model.launcherCanUndo else{finish("fail_keyboard_undo");return}
                                        report["keyboardUndoExact"]=true
                                        guard key(kVK_Escape,characters:"\u{1B}"),!self.model.launcherEditing else{finish("fail_keyboard_finish_edit");return}
                                        // Paging: right from last app on page 1 must
                                        // reveal the first occupied tile on page 2.
                                        self.model.resetLauncherSelection();self.model.resetLauncherPosition()
                                        guard key(kVK_DownArrow) else{finish("fail_keyboard_paging_start");return}
                                        for _ in 0..<12{guard key(kVK_RightArrow) else{finish("fail_keyboard_paging_press");return}}
                                        guard self.model.launcherPage==1,self.model.launcherFocusedID=="app:"+sample[13].id else{finish("fail_keyboard_page_crossing");return}
                                        report["keyboardPageCrossing"]=true
                                        self.model.setHiddenLauncher(true)
                                        settle{
                                            probe("press","launcher.edit","keyboardHiddenEdit"){
                                                guard self.model.launcherEditing,key(kVK_DownArrow),key(kVK_Return,characters:"\r"),
                                                      key(kVK_RightArrow),key(kVK_Return,characters:"\r"),
                                                      self.model.launcherSelectedIDs==Set(["app:"+sample[14].id,"app:"+sample[15].id]) else{finish("fail_keyboard_hidden_selection");return}
                                                settle{
                                                    probe("press","launcher.edit.reveal","keyboardRevealAction"){
                                                        guard self.model.organizer.hidden.isEmpty,self.model.organizer.folders==fresh.folders else{finish("fail_keyboard_hidden_reveal");return}
                                                        report["keyboardHiddenReveal"]=true
                                                        report["keyboardEditOutcome"]="pass_owned_keyboard_selection_group_undo_pages_reveal"
                                                        finish("pass_paged_folder_and_scroll_resume")
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
            }
        }
        func sparseModeGate(_ folder:String){
            // Establish genuine gaps on our disposable catalog, then make an
            // actual edge drag from a partitioned automatic view to Custom.
            // Switching back to mixed must retain the unrelated folder slot.
            let folderKey="folder:"+folder,aKey="app:"+entries[84].id,bKey="app:"+entries[85].id
            model.organizer.freeSlots=[aKey:2,folderKey:5,bKey:8]
            model.launcherFreePlacement=true
            model.launcherFolderPlacement = .foldersFirst
            model.launcherOrdering = .alphabetical
            recreateLauncher()
            settle{
                guard !self.model.freePlacementActive,self.model.organizer.freeSlots==[aKey:2,folderKey:5,bKey:8] else{
                    finish("fail_sparse_mode_toggle_mutated_slots");return
                }
                dragProbe(tileID(85),tileID(84),targetX:0.12,label:"nativeSparseDenseReorder"){
                    guard self.model.launcherOrdering == .custom,self.model.launcherFolderPlacement == .foldersFirst,
                          self.model.organizer.freeSlots?[bKey]==2,self.model.organizer.freeSlots?[folderKey]==5,
                          self.model.organizer.freeSlots?[aKey]==8 else{finish("fail_sparse_dense_reorder");return}
                    self.model.launcherFolderPlacement = .mixed
                    settle{
                        let cells=self.model.freeGridCells
                        guard self.model.freePlacementActive,cells.count>8,cells[2].item?.id==bKey,
                              cells[5].item?.id==folderKey,cells[8].item?.id==aKey,
                              [0,1,3,4,6,7].allSatisfy({cells[$0].item==nil}) else{
                            finish("fail_sparse_mixed_gap_restoration");return
                        }
                        report["nativeSparseCrossModeReorder"]=true
                        probe("visible",tileID(85),"nativeSparseRestoredSource"){
                            probe("visible","launcher.item."+folderKey,"nativeSparseUnaffectedFolder"){
                                probe("visible",tileID(84),"nativeSparseRestoredTarget"){
                                    report["nativeSparseModeOutcome"]="pass_automatic_folders_first_drag_preserved_mixed_gaps"
                                    renameAndExtractGate(folder)
                                }
                            }
                        }
                    }
                }
            }
        }
        func renameAndExtractGate(_ folder:String){
            let renamed="QA Renamed Folder",oldID="folder:"+folder,newID="folder:"+renamed
            let priorAppearance=self.panel?.appearance
            let folderURL=folderOutputURL
            // Use the actual owned field editor's colors, resolved in the
            // panel appearance, against the control's explicit opaque native
            // textBackgroundColor. Save a small synthetic field screenshot.
            func contrast(_ editor:NSTextView,panel:WorkspacePanel,mode:String)->Double?{
                var ratio:Double?
                panel.effectiveAppearance.performAsCurrentDrawingAppearance{
                    guard let text=editor.textColor?.usingColorSpace(.deviceRGB),
                          let background=NSColor.textBackgroundColor.usingColorSpace(.deviceRGB) else{return}
                    func channel(_ v:CGFloat)->Double{
                        let x=Double(v)
                        return x<=0.04045 ? x/12.92:pow((x+0.055)/1.055,2.4)
                    }
                    func luminance(_ c:NSColor)->Double{
                        0.2126*channel(c.redComponent)+0.7152*channel(c.greenComponent)+0.0722*channel(c.blueComponent)
                    }
                    let a=luminance(text),b=luminance(background)
                    ratio=(max(a,b)+0.05)/(min(a,b)+0.05)
                }
                if let view=panel.contentView,let root=self.model.qaLauncherRects["launcher.root"],
                   let field=self.model.qaLauncherRects["launcher.folder.rename.field"] {
                    let rect=CGRect(x:view.bounds.minX+field.minX-root.minX,
                        y:view.isFlipped ? view.bounds.minY+field.minY-root.minY:view.bounds.maxY-(field.maxY-root.minY),
                        width:field.width,height:field.height).intersection(view.bounds)
                    if !rect.isEmpty,let rep=view.bitmapImageRepForCachingDisplay(in:rect){
                        view.cacheDisplay(in:rect,to:rep)
                        if let data=rep.representation(using:.png,properties:[:]){
                            do{try FileManager.default.createDirectory(at:folderURL,withIntermediateDirectories:true)
                                try data.write(to:folderURL.appendingPathComponent("folder-rename-"+mode+".png"),options:.atomic)}catch{}
                        }
                    }
                }
                return ratio
            }
            self.panel?.appearance=NSAppearance(named:.aqua)
            settle{
                probe("press","launcher.item."+oldID,"nativeOpenForRename"){
                    guard self.model.selectedFolder==folder else{finish("fail_open_for_rename");return}
                    probe("press","launcher.folder.rename","nativeRenameBegin"){
                        probe("press","launcher.folder.rename.field","nativeRenameField"){
                            guard let panel=self.panel,panel.isKeyWindow,self.model.selectedFolder==folder,
                                  let editor=panel.firstResponder as? NSTextView,editor.isFieldEditor,
                                  editor.string==folder,let light=contrast(editor,panel:panel,mode:"light"),light>=4.5 else{
                                finish("fail_folder_editor_light_contrast");return
                            }
                            report["nativeFolderRenameLightContrast"]=light
                            panel.appearance=NSAppearance(named:.darkAqua)
                            settle{
                                probe("press","launcher.folder.rename.field","nativeRenameDarkField"){
                                    guard panel===self.panel,panel.isKeyWindow,self.model.selectedFolder==folder,
                                          let editor=panel.firstResponder as? NSTextView,editor.isFieldEditor,
                                          editor.string==folder,let dark=contrast(editor,panel:panel,mode:"dark"),dark>=4.5 else{
                                        finish("fail_folder_editor_dark_contrast");return
                                    }
                                    report["nativeFolderRenameDarkContrast"]=dark
                                    // Type via the actual owned AppKit field editor of the
                                    // SwiftUI TextField. Never assign the model or test draft.
                                    editor.selectAll(nil);editor.insertText(renamed,replacementRange:editor.selectedRange())
                                    report["nativeFolderRenameFieldInput"]=editor.string==renamed
                                    guard editor.string==renamed else{finish("fail_folder_editor_input");return}
                                    probe("press","launcher.folder.rename.save","nativeRenameSave"){
                                        panel.appearance=priorAppearance
                                        guard self.model.selectedFolder==renamed,
                                              self.model.organizer.folders[entries[82].id]==renamed,
                                              self.model.organizer.folders[entries[83].id]==renamed,
                                              self.model.organizer.folders[entries[86].id]==renamed,
                                              self.model.organizer.rootOrder?.contains(oldID)==false,
                                              self.model.organizer.rootOrder?.contains(newID)==true,
                                              self.model.organizer.freeSlots?[oldID]==nil,
                                              self.model.organizer.freeSlots?[newID]==5 else{
                                            finish("fail_native_folder_rename");return
                                        }
                                        report["nativeFolderRenamePreservedSparse"]=true
                                        dragProbe(tileID(86),"launcher.folder.move-out",targetX:0.5,label:"nativeExtractFolderMember"){
                                            guard self.model.selectedFolder==nil,self.model.freePlacementActive,
                                                  self.model.organizer.folders[entries[86].id]==nil,
                                                  self.model.organizer.folders[entries[82].id]==renamed,
                                                  self.model.organizer.folders[entries[83].id]==renamed,
                                                  self.model.organizer.freeSlots?[newID]==5,
                                                  self.model.organizer.freeSlots?["app:"+entries[86].id]==6,
                                                  self.model.freeGridCells.count>6,
                                                  self.model.freeGridCells[5].item?.id==newID,
                                                  self.model.freeGridCells[6].item?.app?.id==entries[86].id else{
                                                finish("fail_native_folder_extract");return
                                            }
                                            probe("visible",tileID(86),"nativeExtractedAppVisible"){
                                                report["nativeFolderExtractPreservedSparse"]=true
                                                probe("press","launcher.item."+newID,"nativeOpenForDissolve"){
                                                    guard self.model.selectedFolder==renamed else{finish("fail_open_for_dissolve");return}
                                                    dragProbe(tileID(83),"launcher.folder.move-out",targetX:0.5,label:"nativeDissolveFolderMember"){
                                                        let survivor="app:"+entries[82].id,removed="app:"+entries[83].id
                                                        guard self.model.selectedFolder==nil,self.model.freePlacementActive,
                                                              !self.model.organizer.folders.values.contains(renamed),
                                                              self.model.organizer.rootOrder?.contains(newID)==false,
                                                              self.model.organizer.freeSlots?[newID]==nil,
                                                              self.model.organizer.freeSlots?[survivor]==5,
                                                              self.model.organizer.freeSlots?[removed]==7,
                                                              self.model.organizer.freeSlots?["app:"+entries[86].id]==6,
                                                              self.model.freeGridCells[5].item?.id==survivor,
                                                              self.model.freeGridCells[7].item?.id==removed else{
                                                            finish("fail_native_folder_dissolve");return
                                                        }
                                                        probe("visible",tileID(82),"nativeDissolvedSurvivorVisible"){
                                                            probe("visible",tileID(83),"nativeDissolvedExtractedVisible"){
                                                                report["nativeFolderDissolvedAtOne"]=true
                                                                self.model.launcherFreePlacement=false
                                                                scrollGate()
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        func sortingAndDragGate(){
            model.launcherFullscreen=true
            model.launcherOrdering = .alphabetical
            model.launcherFolderPlacement = .mixed
            recreateLauncher()
            settle{
                dragProbe(tileID(82),tileID(83),targetX:0.5,label:"nativeCreateFolder"){
                    guard let folder=self.model.organizer.folders[entries[82].id],
                          folder==L("Office","Офис"),
                          self.model.organizer.folders[entries[83].id]==folder,
                          self.model.launcherOrdering == .custom,
                          self.model.launchItems.contains(where:{$0.folder==folder && $0.members.count==2}) else{
                        finish("fail_native_create_folder");return
                    }
                    report["nativeFolderCreationAndAutoCustom"]=true
                    report["nativeFolderAutomaticName"]=folder
                    let created="launcher.item.folder:"+folder
                    dragProbe(tileID(86),created,targetX:0.5,label:"nativeJoinFolder"){
                        guard self.model.organizer.folders[entries[86].id]==folder,
                              self.model.launchItems.contains(where:{$0.folder==folder && $0.members.count==3}) else{
                            finish("fail_native_join_folder");return
                        }
                        report["nativeFolderJoin"]=true
                        dragProbe(tileID(85),tileID(84),targetX:0.12,label:"nativeEdgeReorder"){
                            let ids=self.model.launchItems.map(\.id)
                            guard let source=ids.firstIndex(of:"app:"+entries[85].id),let target=ids.firstIndex(of:"app:"+entries[84].id),
                                  source+1==target else{finish("fail_native_edge_reorder");return}
                            report["nativeEdgeReorderVerified"]=true
                            let saved=self.model.organizer.rootOrder
                            self.model.launcherOrdering = .alphabetical
                            let alphabetic=self.model.launchItems.map(\.id)
                            self.model.launcherOrdering = .usage
                            let usage=self.model.launchItems.map(\.id)
                            self.model.launcherOrdering = .custom
                            let restored=self.model.launchItems.map(\.id)==ids && self.model.organizer.rootOrder==saved
                            self.model.launcherFolderPlacement = .foldersFirst
                            let first=self.model.launchItems
                            let folderCount=first.filter{$0.folder != nil}.count
                            let partition=first.prefix(folderCount).allSatisfy{$0.folder != nil} && first.dropFirst(folderCount).allSatisfy{$0.app != nil}
                            self.model.launcherFolderPlacement = .mixed
                            report["sortModeReturnsCustomOrder"]=restored
                            report["zeroUsageAlphabeticalTie"]=usage==alphabetic
                            report["folderPlacementRoundTrip"]=partition && self.model.launchItems.map(\.id)==ids
                            guard restored,usage==alphabetic,partition,self.model.launchItems.map(\.id)==ids else{
                                finish("fail_sort_mode_roundtrip");return
                            }
                            report["nativeDragOutcome"]="pass_pointer_create_join_and_edge_reorder"
                            sparseModeGate(folder)
                        }
                    }
                }
            }
        }
        func hiddenGate(){
            model.launcherFullscreen=false
            model.organizer.hidden=[entries[80].id,entries[81].id]
            recreateLauncher()
            settle{
                guard let window=self.panel,let display=self.display,!self.model.launcherIsFullscreen,
                      window.frame.width<display.frame.width else{finish("fail_hidden_start_window_mode");return}
                probe("press","launcher.hidden.open","actualOpenHidden"){
                    guard self.model.showHidden,self.model.launcherIsFullscreen,!self.model.launcherFullscreen,
                          self.launcherCoverActive,let active=self.panel,let screen=self.display,
                          abs(active.frame.maxY-screen.frame.maxY)<1,
                          Set(self.model.launchItems.compactMap{$0.app?.id})==Set([entries[80].id,entries[81].id]),
                          self.model.launchItems.count==2 else{finish("fail_hidden_only_fullscreen");return}
                    report["hiddenOnlyFullscreen"]=true
                    probe("press","launcher.hidden.restore:"+entries[80].id,"actualRestoreHidden"){
                        guard !self.model.organizer.hidden.contains(entries[80].id),
                              self.model.launchItems.map(\.id)==["app:"+entries[81].id] else{finish("fail_hidden_restore");return}
                        probe("press","launcher.hidden.back","actualBackHidden"){
                            guard !self.model.showHidden,!self.model.launcherIsFullscreen,!self.launcherCoverActive,
                                  self.model.launchItems.contains(where:{$0.app?.id==entries[80].id}),
                                  !self.model.launchItems.contains(where:{$0.app?.id==entries[81].id}) else{finish("fail_hidden_back");return}
                            report["hiddenRestoreAndReturnToWindow"]=true
                            probe("press","launcher.hidden.open","actualReopenHidden"){
                                guard self.model.showHidden,let active=self.panel,active.isKeyWindow else{finish("fail_hidden_reopen");return}
                                let now=ProcessInfo.processInfo.systemUptime
                                guard let esc=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:now,
                                    windowNumber:active.windowNumber,context:nil,characters:"\u{1B}",charactersIgnoringModifiers:"\u{1B}",isARepeat:false,keyCode:UInt16(kVK_Escape)) else{
                                    finish("inconclusive_hidden_escape_event");return
                                }
                                NSApp.sendEvent(esc)
                                settle{
                                    guard !self.model.showHidden,!self.model.launcherIsFullscreen,self.isShowing else{finish("fail_hidden_escape");return}
                                    report["hiddenEscapeReturnedToLauncher"]=true
                                    report["hiddenOutcome"]="pass_hidden_only_restore_back_escape"
                                    sortingAndDragGate()
                                }
                            }
                        }
                    }
                }
            }
        }
        func resetGate(){
            model.launcherResumePolicy = .alwaysFirst
            recreateLauncher()
            settle{
                guard self.model.selectedFolder==nil,self.model.launcherPage==0 else{finish("fail_always_first");return}
                probe("visible",folderID,"alwaysFirstRestoredRoot"){
                    report["pagedFolderOutcome"]="pass_folder_page_and_reset"
                    hiddenGate()
                }
            }
        }
        // Actual native owner-panel lifecycle, separately from visual
        // compositor/real hardware scroll diagnostics. No global setting
        // mutation and no screenshot of any other application.
        show(.launcher)
        settle{
            guard let launcher=self.panel,let display=self.display else{finish("inconclusive_launcher_geometry");return}
            let work=display.visibleFrame,frame=launcher.frame
            let expected=self.model.launcherDisplayArea.frame(display:display.frame,visible:work,coverMenuBar:true)
            report["menuBarFrameCoversTop"]=abs(frame.maxY-display.frame.maxY)<1
            report["menuBarFrameExpected"]=abs(frame.minX-expected.minX)<1 && abs(frame.minY-expected.minY)<1 && abs(frame.width-expected.width)<1 && abs(frame.height-expected.height)<1
            report["menuBarScopedAboveMenuLevel"]=launcher.level==self.launcherCoverLevel && self.launcherCoverActive && self.launcherPhase == .visible && launcher.launcherFrameScope != nil
            report["menuBarOpeningCompleted"]=self.launcherPhase == .visible
            report["menuBarSelectedDisplayRetained"]=self.launcherSelectedDisplayID==displayNumber(display)
            report["menuBarExpectedLevel"]=self.launcherCoverLevel.rawValue
            report["menuBarObservedLevel"]=launcher.level.rawValue
            report["menuBarPanelVisible"]=launcher.isVisible
            report["menuBarPanelKey"]=launcher.isKeyWindow
            report["menuBarAppActive"]=NSApp.isActive
            report["presentationOptionsUnchanged"]=NSApp.presentationOptions==originalPresentation
            report["launcherFrame"]=[frame.minX,frame.minY,frame.width,frame.height]
            report["visibleFrame"]=[work.minX,work.minY,work.width,work.height]
            let frameSafe=NSScreen.screens.filter{$0.frame != display.frame}.allSatisfy{frame.intersection($0.frame).isEmpty}
            report["otherDisplaysNotCovered"]=frameSafe
            // WindowServer order is useful but not proof of transparent
            // material composition. Only inspect candidate system-layer
            // bounds, never capture or log the contents of other windows.
            if let rows=CGWindowListCopyWindowInfo(.optionOnScreenOnly,kCGNullWindowID) as? [[String:Any]],
               let index=rows.firstIndex(where:{($0[kCGWindowNumber as String] as? NSNumber)?.intValue==launcher.windowNumber}){
                let strip=WindowEngine.quartz(CGRect(x:display.frame.minX,y:display.frame.maxY-48,width:display.frame.width,height:48))
                let candidates=rows.enumerated().filter{_,row in
                    guard let layer=(row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                          layer >= NSWindow.Level.mainMenu.rawValue,layer <= NSWindow.Level.statusBar.rawValue,
                          let bounds=row[kCGWindowBounds as String] as? NSDictionary,
                          let rect=CGRect(dictionaryRepresentation:bounds as CFDictionary) else{return false}
                    return rect.height>1 && rect.height<80 && rect.intersection(strip).width>100
                }.map(\.offset)
                report["menuBarStackingOutcome"]=candidates.isEmpty ? "inconclusive_no_visible_menu_layers" :
                    (candidates.allSatisfy{$0>index} ? "native_launcher_above_detected_menu_layers_not_compositor":"fail_menu_layer_order")
            }else{report["menuBarStackingOutcome"]="inconclusive_owned_panel_missing"}
            guard (report["menuBarFrameCoversTop"] as? Bool == true),(report["menuBarFrameExpected"] as? Bool == true),
                  (report["menuBarScopedAboveMenuLevel"] as? Bool == true),
                  (report["menuBarSelectedDisplayRetained"] as? Bool == true),launcher.isVisible,launcher.isKeyWindow,NSApp.isActive,
                  (report["menuBarStackingOutcome"] as? String) != "fail_menu_layer_order",
                  NSApp.presentationOptions==originalPresentation,frameSafe else{finish("fail_menu_bar_scope");return}
            self.show(.settings)
            report["menuBarRestoredOnSettings"]=(!launcher.isVisible && launcher.level == .floating && launcher.launcherFrameScope==nil && self.model.page == .settings && NSApp.presentationOptions==originalPresentation)
            settle{
            guard let settings=self.panel else{finish("fail_settings_missing");return}
            self.verifyAdaptivePreferences(settings,to:folder){adaptive in
                report["adaptivePreferences"]=adaptive
                guard adaptive["outcome"] as? String=="pass_native_preferences_resize_and_exclusions" else{
                    finish("fail_adaptive_preferences_acceptance");return
                }
                self.verifyEditableShortcutRecorder(settings){shortcutEvidence in
                report["editableShortcutRecorder"]=shortcutEvidence
                guard shortcutEvidence["outcome"] as? String=="pass_owned_recorder_validation_and_registration" else{finish("fail_editable_shortcut_recorder");return}
                self.verifyPreferencesF4(settings){evidence in
                report["settingsF4"]=evidence
                guard evidence["outcome"] as? String=="pass_persistent_preferences_and_owned_standard_F4" else{
                    finish("fail_settings_F4_acceptance");return
                }
                self.show(.launcher)
                settle{
                guard let active=self.panel,active.isVisible,active.isKeyWindow else{finish("inconclusive_launcher_escape_panel");return}
                let now=ProcessInfo.processInfo.systemUptime
                if let esc=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:now,windowNumber:active.windowNumber,context:nil,characters:"\u{1B}",charactersIgnoringModifiers:"\u{1B}",isARepeat:false,keyCode:UInt16(kVK_Escape)){
                    NSApp.sendEvent(esc)
                }
                report["menuBarReleasedControllerOnEscape"]=self.panel==nil && self.surface==nil
                report["menuBarRestoredOnEscape"]=(!active.isVisible && active.level == .floating && active.launcherFrameScope==nil && !self.isShowing && NSApp.presentationOptions==originalPresentation)
                self.show(.launcher)
                settle{
                    guard let activated=self.panel,activated.isVisible,activated.isKeyWindow else{finish("inconclusive_launch_callback_panel");return}
                    self.model.dismissAfterActivation?()
                    report["menuBarReleasedControllerOnActivation"]=self.panel==nil && self.surface==nil
                    report["menuBarRestoredOnLaunchCallback"]=(!activated.isVisible && activated.level == .floating && activated.launcherFrameScope==nil && NSApp.presentationOptions==originalPresentation)
                    self.show(.launcher)
                    settle{
                        guard let resigned=self.panel,resigned.isVisible,resigned.isKeyWindow,NSApp.isActive else{finish("inconclusive_resign_panel");return}
                        // A stale notification must not dismiss an active launcher.
                        self.applicationDidResignActive(Notification(name:NSApplication.didResignActiveNotification,object:NSApp))
                        report["menuBarRetainedOnStaleResign"]=(resigned.isVisible && self.isShowing && NSApp.isActive)
                        // Exercise actual own-app hide/deactivation on the disposable
                        // runner, not an unrelated application's windows.
                        NSApp.hide(nil)
                        settle{
                            report["menuBarReleasedControllerOnHide"]=self.panel==nil && self.surface==nil
                            report["menuBarRestoredOnOwnAppHide"]=(!resigned.isVisible && resigned.level == .floating && resigned.launcherFrameScope==nil && !self.isShowing && NSApp.isHidden && NSApp.presentationOptions==originalPresentation)
                            report["menuBarAppInactiveAfterOwnHide"]=(!NSApp.isActive)
                            let lifecycle=["menuBarRestoredOnSettings","menuBarRestoredOnEscape","menuBarRestoredOnLaunchCallback","menuBarRetainedOnStaleResign","menuBarRestoredOnOwnAppHide"].allSatisfy{report[$0] as? Bool == true}
                            report["menuBarLifecycleOutcome"]=lifecycle ? "pass_owned_panel_geometry_and_dismissal_paths":"fail_owned_panel_dismissal_path"
                            guard lifecycle else{finish("fail_menu_bar_lifecycle");return}
                            NSApp.unhide(nil);self.show(.launcher)
                            settle{
                                probe("press",folderID,"actualFolderOpen"){
                                    guard self.model.selectedFolder==folderName,self.model.launcherPage==0 else{finish("fail_folder_open");return}
                                    probe("visible",tileID(0),"firstFolderPageVisible"){
                                        probe("press","launcher.next","actualNextPage"){
                                            guard self.model.launcherPage==1 else{finish("fail_next_page");return}
                                            probe("visible",tileID(35),"secondFolderPageVisible"){
                                                recreateLauncher()
                                                settle{
                                                    guard self.model.selectedFolder==folderName,self.model.launcherPage==1 else{finish("fail_folder_page_restore");return}
                                                    probe("visible",tileID(35),"restoredSecondFolderPageVisible"){
                                                        resetGate()
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            }
            }
            }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+145){finish("inconclusive_overall_watchdog")}
    }
}
#endif

#if ATLAS_SWITCH_QA
// Only compiled and run by the disposable hosted diagnostic. No system
// permissions are requested, no owner's apps or windows enumerated.
@MainActor private extension AtlasController {
    func switchFixtureFront(_ target:NSRunningApplication)->Bool {
        guard !target.isTerminated,let front=NSWorkspace.shared.frontmostApplication else{return false}
        return front.processIdentifier==target.processIdentifier && front.isEqual(target)
    }
    func switchFixtureOwnFront()->Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier
    }
    func postSwitchKey(_ code:Int,down:Bool,flags:CGEventFlags,modifier:Bool=false)->Bool {
        // Fail closed if the front app is not one of our two disposable processes.
        guard let target=switchTarget,switchFixtureFront(target) || switchFixtureOwnFront(),
              let event=CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(code),keyDown:down) else{return false}
        event.flags=flags
        if modifier {event.type = .flagsChanged}
        event.post(tap:.cghidEventTap)
        return true
    }
    func switchWait(_ seconds:Double,condition:@escaping()->Bool,completion:@escaping(Bool)->Void){
        let deadline=ProcessInfo.processInfo.systemUptime+seconds
        func step(){
            if switchFinished{return}
            if condition(){completion(true)}
            else if ProcessInfo.processInfo.systemUptime>=deadline{completion(false)}
            else{DispatchQueue.main.asyncAfter(deadline:.now()+0.05,execute:step)}
        }
        step()
    }
    func finishSwitchFixture(_ outcome:String,to folder:URL){
        guard !switchFinished else{return}
        switchFinished=true
        // Release only a key this fixture actually posted, while its own app
        // is still foreground. Do not inject input into any unrelated app.
        if switchModifierDown{_ = postSwitchKey(switchModifierKey,down:false,flags:[],modifier:true);switchModifierDown=false}
        keys?.stop();commandTab?.stop();removeMonitors();model.capture.stop()
        if let target=switchTarget,!target.isTerminated{_ = target.terminate()}
        if let end=ModeResourceSample.read(){switchPerfSamples.append(end)}
        if let metrics=ModeResourceSample.interval(switchPerfSamples){switchReport["modeResources"]=metrics}
        switchReport["outcome"]=outcome
        switchReport["globalShortcutPresses"]=switchPresses
        if switchMode == .option{switchReport["carbonPresses"]=switchPresses}
        switchReport["localTabEvents"]=switchLocalTabs
        switchReport["releaseCommits"]=switchReleases
        do{
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let data=try JSONSerialization.data(withJSONObject:switchReport,options:[.prettyPrinted,.sortedKeys])
            try data.write(to:folder.appendingPathComponent("report.json"),options:.atomic)
            print(String(decoding:data,as:UTF8.self))
        }catch{exit(3)}
        exit(0)
    }
    func runSwitcherSearchFixture(rows:[WindowEntry],target:WindowEntry,to folder:URL){
        let cols=SwitcherGrid.columns(count:rows.count,width:model.switcherGridWidth,style:model.switcherStyle,thumbnailPercent:model.switcherThumbnailPercent)
        switchReport["searchGridColumns"]=cols
        switchReport["searchGridRows"]=rows.count
        guard cols>=2,cols<rows.count,model.selected==target.id else{finishSwitchFixture("fail_search_grid_geometry",to:folder);return}
        func key(_ code:Int,flags:CGEventFlags)->Bool{
            postSwitchKey(code,down:true,flags:flags) && postSwitchKey(code,down:false,flags:flags)
        }
        let directions:[(SwitcherArrow,Int)]=[(.down,kVK_DownArrow),(.left,kVK_LeftArrow),(.right,kVK_RightArrow),(.up,kVK_UpArrow)]
        var expected=1
        var trace:[Int]=[]
        func searchHeld(){
            guard key(kVK_ANSI_B,flags:switchModifierFlags) else{finishSwitchFixture("fail_search_post_text",to:folder);return}
            switchWait(2,condition:{self.model.switcherSearchActive && self.model.query.lowercased()=="b" && self.model.filtered.map(\.id)==[target.id] && self.model.selected==target.id && !self.heldSwitch && self.switcherKeyboard.acceptsHeldText}){typed in
                self.switchReport["heldSearchTypedAndSelectedB"]=typed
                guard typed,self.postSwitchKey(self.switchModifierKey,down:false,flags:[],modifier:true) else{self.finishSwitchFixture("fail_search_held_text",to:folder);return}
                self.switchModifierDown=false
                self.switchWait(2,condition:{!self.switchMode.held(NSEvent.modifierFlags) && !self.switcherKeyboard.acceptsHeldText}){released in
                    let safe=released && self.isShowing && self.panel?.isKeyWindow==true && self.model.switcherSearchActive && self.model.selected==target.id && self.switchReleases==0 && self.switchReport["committedB"]==nil
                    self.switchReport["searchReleaseNoCommit"]=safe
                    guard safe,key(kVK_Escape,flags:[]) else{self.finishSwitchFixture("fail_search_release",to:folder);return}
                    self.switchWait(2,condition:{self.model.query.isEmpty && self.model.switcherSearchActive && self.isShowing}){cleared in
                        self.switchReport["escapeClearedQueryKeptPanel"]=cleared
                        guard cleared,key(kVK_Escape,flags:[]) else{self.finishSwitchFixture("fail_search_escape_clear",to:folder);return}
                        self.switchWait(2,condition:{!self.model.switcherSearchActive && self.isShowing && !self.heldSwitch}){left in
                            self.switchReport["escapeLeftSearchKeptPanel"]=left
                            guard left,key(kVK_ANSI_B,flags:[]) else{self.finishSwitchFixture("fail_search_escape_mode",to:folder);return}
                            self.switchWait(2,condition:{self.model.switcherSearchActive && self.model.query.lowercased()=="b" && self.model.filtered.map(\.id)==[target.id] && self.model.selected==target.id}){again in
                                self.switchReport["plainSearchTypedAgain"]=again
                                guard again,key(kVK_Return,flags:[]) else{self.finishSwitchFixture("fail_search_plain_text",to:folder);return}
                                // qaFocus independently verifies exact owned AX B.
                            }
                        }
                    }
                }
            }
        }
        func navigate(_ number:Int){
            guard number<directions.count else{
                switchReport["spatialTrace"]=trace;switchReport["spatialArrowDelivery"]=true;searchHeld();return
            }
            let (direction,code)=directions[number]
            let revision=self.model.switcherNavigationRevision
            guard let next=SwitcherSpatialNavigation.index(current:expected,direction:direction,count:rows.count,columns:cols),
                  key(code,flags:switchModifierFlags) else{finishSwitchFixture("fail_search_post_arrow",to:folder);return}
            if number==0,abs(next-expected)<=1{finishSwitchFixture("fail_search_not_spatial",to:folder);return}
            expected=next
            let expectedID=rows[next].id
            switchWait(2,condition:{self.model.selected==expectedID && self.model.switcherNavigationRevision != revision && self.isShowing && !self.model.switcherSearchActive}){matched in
                guard matched else{self.finishSwitchFixture("fail_spatial_arrow_selection",to:folder);return}
                trace.append(next);navigate(number+1)
            }
        }
        navigate(0)
    }
    func renderSwitchFixture(to folder:URL){
        switchMode=ProcessInfo.processInfo.environment["ATLAS_SWITCH_COMMAND"]=="1" ? .command:.option
        switchReport=["schema":2,"scope":"global_shortcut_open_visible_panel_modifier_release_exact_owned_target","axTrusted":WindowEngine.trusted,
                      "mode":switchSearchFixture ? "search":switchMode.rawValue,"canPost":CGPreflightPostEventAccess()]
        guard WindowEngine.trusted,CGPreflightPostEventAccess(),!switchMode.held(NSEvent.modifierFlags),
              let path=ProcessInfo.processInfo.environment["ATLAS_SWITCH_TARGET"] else{
            finishSwitchFixture("inconclusive_permission_or_modifier_preflight",to:folder);return
        }
        let executable=URL(fileURLWithPath:path).standardizedFileURL
        let bundle=executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.lastPathComponent=="AtlasPaneFocusTarget.app",Bundle(url:bundle)?.bundleIdentifier=="com.zel0th.AtlasPane.QAFocusTarget",
              executable.lastPathComponent=="AtlasPane" else{finishSwitchFixture("inconclusive_fixture_identity",to:folder);return}
        interactiveFixture=true
        model.holdToSwitch=true;model.switcherShortcut=switchMode;model.switcherStyle = .titles
        model.thumbnails.removeAll()
        // NSRunningApplication.launchDate is available only for apps
        // launched by LaunchServices. A raw Process helper is therefore
        // ineligible under production's strict process-identity guard.
        let config=NSWorkspace.OpenConfiguration()
        config.arguments=["--qa-focus-target"]
        config.environment=["ATLAS_FOCUS_QA":"1","PATH":"/usr/bin:/bin","HOME":NSHomeDirectory(),"TMPDIR":NSTemporaryDirectory()]
        config.createsNewApplicationInstance=true;config.allowsRunningApplicationSubstitution=false
        config.activates=true;config.promptsUserIfNeeded=false;config.addsToRecentItems=false
        NSWorkspace.shared.openApplication(at:bundle,configuration:config){[weak self] app,error in
            Task{@MainActor [weak self] in
                guard let self,!self.switchFinished else{return}
                guard error==nil,let app,!app.isTerminated,app.processIdentifier>0,
                      app.bundleIdentifier=="com.zel0th.AtlasPane.QAFocusTarget",
                      app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL==bundle.resolvingSymlinksInPath().standardizedFileURL else{
                    self.finishSwitchFixture("inconclusive_fixture_launchservices_identity",to:folder);return
                }
                self.switchTarget=app
                self.switchReport["launchServicesTarget"]=true
                self.switchWait(5,condition:{!app.isTerminated && app.launchDate != nil}){ready in
                    self.switchReport["targetLaunchDateVerified"]=ready
                    guard ready else{self.finishSwitchFixture("inconclusive_fixture_launchdate",to:folder);return}
                    self.runSwitchFixtureTarget(app,to:folder)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+32){[weak self] in self?.finishSwitchFixture("inconclusive_watchdog",to:folder)}
    }
    func runSwitchFixtureTarget(_ proc:NSRunningApplication,to folder:URL){
        let ax=AXUIElementCreateApplication(proc.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,0.12)
        var a:AXUIElement?,b:AXUIElement?,targetApp:NSRunningApplication?
        func discover()->Bool{
            guard !proc.isTerminated,let app=NSRunningApplication(processIdentifier:proc.processIdentifier),
                  app.isEqual(proc),app.launchDate != nil,app.launchDate==proc.launchDate,
                  app.bundleIdentifier=="com.zel0th.AtlasPane.QAFocusTarget",self.switchFixtureFront(proc),
                  let rows=AX.get(ax,kAXWindowsAttribute) as? [AXUIElement] else{return false}
            let own=rows.prefix(8).filter{w in var pid:pid_t=0;return AXUIElementGetPid(w,&pid) == .success && pid==proc.processIdentifier && AX.string(w,kAXRoleAttribute)==kAXWindowRole}
            let aa=own.filter{AX.string($0,kAXTitleAttribute)=="AtlasPane QA Window A"}
            let bb=own.filter{AX.string($0,kAXTitleAttribute)=="AtlasPane QA Window B"}
            guard aa.count==1,bb.count==1,!CFEqual(aa[0],bb[0]),
                  let focused=AX.element(ax,kAXFocusedWindowAttribute),CFEqual(focused,aa[0]) else{return false}
            a=aa[0];b=bb[0];targetApp=app;return true
        }
        switchWait(5,condition:discover){[weak self] ready in
            guard let self else{return}
            guard ready,let a,let b,let targetApp else{self.finishSwitchFixture("inconclusive_owned_window_preflight",to:folder);return}
            self.switchReport["distinctAAndBAndAInitiallyFront"]=true
            let qaRows=self.model.engine.fixtureEntries(app:targetApp)
            let resolvedA=qaRows.first{entry in entry.element.map{CFEqual($0,a)} == true}
            let resolvedB=qaRows.first{entry in entry.element.map{CFEqual($0,b)} == true}
            let ea=resolvedA ?? WindowEntry(app:targetApp,element:a,appName:"QA target",bundleID:targetApp.bundleIdentifier ?? "",title:"AtlasPane QA Window A",frame:AX.frame(a))
            let eb=resolvedB ?? WindowEntry(app:targetApp,element:b,appName:"QA target",bundleID:targetApp.bundleIdentifier ?? "",title:"AtlasPane QA Window B",frame:AX.frame(b))
            if self.switchMode == .option && !self.switchSearchFixture {
                let access=CGPreflightScreenCaptureAccess()
                self.switchReport["thumbnailScreenPreflight"]=access
                self.switchReport["thumbnailExactCaptureIDs"]=ea.captureID != nil && eb.captureID != nil && ea.captureID != eb.captureID
                self.model.screenGranted=access;self.model.qaCaptureTargetPID=proc.processIdentifier
                self.model.captureEnabled=true;self.model.switcherStyle = .thumbnails
            }
            var rows=[ea,eb]
            if self.switchSearchFixture{
                self.model.switcherStyle = .thumbnails;self.model.captureEnabled=false;self.model.switcherOrder = .recent
                // Owned target A/B remain the only actionable AX windows. The
                // additional non-actionable rows exercise the actual adaptive grid.
                rows += (2..<7).map{i in WindowEntry(app:nil,element:nil,appName:"Fixture",bundleID:"qa.fixture",title:"Synthetic item \(i)",frame:nil,minimized:i==2,hidden:i==3,fullscreen:i==4)}
            }
            self.model.windows=rows;self.model.selected=ea.id
            self.model.qaFocus={[weak self] w in
                guard let self else{return}
                guard !self.switchFinished else{return}
                self.switchReport["committedB"]=w.id==eb.id
                guard w.id==eb.id,let element=w.element,CFEqual(element,b),w.app?.processIdentifier==proc.processIdentifier else{
                    self.finishSwitchFixture("fail_unexpected_selected_identity",to:folder);return
                }
                // Real activation of the independently identified owned target.
                self.switchReport["activateReturn"]=self.model.engine.activate(w)
                self.hide(restorePrevious:false)
                self.switchWait(3,condition:{
                    guard let focused=AX.element(ax,kAXFocusedWindowAttribute) else{return false}
                    return self.switchFixtureFront(proc) && CFEqual(focused,b)
                }){exact in
                    if self.switchSearchFixture{
                        self.switchReport["exactBFrontAfterEnter"]=exact
                        self.finishSwitchFixture(exact && self.switchReleases==0 && (self.switchReport["searchReleaseNoCommit"] as? Bool == true) ? "pass_spatial_search_release_enter_exact_B":"fail_search_explicit_focus",to:folder)
                    }else{
                        self.switchReport["exactBFrontAfterRelease"]=exact
                        self.finishSwitchFixture(exact && self.switchReleases==1 && (self.switchReport["panelKeyAndBSelectedBeforeRelease"] as? Bool == true) ? "pass_global_open_panel_release_exact_B":"inconclusive_or_failed_exact_focus",to:folder)
                    }
                }
            }
            var conflicts=0
            if self.switchMode == .command{
                let tap=self.makeCommandTabMonitor()
                if tap.start(){self.commandTab=tap;self.model.commandTabReady=true}
                else{conflicts=1}
                self.switchReport["commandTapReady"]=self.model.commandTabReady
                self.switchReport["inputPreflight"]=CGPreflightListenEventAccess()
            }else{
                let hot=HotKeys{[weak self] command in Task{@MainActor [weak self] in self?.handle(command)}}
                conflicts=hot.start(shortcut:self.switchMode,switcherOnly:true);self.keys=hot
            }
            self.switchReport["shortcutConflicts"]=conflicts
            guard conflicts==0,self.switchFixtureFront(proc) else{self.finishSwitchFixture("inconclusive_shortcut_registration",to:folder);return}
            if let start=ModeResourceSample.read(){self.switchPerfSamples=[start]}
            guard self.postSwitchKey(self.switchModifierKey,down:true,flags:self.switchModifierFlags,modifier:true) else{self.finishSwitchFixture("inconclusive_post",to:folder);return}
            self.switchModifierDown=true
            self.switchWait(1,condition:{self.switchMode.held(NSEvent.modifierFlags)}){held in
                self.switchReport["modifierHeldPositiveControl"]=held
                guard held,self.switchFixtureFront(proc) else{self.finishSwitchFixture("inconclusive_modifier_not_delivered",to:folder);return}
                guard self.postSwitchKey(kVK_Tab,down:true,flags:self.switchModifierFlags),self.postSwitchKey(kVK_Tab,down:false,flags:self.switchModifierFlags) else{
                    self.finishSwitchFixture("inconclusive_post_tab",to:folder);return
                }
                self.switchWait(3,condition:{self.switchPresses==1 && self.isShowing && self.panel?.isKeyWindow==true && self.switchFixtureOwnFront() && self.model.selected==eb.id}){opened in
                    if let sample=ModeResourceSample.read(){self.switchPerfSamples.append(sample)}
                    self.switchReport["panelKeyAndBSelectedBeforeRelease"]=opened
                    // Independent component outcomes: distinguish activation, rendering and selection.
                    self.switchReport["panelShowing"]=self.isShowing
                    self.switchReport["panelKey"]=self.panel?.isKeyWindow == true
                    self.switchReport["ownFront"]=self.switchFixtureOwnFront()
                    self.switchReport["selectedB"]=self.model.selected==eb.id
                    self.switchReport["modifierStillHeld"]=self.switchMode.held(NSEvent.modifierFlags)
                    guard opened,self.switchFixtureOwnFront(),self.switchMode.held(NSEvent.modifierFlags) else {
                        self.finishSwitchFixture(self.switchPresses>0 ? "fail_global_open_or_selection":"inconclusive_hotkey_not_delivered",to:folder);return
                    }
                    if self.switchSearchFixture{
                        self.runSwitcherSearchFixture(rows:rows,target:eb,to:folder);return
                    }
                    @MainActor func release(){
                        guard self.switchFixtureOwnFront(),self.switchMode.held(NSEvent.modifierFlags),
                              self.postSwitchKey(self.switchModifierKey,down:false,flags:[],modifier:true) else {
                            self.finishSwitchFixture("inconclusive_post_release",to:folder);return
                        }
                        self.switchModifierDown=false
                        self.switchWait(3,condition:{self.switchReleases>0}){released in
                            if !released{self.finishSwitchFixture(self.switchMode.held(NSEvent.modifierFlags) ? "inconclusive_release_not_delivered":"fail_release_not_committed",to:folder)}
                        }
                    }
                    if self.switchMode == .option {
                        self.switchWait(3,condition:{self.model.thumbnails[eb.id] != nil || self.model.thumbnailOutcome != nil}){_ in
                            if let sample=ModeResourceSample.read(){self.switchPerfSamples.append(sample)}
                            self.switchReport["thumbnailCaptureStatus"]=String(describing:self.model.thumbnailOutcome)
                            self.switchReport["thumbnailDiagnostics"]=self.model.capture.diagnostics
                            self.switchReport["thumbnailCount"]=self.model.thumbnails.count
                            self.switchReport["thumbnailImageDelivered"]=self.model.thumbnails[eb.id] != nil
                            if let image=self.model.thumbnails[eb.id],
                               let cg=image.representations.compactMap({$0 as? NSBitmapImageRep}).first?.cgImage ?? image.cgImage(forProposedRect:nil,context:nil,hints:nil),
                               cg.width>0,cg.height>0,cg.width<=640,cg.height<=480,
                               let color=NSBitmapImageRep(cgImage:cg).colorAt(x:cg.width/2,y:cg.height/2)?.usingColorSpace(.deviceRGB) {
                                self.switchReport["thumbnailDimensions"]=[cg.width,cg.height]
                                self.switchReport["thumbnailColorSampled"]=true
                                self.switchReport["thumbnailCenterBlue"]=Double(color.blueComponent)
                                self.switchReport["thumbnailCenterRed"]=Double(color.redComponent)
                                self.switchReport["thumbnailOutcome"]=color.blueComponent>color.redComponent+0.15 ? "pass_exact_owned_B_blue_content":"fail_unexpected_thumbnail_content"
                                self.switchReport["thumbnailFallbackEvidence"]=self.model.capture.qaFallbackEvidence(eb,other:ea)
                            }else{
                                self.switchReport["thumbnailColorSampled"]=false
                                self.switchReport["thumbnailOutcome"]=self.model.screenGranted ? "inconclusive_or_failed_no_exact_B_thumbnail":"inconclusive_permission_not_granted"
                            }
                            let before=self.panel?.frame ?? .zero
                            let scaleBefore=self.model.switcherThumbnailPercent
                            let flags=self.switchModifierFlags.union([.maskCommand,.maskShift])
                            self.switchReport["thumbnailSizeBefore"]=scaleBefore
                            guard self.postSwitchKey(kVK_ANSI_Equal,down:true,flags:flags),
                                  self.postSwitchKey(kVK_ANSI_Equal,down:false,flags:flags) else{
                                self.finishSwitchFixture("inconclusive_post_thumbnail_resize",to:folder);return
                            }
                            self.switchWait(2,condition:{self.model.switcherThumbnailPercent==SwitcherThumbnailSize.adjusted(scaleBefore,larger:true)}){enlarged in
                                let after=self.panel?.frame ?? .zero
                                let currentScreen=self.panel?.screen?.visibleFrame ?? .zero
                                let grew=enlarged && after.width>before.width && after.height>before.height &&
                                    currentScreen.contains(after) && self.model.selected==eb.id && self.panel?.isKeyWindow==true
                                self.switchReport["thumbnailResizeGrewAndKeptB"]=grew
                                self.switchReport["thumbnailSizeAfter"]=self.model.switcherThumbnailPercent
                                self.switchReport["thumbnailPanelSizes"]=[[before.width,before.height],[after.width,after.height]]
                                guard grew,self.postSwitchKey(kVK_ANSI_Minus,down:true,flags:flags),
                                      self.postSwitchKey(kVK_ANSI_Minus,down:false,flags:flags) else{
                                    self.finishSwitchFixture("fail_thumbnail_resize",to:folder);return
                                }
                                self.switchWait(2,condition:{self.model.switcherThumbnailPercent==scaleBefore}){restored in
                                    let final=self.panel?.frame ?? .zero
                                    let matched=restored && final==before && self.model.selected==eb.id && self.panel?.isKeyWindow==true
                                    self.switchReport["thumbnailResizeRestoredAndKeptB"]=matched
                                    guard matched else{self.finishSwitchFixture("fail_thumbnail_resize_restore",to:folder);return}
                                    release()
                                }
                            }
                        }
                    }else{release()}
                }
            }
        }
        // Overall watchdog is installed before LaunchServices opens target.
    }
}
#endif

#if ATLAS_GLASS_QA
// A compositor capture only of a controlled synthetic swatch; never a desktop
// screenshot. Compiled solely in the hosted disposable diagnostic.
@MainActor private final class GlassSwatch:NSView{
    var kind=0{didSet{needsDisplay=true}}
    override var isOpaque:Bool{true}
    override func draw(_ dirtyRect:NSRect){
        switch kind {
        case 0:NSColor(calibratedRed:0.84,green:0.09,blue:0.12,alpha:1).setFill();NSBezierPath(rect:bounds).fill()
        case 1:NSColor(calibratedRed:0.08,green:0.31,blue:0.88,alpha:1).setFill();NSBezierPath(rect:bounds).fill()
        default:
            let stride:CGFloat=4
            var x=bounds.minX
            var index=0
            while x<bounds.maxX{
                (index%2==0 ? NSColor.black:NSColor.white).setFill()
                NSBezierPath(rect:NSRect(x:x,y:bounds.minY,width:stride,height:bounds.height)).fill()
                x+=stride;index+=1
            }
        }
    }
}
@MainActor private extension AtlasController{
    struct SwatchStats {
        let r:Double,g:Double,b:Double,contrast:Double
        func difference(_ other:Self)->Double{(abs(r-other.r)+abs(g-other.g)+abs(b-other.b))/3}
        var json:[String:Double]{["r":r,"g":g,"b":b,"lumaSD":contrast]}
    }
    func readSwatch(_ path:URL)->SwatchStats?{
        guard let data=try? Data(contentsOf:path),let rep=NSBitmapImageRep(data:data),rep.pixelsWide>=40,rep.pixelsHigh>=32 else{return nil}
        var n=0.0,r=0.0,g=0.0,b=0.0,l=0.0,l2=0.0
        for y in stride(from:0,to:rep.pixelsHigh,by:2){
            for x in stride(from:0,to:rep.pixelsWide,by:2){
                guard let c=rep.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else{return nil}
                let cr=Double(c.redComponent),cg=Double(c.greenComponent),cb=Double(c.blueComponent)
                let light=0.2126*cr+0.7152*cg+0.0722*cb
                n+=1;r+=cr;g+=cg;b+=cb;l+=light;l2+=light*light
            }
        }
        guard n>0 else{return nil}
        return .init(r:r/n,g:g/n,b:b/n,contrast:sqrt(max(0,l2/n-pow(l/n,2))))
    }
    func controlledSwatchVisible(_ rect:CGRect,backdrop:NSWindow,overlay:NSWindow?)->Bool{
        // Fail closed unless the whole crop is covered by our opaque backdrop.
        // On-screen CGWindowList is front-to-back. Every other overlapping
        // window in front of it is forbidden, even an unrelated fixture.
        guard CGPreflightScreenCaptureAccess(),
              let list=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else{return false}
        let pid=ProcessInfo.processInfo.processIdentifier
        let backdropID=backdrop.windowNumber,overlayID=overlay?.windowNumber
        var sawOverlay=overlayID==nil
        var sawBackdrop=false
        for row in list {
            guard let bounds=row[kCGWindowBounds as String] as? NSDictionary,
                  let frame=CGRect(dictionaryRepresentation:bounds as CFDictionary),
                  let id=(row[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let owner=(row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else{return false}
            if id==backdropID {
                guard owner==pid,frame.contains(rect) else{return false}
                sawBackdrop=true;break
            }
            if frame.intersects(rect) {
                guard id==overlayID,owner==pid,frame.contains(rect) else{return false}
                sawOverlay=true
            }
        }
        return sawBackdrop && sawOverlay
    }
    func captureControlledSwatch(_ rect:CGRect,backdrop:NSWindow,overlay:NSWindow?,to path:URL)->SwatchStats?{
        guard controlledSwatchVisible(rect,backdrop:backdrop,overlay:overlay) else{return nil}
        let proc=Process()
        proc.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
        proc.arguments=["-x","-R\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))",path.path]
        proc.standardOutput=FileHandle.nullDevice;proc.standardError=FileHandle.nullDevice
        do{try proc.run()}catch{return nil}
        proc.waitUntilExit()
        guard proc.terminationStatus==0,controlledSwatchVisible(rect,backdrop:backdrop,overlay:overlay) else{
            try? FileManager.default.removeItem(at:path);return nil
        }
        return readSwatch(path)
    }
    func renderGlassFixture(to folder:URL){
        // The script checks the hosted runner independently; do not activate
        // the fixture with any real data, real wallpaper or system settings.
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"]=="true",
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"]=="github-hosted" else{exit(2)}
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var report:[String:Any]=["scope":"exact_native_empty_switcher_and_launcher_glass_on_synthetic_backdrop","schema":1]
        func finish(_ outcome:String){
            report["outcome"]=outcome
            if let data=try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]){
                try? data.write(to:folder.appendingPathComponent("report.json"),options:.atomic)
                print(String(data:data,encoding:.utf8) ?? "")
            }
            exit(0)
        }
        guard CGPreflightScreenCaptureAccess() else{finish("inconclusive_screen_capture_not_authorized");return}
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else{finish("inconclusive_reduce_transparency");return}
        model.windows=[];model.apps=[];model.thumbnails=[:];model.selected=nil
        model.holdToSwitch=true;model.launcherBackdrop = .glass;model.launcherFullscreen=true
        let scenes:[(Page,String)]=[(.windows,"switcher"),(.launcher,"launcher")]
        var outcomes:[String:Any]=[:]
        func scene(_ index:Int){
            guard index<scenes.count else{
                report["surfaces"]=outcomes
                let verdicts=outcomes.values.compactMap{($0 as? [String:Any])?["outcome"] as? String}
                finish(verdicts.count==2 && verdicts.allSatisfy{$0=="pass_translucent_and_blurred"} ? "pass_both_native_materials" :
                    (verdicts.contains(where:{$0.hasPrefix("fail_")}) ? "fail_one_or_more_materials":"inconclusive_one_or_more_surfaces"))
                return
            }
            let (page,name)=scenes[index]
            self.show(page)
            guard let panel=self.panel,let display=self.display else{outcomes[name]=["outcome":"inconclusive_missing_panel"];scene(index+1);return}
            let backdrop=NSWindow(contentRect:display.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            backdrop.isOpaque=true;backdrop.hasShadow=false;backdrop.level = .normal;backdrop.isReleasedWhenClosed=false
            let swatch=GlassSwatch(frame:NSRect(origin:.zero,size:display.frame.size))
            backdrop.contentView=swatch
            backdrop.orderFront(nil);panel.makeKeyAndOrderFront(nil)
            // Content is empty synthetic data so this lower-left interior
            // crop never intersects tiles, labels, or the centered message.
            let r=NSRect(x:panel.frame.minX+32,y:panel.frame.minY+30,width:72,height:56)
            let crop=WindowEngine.quartz(r).integral
            guard panel.frame.contains(r),display.visibleFrame.contains(r) else{
                backdrop.orderOut(nil);outcomes[name]=["outcome":"inconclusive_crop_geometry"];scene(index+1);return
            }
            var observations:[String:SwatchStats]=[:]
            let cases:[(Int,Bool,String)]=[(0,false,"bare-red"),(1,false,"bare-blue"),(2,false,"bare-stripes"),
                                          (0,true,"glass-red"),(1,true,"glass-blue"),(2,true,"glass-stripes")]
            func sample(_ i:Int){
                guard i<cases.count else{
                    let stats=observations.mapValues{$0.json}
                    if let red=observations["bare-red"],let blue=observations["bare-blue"],let stripes=observations["bare-stripes"],
                       let glassRed=observations["glass-red"],let glassBlue=observations["glass-blue"],let glassStripes=observations["glass-stripes"] {
                        let bareDiff=red.difference(blue),effectDiff=glassRed.difference(glassBlue)
                        let bareContrast=stripes.contrast,effectContrast=glassStripes.contrast
                        let valid=bareDiff>0.25 && bareContrast>0.25
                        let translucent=effectDiff>=0.02 && effectDiff/bareDiff>=0.05
                        let blurred=effectContrast<0.6*bareContrast
                        outcomes[name]=["outcome":!valid ? "inconclusive_positive_control" : !translucent ? "fail_material_opaque" : !blurred ? "fail_material_not_blurred" : "pass_translucent_and_blurred",
                            "bareColorDifference":bareDiff,"glassColorDifference":effectDiff,
                            "bareStripeContrast":bareContrast,"glassStripeContrast":effectContrast,"samples":stats]
                    }else{outcomes[name]=["outcome":"inconclusive_capture_ownership_or_availability","samples":stats]}
                    panel.orderOut(nil);backdrop.orderOut(nil);scene(index+1);return
                }
                let (kind,visible,label)=cases[i]
                swatch.kind=kind;swatch.displayIfNeeded()
                if visible{panel.makeKeyAndOrderFront(nil)}else{panel.orderOut(nil)}
                DispatchQueue.main.asyncAfter(deadline:.now()+0.75){
                    if let stats=self.captureControlledSwatch(crop,backdrop:backdrop,overlay:visible ? panel:nil,
                          to:folder.appendingPathComponent(name+"-"+label+".png")){
                        observations[label]=stats
                    }
                    sample(i+1)
                }
            }
            sample(0)
        }
        scene(0)
    }
}
#endif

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
