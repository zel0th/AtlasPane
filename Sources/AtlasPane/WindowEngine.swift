import AppKit
import CoreGraphics
import ApplicationServices
import ScreenCaptureKit
import AtlasPaneCore

struct WindowEntry: Identifiable {
    let id: UUID
    let app: NSRunningApplication?
    let element: AXUIElement?
    let appName: String
    let bundleID: String
    let title: String
    let frame: CGRect?
    let minimized: Bool
    let hidden: Bool
    let fullscreen: Bool
    var captureID: CGWindowID?
    // Only the strictly single-window title-divergence exception sets this.
    let differentCaptureTitle:String?
    init(id: UUID = UUID(), app: NSRunningApplication?, element: AXUIElement?, appName: String,
         bundleID: String, title: String, frame: CGRect?, minimized: Bool = false, hidden: Bool = false,
         fullscreen: Bool = false, captureID: CGWindowID? = nil,differentCaptureTitle:String?=nil) {
        self.id=id; self.app=app; self.element=element; self.appName=appName; self.bundleID=bundleID
        self.title=title; self.frame=frame; self.minimized=minimized; self.hidden=hidden
        self.fullscreen=fullscreen; self.captureID=captureID;self.differentCaptureTitle=differentCaptureTitle
    }
}
enum AX {
    static func get(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attribute as CFString, &value) == .success ? value : nil
    }
    static func element(_ e: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v=get(e,attribute), CFGetTypeID(v)==AXUIElementGetTypeID() else { return nil }
        return v as! AXUIElement
    }
    static func string(_ e: AXUIElement, _ attr: String) -> String? { get(e,attr) as? String }
    static func bool(_ e: AXUIElement, _ attr: String) -> Bool { (get(e,attr) as? NSNumber)?.boolValue ?? false }
    static func point(_ e: AXUIElement, _ attr: String) -> CGPoint? {
        guard let raw=get(e,attr), CFGetTypeID(raw)==AXValueGetTypeID() else { return nil }
        var p=CGPoint.zero
        return AXValueGetValue(raw as! AXValue,.cgPoint,&p) ? p : nil
    }
    static func size(_ e: AXUIElement, _ attr: String) -> CGSize? {
        guard let raw=get(e,attr), CFGetTypeID(raw)==AXValueGetTypeID() else { return nil }
        var s=CGSize.zero
        return AXValueGetValue(raw as! AXValue,.cgSize,&s) ? s : nil
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p=point(e,kAXPositionAttribute),let s=size(e,kAXSizeAttribute),
              [p.x,p.y,s.width,s.height].allSatisfy(\.isFinite),s.width>0,s.height>0 else { return nil }
        return .init(origin:p,size:s)
    }
    static func settable(_ e: AXUIElement,_ attr:String) -> Bool {
        var yes: DarwinBoolean=false
        return AXUIElementIsAttributeSettable(e,attr as CFString,&yes) == .success && yes.boolValue
    }
    @discardableResult static func set(_ e: AXUIElement,_ attr:String,_ val:CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(e,attr as CFString,val) == .success
    }
    @discardableResult static func action(_ e: AXUIElement,_ action:String) -> Bool {
        AXUIElementPerformAction(e,action as CFString) == .success
    }
}

struct WindowAccessTarget {
    let bundleID:String,name:String,pid:pid_t,launchDate:Date
}
@MainActor final class WindowEngine {
    // Keep only a bounded list of windows we've explicitly moved. Match using
    // the live AX identity, exact process instance, and launch date, never a recycled PID.
    private struct Undo {
        let element: AXUIElement, pid: pid_t, launched: Date?, frame: CGRect
    }
    private var undo: [Undo] = []
    private var recentApps: [pid_t] = []
    private var observer: NSObjectProtocol?
    private(set) var lastFront: NSRunningApplication?
    init(observeWorkspace:Bool=true) {
        guard observeWorkspace else{return}
        let ws=NSWorkspace.shared
        rememberFrontmost()
        observer=ws.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] n in
            guard let app=n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else{return}
            MainActor.assumeIsolated{self?.remember(app)}
        }
    }
    deinit { if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) } }
    static var trusted: Bool { PlatformWindowAccess.scope().permitsWindowActions }
    static func requestAccessibility() {
        guard !PlatformWindowAccess.isGranular else{return}
        let prompt=kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt:true] as CFDictionary)
    }
    private func eligibleFront(_ app:NSRunningApplication?)->NSRunningApplication? {
        guard let app,app.activationPolicy == .regular,!app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else{return nil}
        return app
    }
    private func remember(_ app:NSRunningApplication?){
        guard let app=eligibleFront(app) else{return}
        lastFront=app
        if recentApps.first != app.processIdentifier {
            recentApps.removeAll{$0==app.processIdentifier}
            recentApps.insert(app.processIdentifier,at:0)
            if recentApps.count>80{recentApps.removeLast(recentApps.count-80)}
        }
    }
    func rememberFrontmost(){remember(NSWorkspace.shared.frontmostApplication)}
    // The accessory panel itself does not replace lastFront. A button
    // explicitly identifies this application before prompting for only it.
    func permissionTarget()->WindowAccessTarget?{
        guard PlatformWindowAccess.isGranular,let app=eligibleFront(lastFront),
              let id=app.bundleIdentifier,!id.isEmpty,let launched=app.launchDate else{return nil}
        return .init(bundleID:id,name:app.localizedName ?? id,pid:app.processIdentifier,launchDate:launched)
    }
    func requestTarget(_ target:WindowAccessTarget)->Bool{
        guard let live=NSRunningApplication(processIdentifier:target.pid),!live.isTerminated,
              live.bundleIdentifier==target.bundleID,live.launchDate==target.launchDate else{return false}
        guard !PlatformWindowAccess.allows(bundleID:target.bundleID) else{return true}
        return PlatformWindowAccess.requestTarget(bundleID:target.bundleID)
    }

    static func quartz(_ rect:CGRect)->CGRect {
        // NSScreen.first is the screen with the menu bar (Quartz global origin), not
        // NSScreen.main, which tracks the current key window.
        guard let primary=NSScreen.screens.first else { return rect }
        return CGRect(x:rect.minX,y:primary.frame.maxY-rect.maxY,width:rect.width,height:rect.height)
    }
    static var displayFrames: [CGRect] { NSScreen.screens.map { quartz($0.frame) } }
    static var workAreas: [CGRect] { NSScreen.screens.map { quartz($0.visibleFrame) } }
    static var displayIDs: [UInt32?] {
        NSScreen.screens.map { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
    }
    static func pointer()->CGPoint {
        let p=NSEvent.mouseLocation
        return CGPoint(x:p.x,y:(NSScreen.screens.first?.frame.maxY ?? 0)-p.y)
    }

    private struct CGInfo {
        let id: CGWindowID, pid: pid_t, frame: CGRect, title: String, rank: Int, onScreen:Bool
    }
    nonisolated private static func windowInfo(allowedPIDs:Set<pid_t>)->[CGInfo] {
        // Metadata for all Spaces, but still only explicitly authorized app
        // PIDs. Offscreen rows participate in identity matching, not front rank.
        guard let values=CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {return []}
        return values.enumerated().compactMap { i,d in
            guard (d[kCGWindowLayer as String] as? NSNumber)?.intValue==0,
                  let pid=(d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,allowedPIDs.contains(pid),
                  let id=(d[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let b=d[kCGWindowBounds as String] as? NSDictionary,
                  let f=CGRect(dictionaryRepresentation:b as CFDictionary),f.width>0,f.height>0 else {return nil}
            return CGInfo(id:id,pid:pid,frame:f,title:d[kCGWindowName as String] as? String ?? "",rank:i,
                          onScreen:(d[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue==true)
        }
    }
    nonisolated private static func info(_ app:NSRunningApplication,_ w:AXUIElement,_ candidates:[CaptureCandidate],axWindowCount:Int,visibleIDs:Set<UInt32>)->WindowEntry {
        let title=AX.string(w,kAXTitleAttribute) ?? ""
        let f=AX.frame(w)
        let minimized=AX.bool(w,kAXMinimizedAttribute)
        // Public accessibility has no guaranteed CG window ID. Only attach a
        // thumbnail if owner and geometry identify one unique live CG window.
        var capture:CGWindowID?,differentCaptureTitle:String?
        if let f {
            // Even minimized/hidden rows can retain a validated public ID
            // for exact stale lookup. They do not trigger a live screenshot.
            capture=CaptureCandidate.resolve(pid:app.processIdentifier,frame:f,title:title,
                candidates:candidates)
            if capture==nil,!minimized,!app.isHidden,
               let match=CaptureCandidate.singleVisibleTitleDivergence(pid:app.processIdentifier,frame:f,title:title,
                   axWindowCount:axWindowCount,visibleIDs:visibleIDs,candidates:candidates){
                capture=match.id;differentCaptureTitle=match.title
            }
        }
        return WindowEntry(app:app,element:w,appName:app.localizedName ?? app.bundleIdentifier ?? "",
                           bundleID:app.bundleIdentifier ?? "",title:title,frame:f,minimized:minimized,
                           hidden:app.isHidden,fullscreen:AX.bool(w,"AXFullScreen"),captureID:capture,differentCaptureTitle:differentCaptureTitle)
    }
    // Revalidate the exception using only authorized target metadata. No
    // activation, title transfer, new permission request or screenshot here.
    nonisolated static func freshDivergentAssociation(identity:CaptureIdentity,axTitle:String,element:AXUIElement)->Bool {
        let pid=identity.pid
        let ax=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax,0.12)
        AXUIElementSetMessagingTimeout(element,0.12)
        guard let rows=AX.get(ax,kAXWindowsAttribute) as? [AXUIElement],rows.count==1,
              CFEqual(rows[0],element),AX.string(element,kAXTitleAttribute)==axTitle,
              (AX.get(element,kAXMinimizedAttribute) as? NSNumber)?.boolValue==false,
              let frame=AX.frame(element),frame==identity.frame
        else{return false}
        let cg=windowInfo(allowedPIDs:[pid])
        let candidates=cg.map{CaptureCandidate(id:$0.id,pid:$0.pid,frame:$0.frame,title:$0.title)}
        let visible=Set(cg.filter(\.onScreen).map(\.id))
        guard let matched=CaptureCandidate.singleVisibleTitleDivergence(pid:pid,frame:frame,title:axTitle,
              axWindowCount:rows.count,visibleIDs:visible,candidates:candidates)
        else{return false}
        return matched.id==identity.windowID && matched.title==identity.title
    }
    #if ATLAS_SWITCH_QA
    func fixtureEntries(app:NSRunningApplication)->[WindowEntry]{
        guard app.bundleIdentifier=="com.zel0th.AtlasPane.QAFocusTarget",Self.trusted,!app.isTerminated else{return []}
        return Self.collect(apps:[app],recent:[])
    }
    #endif
    private let queryQueue=DispatchQueue(label:"AtlasPane.windowQuery",qos:.userInitiated)
    func list(completion:@escaping([WindowEntry])->Void) {
        guard Self.trusted else {completion([]);return}
        let own=ProcessInfo.processInfo.processIdentifier
        let apps=Array(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && $0.processIdentifier != own && !$0.isTerminated}.prefix(80))
        let recent=recentApps
        queryQueue.async {
            let result=Self.collect(apps:apps,recent:recent)
            DispatchQueue.main.async {completion(result)}
        }
    }
    nonisolated private static func collect(apps:[NSRunningApplication],recent:[pid_t])->[WindowEntry] {
        // Budget includes non-prompting per-target preflights. On modern
        // macOS, an authorization for one app never authorizes a different
        // app's AX queries or window-title processing.
        let deadline=ProcessInfo.processInfo.systemUptime+1.5
        let granular=PlatformWindowAccess.isGranular
        var allowedApps:[NSRunningApplication]=[]
        for app in apps {
            if ProcessInfo.processInfo.systemUptime>deadline{break}
            guard !app.isTerminated,!granular || PlatformWindowAccess.allows(bundleID:app.bundleIdentifier) else{continue}
            allowedApps.append(app)
        }
        let cg=windowInfo(allowedPIDs:Set(allowedApps.map(\.processIdentifier)))
        let candidates=cg.map{CaptureCandidate(id:$0.id,pid:$0.pid,frame:$0.frame,title:$0.title)}
        let visibleIDs=Set(cg.filter(\.onScreen).map(\.id))
        var result:[WindowEntry]=[]
        let pidRanks=Dictionary(cg.filter(\.onScreen).map{($0.pid,$0.rank)},uniquingKeysWith:min)
        let mru=Dictionary(recent.enumerated().map{($0.element,$0.offset)},uniquingKeysWith:min)
        let ordered=allowedApps.sorted{a,b in
            let ap=pidRanks[a.processIdentifier] ?? Int.max,bp=pidRanks[b.processIdentifier] ?? Int.max
            if ap != bp{return ap<bp}
            return (mru[a.processIdentifier] ?? Int.max)<(mru[b.processIdentifier] ?? Int.max)
        }
        for app in ordered {
            if ProcessInfo.processInfo.systemUptime>deadline {break}
            // Grants can change after the snapshot above.
            guard !app.isTerminated,!granular || PlatformWindowAccess.allows(bundleID:app.bundleIdentifier) else{continue}
            let ax=AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax,0.12)
            guard let windows=AX.get(ax,kAXWindowsAttribute) as? [AXUIElement] else {continue}
            for w in windows.prefix(32) where result.count<128 {
                if ProcessInfo.processInfo.systemUptime>deadline {break}
                AXUIElementSetMessagingTimeout(w,0.12)
                guard AX.string(w,kAXRoleAttribute)==kAXWindowRole else {continue}
                let subrole=AX.string(w,kAXSubroleAttribute)
                guard subrole==nil || subrole==kAXStandardWindowSubrole || subrole==kAXDialogSubrole else {continue}
                result.append(info(app,w,candidates,axWindowCount:windows.count,visibleIDs:visibleIDs))
            }
        }
        let ids=CaptureCandidate.dropDuplicateIDs(result.map(\.captureID))
        for index in result.indices{result[index].captureID=ids[index]}
        let ranks=Dictionary(cg.filter(\.onScreen).map{($0.id,$0.rank)},uniquingKeysWith:min)
        let recency=Dictionary(uniqueKeysWithValues:recent.enumerated().map{($0.element,$0.offset)})
        return result.sorted { a,b in
            let ar=a.captureID.flatMap{ranks[$0]} ?? Int.max, br=b.captureID.flatMap{ranks[$0]} ?? Int.max
            if ar != br {return ar<br}
            let ap=a.app.map{recency[$0.processIdentifier] ?? Int.max} ?? Int.max
            let bp=b.app.map{recency[$0.processIdentifier] ?? Int.max} ?? Int.max
            if ap != bp {return ap<bp}
            return (a.appName+a.title).localizedStandardCompare(b.appName+b.title) == .orderedAscending
        }
    }
    func focused()->WindowEntry? {
        // The menu bar or our accessory panel can be frontmost. Retain the
        // previous regular application, but do not fall back from an actual
        // regular app with no focused window to an unrelated application.
        let front=eligibleFront(NSWorkspace.shared.frontmostApplication)
        guard let app=front ?? eligibleFront(lastFront), PlatformWindowAccess.allows(bundleID:app.bundleIdentifier) else{return nil}
        let ax=AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(ax,0.15)
        guard let window=AX.element(ax,kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(window,0.12)
        guard AX.string(window,kAXRoleAttribute)==kAXWindowRole else{return nil}
        return Self.info(app,window,[],axWindowCount:0,visibleIDs:[])
    }
    // Reject stale process identity and revoked target grants before any
    // AX action or app hide/unhide. This is advisory; the OS enforces each
    // actual AX operation even if the result changes between checks.
    private func permits(_ entry:WindowEntry)->Bool{
        guard let app=entry.app,!app.isTerminated,
              let live=NSRunningApplication(processIdentifier:app.processIdentifier),
              !live.isTerminated,live.isEqual(app),live.launchDate==app.launchDate else{return false}
        return PlatformWindowAccess.allows(bundleID:live.bundleIdentifier)
    }
    func activate(_ entry:WindowEntry)->Bool {
        // The catalog is only a snapshot. A process can remain alive after
        // its selected window closes; activating the process alone would
        // bring a different window forward and falsely report success.
        guard permits(entry),let app=entry.app,let w=entry.element else{return false}
        let ax=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,0.12)
        AXUIElementSetMessagingTimeout(w,0.12)
        func stillListed()->Bool {
            guard !app.isTerminated,let windows=AX.get(ax,kAXWindowsAttribute) as? [AXUIElement] else{return false}
            return windows.contains{CFEqual($0,w)}
        }
        // Fail closed on missing/unavailable AX window identity before any
        // foreground side effect. Do not look up another window by title.
        guard stillListed() else{return false}
        if AX.bool(w,kAXMinimizedAttribute) {
            guard AX.set(w,kAXMinimizedAttribute,kCFBooleanFalse),stillListed() else{return false}
        }
        if app.isHidden {
            app.unhide()
            guard stillListed() else{return false}
        }
        // Ask the exact window first. An accepted app activation with a
        // rejected window action is not a successful window selection.
        guard AX.set(w,kAXMainAttribute,kCFBooleanTrue) || AX.action(w,kAXRaiseAction) else{return false}
        let activated=app.activate(options:[])
        let raised=AX.action(w,kAXRaiseAction)
        let madeMain=AX.set(w,kAXMainAttribute,kCFBooleanTrue)
        return (activated || app.isActive) && (raised || madeMain)
    }
    func minimize(_ entry:WindowEntry)->Bool {
        guard permits(entry),let w=entry.element else{return false}
        return AX.set(w,kAXMinimizedAttribute,AX.bool(w,kAXMinimizedAttribute) ? kCFBooleanFalse:kCFBooleanTrue)
    }
    func fullscreen(_ entry:WindowEntry)->Bool {
        guard permits(entry),let w=entry.element else{return false}
        return AX.set(w,"AXFullScreen",AX.bool(w,"AXFullScreen") ? kCFBooleanFalse:kCFBooleanTrue)
    }
    func close(_ entry:WindowEntry)->Bool {
        guard permits(entry),let w=entry.element,let button=AX.element(w,kAXCloseButtonAttribute) else{return false}
        AXUIElementSetMessagingTimeout(button,0.12)
        return AX.action(button,kAXPressAction)
    }
    func hide(_ entry:WindowEntry) { if permits(entry) { entry.app?.hide() } }
    private func same(_ u:Undo,_ e:WindowEntry)->Bool {
        guard let app=e.app,!app.isTerminated,let element=e.element else{return false}
        return u.pid==app.processIdentifier && u.launched==app.launchDate && CFEqual(u.element,element)
    }
    func resize(_ e:WindowEntry,to target:CGRect,remember:Bool=true,centeredIn area:CGRect?=nil)->Bool {
        guard permits(e),let w=e.element,let app=e.app,!app.isTerminated,
              !AX.bool(w,"AXFullScreen"),!AX.bool(w,kAXMinimizedAttribute),
              let original=AX.frame(w),AX.settable(w,kAXPositionAttribute),AX.settable(w,kAXSizeAttribute),
              target.width>0,target.height>0,[target.minX,target.minY,target.width,target.height].allSatisfy(\.isFinite) else{return false}
        if remember && !undo.contains(where:{same($0,e)}) {
            undo.insert(Undo(element:w,pid:app.processIdentifier,launched:app.launchDate,frame:original),at:0)
            undo=Array(undo.prefix(64))
        }
        var p=target.origin, s=target.size
        guard let pv=AXValueCreate(.cgPoint,&p),let sv=AXValueCreate(.cgSize,&s) else{return false}
        // Resize/position/resize handles app minima without polling. Some apps
        // impose their own size constraints; return actual readback status.
        let sizeOK=AX.set(w,kAXSizeAttribute,sv)
        if let area {
            // An app may enforce its own minimum or maximum. Centre the
            // actual accepted size, not the rejected target size.
            guard let accepted=AX.frame(w),accepted.width>0,accepted.height>0 else{return false}
            var centered=CGPoint(x:target.midX-accepted.width/2,y:target.midY-accepted.height/2)
            let acceptedTarget=CGRect(origin:centered,size:accepted.size)
            guard area.insetBy(dx:-1,dy:-1).contains(acceptedTarget),
                  let centeredValue=AXValueCreate(.cgPoint,&centered) else {
                // Refuse to introduce an off-screen frame due to app constraints.
                var oldSize=original.size,oldPosition=original.origin
                if let restoreSize=AXValueCreate(.cgSize,&oldSize){_=AX.set(w,kAXSizeAttribute,restoreSize)}
                if let restorePosition=AXValueCreate(.cgPoint,&oldPosition){_=AX.set(w,kAXPositionAttribute,restorePosition)}
                return false
            }
            let posOK=AX.set(w,kAXPositionAttribute,centeredValue)
            guard let actual=AX.frame(w) else{return false}
            return sizeOK && posOK && abs(actual.midX-target.midX)<6 && abs(actual.midY-target.midY)<6 &&
                   abs(actual.width-target.width)<6 && abs(actual.height-target.height)<6
        }
        let posOK=AX.set(w,kAXPositionAttribute,pv)
        _=AX.set(w,kAXSizeAttribute,sv)
        guard let actual=AX.frame(w) else{return false}
        return sizeOK && posOK && abs(actual.minX-target.minX)<6 && abs(actual.minY-target.minY)<6 &&
              abs(actual.width-target.width)<6 && abs(actual.height-target.height)<6
    }
    func place(_ e:WindowEntry, _ command:Placement,gap:CGFloat,displayIndex:Int?=nil)->Bool {
        guard permits(e),let w=e.element,let f=AX.frame(w) else{return false}
        let areas=Self.workAreas
        guard let index=Geometry.screenIndex(for:f,areas:areas) else{return false}
        if command == .restore {
            guard let n=undo.firstIndex(where:{same($0,e)}) else{return false}
            let original=undo[n]
            guard let i=Geometry.screenIndex(for:original.frame,areas:areas) else{return false}
            let ok=resize(e,to:Geometry.clamp(original.frame,to:areas[i]),remember:false)
            if ok {undo.remove(at:n)}; return ok
        }
        if command == .nextDisplay || command == .previousDisplay {
            guard let next=Geometry.next(index,count:areas.count,reverse:command == .previousDisplay),
                  let relative=FractionFrame.from(f,in:areas[index]),let target=relative.frame(in:areas[next]) else{return false}
            return resize(e,to:target)
        }
        if command == .shrink || command == .enlarge {
            guard !AX.bool(w,"AXFullScreen"),!AX.bool(w,kAXMinimizedAttribute),
                  AX.settable(w,kAXPositionAttribute),AX.settable(w,kAXSizeAttribute),
                  let target=Geometry.centeredScale(f,in:areas[index],enlarge:command == .enlarge) else{return false}
            // A reached geometric limit is a successful no-op. Do not record
            // an undo entry, send unnecessary AX writes, or pop open settings.
            if abs(target.width-f.width)<0.5 && abs(target.height-f.height)<0.5{return true}
            return resize(e,to:target,centeredIn:areas[index])
        }
        let dest=displayIndex ?? index
        guard areas.indices.contains(dest),let target=command.fraction?.frame(in:areas[dest],gap:gap) else{return false}
        return resize(e,to:target)
    }
    func custom(_ e:WindowEntry,_ fraction:FractionFrame,gap:CGFloat)->Bool {
        guard permits(e),let w=e.element,let f=AX.frame(w),let i=Geometry.screenIndex(for:f,areas:Self.workAreas),
              let target=fraction.frame(in:Self.workAreas[i],gap:gap) else{return false}
        return resize(e,to:target)
    }
    func saveLayout(name:String,windows:[WindowEntry])->SavedLayout {
        let areas=Self.workAreas, ids=Self.displayIDs
        let slots=windows.compactMap {w -> LayoutSlot? in
            guard permits(w),!w.bundleID.isEmpty,!w.title.isEmpty,!w.minimized,!w.fullscreen,let f=w.element.flatMap(AX.frame),
                  let i=Geometry.screenIndex(for:f,areas:areas), let r=FractionFrame.from(f,in:areas[i]) else{return nil}
            guard ids.indices.contains(i),let id=ids[i] else{return nil}
            return LayoutSlot(bundleID:w.bundleID,title:w.title,displayIndex:i,fraction:r,displayID:id)
        }
        return SavedLayout(name:name,slots:slots)
    }
    func applyLayout(_ layout:SavedLayout,entries:[WindowEntry])->(moved:Int,skipped:Int) {
        let areas=Self.workAreas,ids=Self.displayIDs
        var moved=0, skipped=0
        for slot in layout.slots {
            let matches=entries.filter{$0.bundleID==slot.bundleID && $0.title==slot.title}
            let duplicate=layout.slots.filter{$0.bundleID==slot.bundleID && $0.title==slot.title}.count != 1
            guard !duplicate,matches.count==1,let displayID=slot.displayID,let index=ids.firstIndex(where:{$0==displayID}),areas.indices.contains(index),
                  let target=slot.fraction.frame(in:areas[index]),resize(matches[0],to:target) else{skipped+=1;continue}
            moved+=1
        }
        return(moved,skipped)
    }
}

enum ThumbnailOutcome:Equatable {case noPermission,noTargets,unavailable,completed(Int)}
@MainActor final class ThumbnailCapture {
    private struct Target {
        let id:UUID, identity:CaptureIdentity, app:NSRunningApplication, element:AXUIElement
        let fallbackOnly:Bool
        let divergentAXTitle:String?
    }
    private struct CachedPreview {
        let identity:CaptureIdentity, element:AXUIElement, image:NSImage, capturedAt:TimeInterval
    }
    private struct Request {
        let targets:[Target]
        let deliver:(UUID,NSImage,TimeInterval?)->Void
        let finish:(ThumbnailOutcome)->Void
    }
    // Tiny, time-bounded in-memory fallback for an exact minimized/hidden
    // window. No disk persistence, no capture while the switcher is closed.
    private var cached:[CachedPreview]=[]
    private var cacheExpiry:DispatchWorkItem?
    private var cacheExpiryGeneration:UInt64=0
    private var task: Task<Void,Never>?
    private var requests=LatestRequestQueue<Request>()
    // Numeric stage counters only; no application, window names, IDs,
    // error descriptions or images. Used by the disposable native test.
    private(set) var diagnostics:[String:Int]=[:]

    func stop(){
        requests.invalidate()
        // ScreenCaptureKit's ObjC async bridge may not stop an in-flight
        // screenshot on cancellation. Keep this task until it actually returns.
        task?.cancel()
    }
    func clearCached(){
        cached.removeAll();cacheExpiryGeneration &+= 1;cacheExpiry?.cancel();cacheExpiry=nil
    }
    private func pruneCache(now:TimeInterval){
        cached.removeAll{let age=now-$0.capturedAt;return !age.isFinite || age<0 || age>=ThumbnailFallbackPolicy.lifetime}
    }
    private func scheduleCacheExpiry(){
        cacheExpiryGeneration &+= 1;cacheExpiry?.cancel();cacheExpiry=nil
        guard let first=cached.map(\.capturedAt).min() else{return}
        let generation=cacheExpiryGeneration
        let work=DispatchWorkItem{[weak self] in
            MainActor.assumeIsolated{
                guard let self,self.cacheExpiryGeneration==generation else{return}
                self.cacheExpiry=nil
                self.pruneCache(now:ProcessInfo.processInfo.systemUptime)
                self.scheduleCacheExpiry()
            }
        }
        cacheExpiry=work
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0.01,first+ThumbnailFallbackPolicy.lifetime-ProcessInfo.processInfo.systemUptime),execute:work)
    }
    private func remember(_ image:NSImage,target:Target,now:TimeInterval){
        pruneCache(now:now)
        cached.removeAll{$0.identity.windowID==target.identity.windowID && $0.identity.pid==target.identity.pid}
        cached.append(CachedPreview(identity:target.identity,element:target.element,image:image,capturedAt:now))
        if cached.count>ThumbnailFallbackPolicy.capacity{cached.removeFirst(cached.count-ThumbnailFallbackPolicy.capacity)}
        scheduleCacheExpiry()
    }
    private func fallback(_ target:Target,now:TimeInterval)->CachedPreview?{
        guard target.divergentAXTitle==nil else{return nil}
        return cached.last(where:{ThumbnailFallbackPolicy.permits(captured:$0.identity,current:target.identity,
            sameAXElement:CFEqual($0.element,target.element),capturedAt:$0.capturedAt,now:now)})
    }
    private func makeTarget(_ entry:WindowEntry)->Target?{
        guard let app=entry.app,!app.isTerminated,let launched=app.launchDate,
              let id=entry.captureID,let frame=entry.frame,let element=entry.element else{return nil}
        return Target(id:entry.id,identity:CaptureIdentity(windowID:id,pid:app.processIdentifier,launchDate:launched,
            frame:frame,title:entry.differentCaptureTitle ?? entry.title),app:app,element:element,fallbackOnly:entry.minimized || entry.hidden,
            divergentAXTitle:entry.differentCaptureTitle == nil ? nil:entry.title)
    }
#if ATLAS_SWITCH_QA
    func qaFallbackEvidence(_ entry:WindowEntry,other:WindowEntry)->[String:Bool]{
        guard let target=makeTarget(entry),let otherElement=other.element else{return [:]}
        let now=ProcessInfo.processInfo.systemUptime
        let wrongAX=Target(id:target.id,identity:target.identity,app:target.app,element:otherElement,fallbackOnly:true,divergentAXTitle:target.divergentAXTitle)
        return ["exactCachedWindow":fallback(target,now:now) != nil,
                "differentAXRejected":fallback(wrongAX,now:now)==nil,
                "expiredRejected":fallback(target,now:now+ThumbnailFallbackPolicy.lifetime)==nil,
                "bounded":cached.count<=ThumbnailFallbackPolicy.capacity]
    }
#endif
    func start(_ entries:[WindowEntry],deliver:@escaping(UUID,NSImage,TimeInterval?)->Void,finish:@escaping(ThumbnailOutcome)->Void) {
        stop();pruneCache(now:ProcessInfo.processInfo.systemUptime)
        diagnostics=["inputEntries":entries.count]
        guard CGPreflightScreenCaptureAccess() else{clearCached();finish(.noPermission);return}
        // Preserve order and the first 16 eligible targets, without probing
        // every remaining app after the capture limit has already been reached.
        var targets:[Target]=[]
        targets.reserveCapacity(min(16,entries.count))
        for e in entries {
            if targets.count==16{break}
            guard let app=e.app else{diagnostics["missingApp",default:0]+=1;continue}
            guard !app.isTerminated else{diagnostics["terminatedApp",default:0]+=1;continue}
            guard app.launchDate != nil else{diagnostics["missingLaunchDate",default:0]+=1;continue}
            guard e.captureID != nil else{diagnostics["missingCaptureID",default:0]+=1;continue}
            guard e.frame != nil else{diagnostics["missingFrame",default:0]+=1;continue}
            guard !PlatformWindowAccess.isGranular || PlatformWindowAccess.allows(bundleID:app.bundleIdentifier) else{diagnostics["unauthorizedApp",default:0]+=1;continue}
            guard let target=makeTarget(e) else{diagnostics["missingAXIdentity",default:0]+=1;continue}
            if target.fallbackOnly,fallback(target,now:ProcessInfo.processInfo.systemUptime)==nil{
                diagnostics["minimizedOrHiddenNoCache",default:0]+=1;continue
            }
            diagnostics["eligibleTargets",default:0]+=1
            if target.divergentAXTitle != nil{diagnostics["singleVisibleDivergenceTargets",default:0]+=1}
            targets.append(target)
        }
        diagnostics["targets"]=targets.count
        guard !targets.isEmpty else{finish(.noTargets);return}
        requests.enqueue(Request(targets:targets,deliver:deliver,finish:finish))
        pump()
    }
    private func pump(){
        guard task==nil,let work=requests.take() else{return}
        task=Task {[weak self] in
            guard let self else{return}
            defer {self.requests.finish(work.ticket);self.task=nil;self.pump()}
            if let outcome=await self.run(work.value,ticket:work.ticket),self.requests.isCurrent(work.ticket),!Task.isCancelled {work.value.finish(outcome)}
        }
    }
    private func sameLiveApp(_ target:Target)->Bool {
        let identity=target.identity
        guard let app=NSRunningApplication(processIdentifier:identity.pid),!app.isTerminated,
              !target.app.isTerminated,app.isEqual(target.app),app.launchDate==identity.launchDate,
              !PlatformWindowAccess.isGranular || PlatformWindowAccess.allows(bundleID:app.bundleIdentifier) else{return false}
        return true
    }
    // Documented exact-ID metadata API: CFArray contains CGWindowID values
    // represented as unretained opaque pointer-sized integers (no callbacks).
    // Request just the known window, not a second all-window snapshot.
    // https://developer.apple.com/documentation/coregraphics/cgwindowlistcreatedescriptionfromarray(_:)
    nonisolated private static func freshCGIdentityMatches(_ identity:CaptureIdentity)->Bool {
        guard identity.windowID != kCGNullWindowID else{return false}
        var rawID=UnsafeRawPointer(bitPattern:UInt(identity.windowID))
        guard let ids=CFArrayCreate(kCFAllocatorDefault,&rawID,1,nil),
              let rows=CGWindowListCreateDescriptionFromArray(ids) as? [[String:Any]],
              rows.count==1,let d=rows.first,
              (d[kCGWindowLayer as String] as? NSNumber)?.intValue==0,
              (d[kCGWindowSharingState as String] as? NSNumber)?.intValue != 0,
              let id=(d[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let pid=(d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let bounds=d[kCGWindowBounds as String] as? NSDictionary,
              let frame=CGRect(dictionaryRepresentation:bounds as CFDictionary) else{return false}
        // Actual process launch date is revalidated by sameLiveApp on
        // both sides of this metadata-only off-main query.
        return identity.matches(windowID:id,pid:pid,launchDate:identity.launchDate,frame:frame,title:d[kCGWindowName as String] as? String)
    }
    private func freshWindowMatches(_ target:Target) async -> Bool {
        guard sameLiveApp(target),!Task.isCancelled else{return false}
        let identity=target.identity
        let axTitle=target.divergentAXTitle,element=target.element
        let matched=await Task.detached(priority:.utility){
            guard Self.freshCGIdentityMatches(identity) else{return false}
            if let axTitle{return WindowEngine.freshDivergentAssociation(identity:identity,axTitle:axTitle,element:element)}
            return true
        }.value
        return matched && !Task.isCancelled && sameLiveApp(target)
    }
    private func run(_ request:Request,ticket:Int) async -> ThumbnailOutcome? {
        var stages=diagnostics
        func count(_ key:String){stages[key,default:0]+=1}
        defer{if requests.isCurrent(ticket){diagnostics=stages}}
        guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
        guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
        var delivered=0
        // A minimized/hidden window is never raised or unminimized just to
        // make a preview. Its cache must still pass fresh exact metadata,
        // current process identity and the independent AX-element check.
        for target in request.targets where target.fallbackOnly{
            guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
            let fresh=await freshWindowMatches(target)
            guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
            guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
            if fresh,sameLiveApp(target),let preview=fallback(target,now:ProcessInfo.processInfo.systemUptime){
                request.deliver(target.id,preview.image,preview.capturedAt+ThumbnailFallbackPolicy.lifetime);delivered+=1;count("staleExactDelivered")
            }else{count("staleExactRejected")}
        }
        let liveTargets=request.targets.filter{!$0.fallbackOnly}
        guard !liveTargets.isEmpty else{return .completed(delivered)}
        let sc:SCShareableContent
        do{sc=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:false)}
        catch{
            stages["shareableErrorCode"]=(error as NSError).code
            guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
            return delivered>0 ? .completed(delivered):.unavailable
        }
        for target in liveTargets{
            guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
            guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
            let identity=target.identity
            guard sameLiveApp(target) else{count("processRejected");continue}
            let matches=sc.windows.filter{$0.windowID==identity.windowID}
            guard matches.count==1,let window=matches.first else{count("windowMissingOrAmbiguousFromSC");continue}
            guard let pid=window.owningApplication?.processID,pid==identity.pid else{count("scOwnerRejected");continue}
            guard CaptureIdentity.sameBounds(identity.frame,window.frame) else{count("scBoundsRejected");continue}
            guard identity.matches(windowID:window.windowID,pid:pid,launchDate:identity.launchDate,frame:window.frame,title:window.title) else{count("scTitleRejected");continue}
            // Divergent titles may only survive a corroborating, nonempty
            // ScreenCaptureKit title from the exact WindowServer window.
            if target.divergentAXTitle != nil,!identity.corroboratesDivergentTitle(windowID:window.windowID,pid:pid,
                launchDate:identity.launchDate,frame:window.frame,title:window.title){
                count("divergentSCTitleRejected");continue
            }
            count("scIdentityMatched")
            let freshBefore=await freshWindowMatches(target)
            guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
            guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
            guard freshBefore,sameLiveApp(target) else{count("freshBeforeRejected");continue}
            count("freshBeforeMatched")
            let config=SCStreamConfiguration()
            let aspect=max(window.frame.width,1)/max(window.frame.height,1)
            config.width=max(1,Int(min(320,240*aspect)))
            config.height=max(1,Int(min(240,320/aspect)))
            config.showsCursor=false;config.scalesToFit=true;config.ignoreShadowsSingleWindow=true
            let filter=SCContentFilter(desktopIndependentWindow:window)
            let image:CGImage
            do{image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)}
            catch{count("captureError");stages["lastCaptureErrorCode"]=(error as NSError).code;continue}
            count("captureReturned")
            guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
            guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
            let freshAfter=await freshWindowMatches(target)
            guard requests.isCurrent(ticket),!Task.isCancelled else{return nil}
            guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
            guard freshAfter,sameLiveApp(target) else{count("freshAfterRejected");continue}
            count("freshAfterMatched")
            // Bound resident decoded frame costs even if the API ignores
            // the requested output dimensions. No whole-screen fallback.
            guard image.width>0,image.height>0,image.width<=640,image.height<=480 else{
                count("oversizeRejected");stages["lastWidth"]=image.width;stages["lastHeight"]=image.height;continue
            }
            // The public API can return an entirely black/transparent frame
            // for unavailable content. Show the app icon, not a fake preview.
            guard Self.hasVisiblePixels(image) else{count("blankCaptureRejected");continue}
            let preview=NSImage(cgImage:image,size:.zero)
            // The selected row is first; retain only the first four successful
            // live frames rather than repeatedly evicting the recent candidates.
            if target.divergentAXTitle==nil,stages["delivered",default:0]<ThumbnailFallbackPolicy.capacity{
                remember(preview,target:target,now:ProcessInfo.processInfo.systemUptime)
            }
            request.deliver(target.id,preview,nil);delivered+=1;count("delivered")
            if target.divergentAXTitle != nil{count("singleVisibleDivergenceDelivered")}
        }
        guard CGPreflightScreenCaptureAccess() else{clearCached();return .noPermission}
        return .completed(delivered)
    }
    nonisolated private static func hasVisiblePixels(_ image:CGImage)->Bool{
        var bytes=[UInt8](repeating:0,count:4*4*4)
        return bytes.withUnsafeMutableBytes{raw in
            guard let base=raw.baseAddress,let context=CGContext(data:base,width:4,height:4,bitsPerComponent:8,
                bytesPerRow:16,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            context.interpolationQuality = .low
            context.draw(image,in:CGRect(x:0,y:0,width:4,height:4))
            let pixels=raw.bindMemory(to:UInt8.self)
            return stride(from:0,to:pixels.count,by:4).contains{index in
                pixels[index+3]>8 && max(pixels[index],max(pixels[index+1],pixels[index+2]))>3
            }
        }
    }
}
