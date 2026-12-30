import AppKit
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
    let captureID: CGWindowID?
    init(id: UUID = UUID(), app: NSRunningApplication?, element: AXUIElement?, appName: String,
         bundleID: String, title: String, frame: CGRect?, minimized: Bool = false, hidden: Bool = false,
         fullscreen: Bool = false, captureID: CGWindowID? = nil) {
        self.id=id; self.app=app; self.element=element; self.appName=appName; self.bundleID=bundleID
        self.title=title; self.frame=frame; self.minimized=minimized; self.hidden=hidden
        self.fullscreen=fullscreen; self.captureID=captureID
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
        return AXUIElementIsAttributeSettable(e,attr as CFString,&yes)==.success && yes.boolValue
    }
    @discardableResult static func set(_ e: AXUIElement,_ attr:String,_ val:CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(e,attr as CFString,val)==.success
    }
    @discardableResult static func action(_ e: AXUIElement,_ action:String) -> Bool {
        AXUIElementPerformAction(e,action as CFString)==.success
    }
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
    init() {
        let ws=NSWorkspace.shared
        lastFront=ws.frontmostApplication
        observer=ws.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] n in
            guard let app=n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastFront=app; self.recentApps.removeAll{$0==app.processIdentifier}
                self.recentApps.insert(app.processIdentifier,at:0)
                self.recentApps=Array(self.recentApps.prefix(80))
            }
        }
    }
    deinit { if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) } }
    static var trusted: Bool { AXIsProcessTrusted() }
    static func requestAccessibility() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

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
        let id: CGWindowID, pid: pid_t, frame: CGRect, title: String, rank: Int
    }
    nonisolated private static func onScreenInfo()->[CGInfo] {
        guard let values=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {return []}
        return values.enumerated().compactMap { i,d in
            guard (d[kCGWindowLayer as String] as? NSNumber)?.intValue==0,
                  let pid=(d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let id=(d[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let b=d[kCGWindowBounds as String] as? NSDictionary,
                  let f=CGRect(dictionaryRepresentation:b as CFDictionary),f.width>0,f.height>0 else {return nil}
            return CGInfo(id:id,pid:pid,frame:f,title:d[kCGWindowName as String] as? String ?? "",rank:i)
        }
    }
    nonisolated private static func info(_ app:NSRunningApplication,_ w:AXUIElement,_ cg:[CGInfo])->WindowEntry {
        let title=AX.string(w,kAXTitleAttribute) ?? ""
        let f=AX.frame(w)
        let minimized=AX.bool(w,kAXMinimizedAttribute)
        // Public accessibility has no guaranteed CG window ID. Only attach a
        // thumbnail if owner and geometry identify one unique live CG window.
        var capture:CGWindowID?
        if let f,!minimized,!app.isHidden {
            let candidates=cg.filter{ v in
                v.pid==app.processIdentifier &&
                abs(v.frame.minX-f.minX)<5 && abs(v.frame.minY-f.minY)<5 &&
                abs(v.frame.width-f.width)<5 && abs(v.frame.height-f.height)<5
            }
            if candidates.count==1 {capture=candidates[0].id}
            else if !title.isEmpty {
                let exact=candidates.filter{$0.title==title}; if exact.count==1 {capture=exact[0].id}
            }
        }
        return WindowEntry(app:app,element:w,appName:app.localizedName ?? app.bundleIdentifier ?? "",
                           bundleID:app.bundleIdentifier ?? "",title:title,frame:f,minimized:minimized,
                           hidden:app.isHidden,fullscreen:AX.bool(w,"AXFullScreen"),captureID:capture)
    }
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
        let cg=onScreenInfo()
        var result:[WindowEntry]=[]
        // A slow/unresponsive application may time out: cap total elapsed
        // catalogue work in addition to the individual AX timeout.
        let deadline=ProcessInfo.processInfo.systemUptime+1.5
        let pidRanks=Dictionary(cg.map{($0.pid,$0.rank)},uniquingKeysWith:min)
        let mru=Dictionary(recent.enumerated().map{($0.element,$0.offset)},uniquingKeysWith:min)
        let ordered=apps.sorted{a,b in
            let ap=pidRanks[a.processIdentifier] ?? Int.max,bp=pidRanks[b.processIdentifier] ?? Int.max
            if ap != bp{return ap<bp}
            return (mru[a.processIdentifier] ?? Int.max)<(mru[b.processIdentifier] ?? Int.max)
        }
        for app in ordered {
            if ProcessInfo.processInfo.systemUptime>deadline {break}
            let ax=AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax,0.12)
            guard let windows=AX.get(ax,kAXWindowsAttribute) as? [AXUIElement] else {continue}
            for w in windows.prefix(32) where result.count<128 {
                if ProcessInfo.processInfo.systemUptime>deadline {break}
                AXUIElementSetMessagingTimeout(w,0.12)
                guard AX.string(w,kAXRoleAttribute)==kAXWindowRole else {continue}
                let subrole=AX.string(w,kAXSubroleAttribute)
                guard subrole==nil || subrole==kAXStandardWindowSubrole || subrole==kAXDialogSubrole else {continue}
                result.append(info(app,w,cg))
            }
        }
        let ranks=Dictionary(cg.map{($0.id,$0.rank)},uniquingKeysWith:min)
        let recency=Dictionary(uniqueKeysWithValues:recent.enumerated().map{($0.element,$0.offset)})
        return result.sorted { a,b in
            let ar=a.captureID.flatMap{ranks[$0]} ?? Int.max, br=b.captureID.flatMap{ranks[$0]} ?? Int.max
            if ar != br {return ar<br}
            let ap=a.app.map{recency[$0.processIdentifier] ?? Int.max} ?? Int.max
            let bp=b.app.map{recency[$0.processIdentifier] ?? Int.max} ?? Int.max
            if ap != bp {return ap<bp}
            return (a.appName+a.title).localizedStandardCompare(b.appName+b.title)==.orderedAscending
        }
    }
    func focused()->WindowEntry? {
        guard Self.trusted else {return nil}
        let front=NSWorkspace.shared.frontmostApplication
        let app=(front?.processIdentifier == ProcessInfo.processInfo.processIdentifier) ? lastFront : front
        guard let app,!app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let ax=AXUIElementCreateApplication(app.processIdentifier); AXUIElementSetMessagingTimeout(ax,0.15)
        guard let window=AX.element(ax,kAXFocusedWindowAttribute) else { return nil }
        return Self.info(app,window,[])
    }
    func activate(_ entry:WindowEntry)->Bool {
        guard Self.trusted,let app=entry.app,!app.isTerminated,let w=entry.element else {return false}
        if AX.bool(w,kAXMinimizedAttribute) { _ = AX.set(w,kAXMinimizedAttribute,kCFBooleanFalse) }
        if app.isHidden {app.unhide()}
        let ok=app.activate(options:[.activateIgnoringOtherApps])
        let raise=AX.action(w,kAXRaiseAction)
        _=AX.set(w,kAXMainAttribute,kCFBooleanTrue)
        return ok || raise
    }
    func minimize(_ entry:WindowEntry)->Bool {
        guard Self.trusted,let w=entry.element else{return false}
        return AX.set(w,kAXMinimizedAttribute,AX.bool(w,kAXMinimizedAttribute) ? kCFBooleanFalse:kCFBooleanTrue)
    }
    func fullscreen(_ entry:WindowEntry)->Bool {
        guard Self.trusted,let w=entry.element else{return false}
        return AX.set(w,"AXFullScreen",AX.bool(w,"AXFullScreen") ? kCFBooleanFalse:kCFBooleanTrue)
    }
    func close(_ entry:WindowEntry)->Bool {
        guard Self.trusted,let w=entry.element,let button=AX.element(w,kAXCloseButtonAttribute) else{return false}
        return AX.action(button,kAXPressAction)
    }
    func hide(_ entry:WindowEntry) { if Self.trusted { entry.app?.hide() } }
    private func same(_ u:Undo,_ e:WindowEntry)->Bool {
        guard let app=e.app,!app.isTerminated,let element=e.element else{return false}
        return u.pid==app.processIdentifier && u.launched==app.launchDate && CFEqual(u.element,element)
    }
    func resize(_ e:WindowEntry,to target:CGRect,remember:Bool=true)->Bool {
        guard Self.trusted,let w=e.element,let app=e.app,!app.isTerminated,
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
        let posOK=AX.set(w,kAXPositionAttribute,pv)
        _=AX.set(w,kAXSizeAttribute,sv)
        guard let actual=AX.frame(w) else{return false}
        return sizeOK && posOK && abs(actual.minX-target.minX)<6 && abs(actual.minY-target.minY)<6 &&
              abs(actual.width-target.width)<6 && abs(actual.height-target.height)<6
    }
    func place(_ e:WindowEntry, _ command:Placement,gap:CGFloat,displayIndex:Int?=nil)->Bool {
        guard let w=e.element,let f=AX.frame(w) else{return false}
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
        let dest=displayIndex ?? index
        guard areas.indices.contains(dest),let target=command.fraction?.frame(in:areas[dest],gap:gap) else{return false}
        return resize(e,to:target)
    }
    func custom(_ e:WindowEntry,_ fraction:FractionFrame,gap:CGFloat)->Bool {
        guard let w=e.element,let f=AX.frame(w),let i=Geometry.screenIndex(for:f,areas:Self.workAreas),
              let target=fraction.frame(in:Self.workAreas[i],gap:gap) else{return false}
        return resize(e,to:target)
    }
    func saveLayout(name:String,windows:[WindowEntry])->SavedLayout {
        let areas=Self.workAreas, ids=Self.displayIDs
        let slots=windows.compactMap {w -> LayoutSlot? in
            guard !w.bundleID.isEmpty,!w.title.isEmpty,!w.minimized,!w.fullscreen,let f=w.element.flatMap(AX.frame),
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

@MainActor final class ThumbnailCapture {
    private var task: Task<Void,Never>?
    func stop(){task?.cancel();task=nil}
    func start(_ entries:[WindowEntry],deliver:@escaping(UUID,NSImage)->Void) {
        stop()
        guard CGPreflightScreenCaptureAccess() else{return}
        let targets=Array(entries.compactMap { e in e.captureID.map { (e.id,$0) } }.prefix(16))
        guard !targets.isEmpty else{return}
        task=Task {
            guard let sc=try? await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true) else{return}
            for (id,windowID) in targets {
                guard !Task.isCancelled else{return}
                guard let window=sc.windows.first(where:{$0.windowID==windowID}) else{continue}
                let c=SCStreamConfiguration()
                let aspect=max(window.frame.width,1)/max(window.frame.height,1)
                c.width=max(1,Int(min(320,240*aspect)))
                c.height=max(1,Int(min(240,320/aspect)))
                c.showsCursor=false
                let filter=SCContentFilter(desktopIndependentWindow:window)
                if let image=try? await SCScreenshotManager.captureImage(contentFilter:filter,configuration:c),!Task.isCancelled {
                    deliver(id,NSImage(cgImage:image,size:.zero))
                }
            }
        }
    }
}
