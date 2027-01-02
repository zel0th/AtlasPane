import AppKit
import CoreGraphics
import ApplicationServices
import Carbon
import AtlasPaneCore

extension SwitcherShortcut {
    var label:String {
        switch self{case .option:return "⌥Tab";case .controlOption:return "⌃⌥Tab";case .command:return "⌘Tab"}
    }
    func matches(_ flags:NSEvent.ModifierFlags)->Bool {
        matches(command:flags.contains(.command),option:flags.contains(.option),control:flags.contains(.control))
    }
    func held(_ flags:NSEvent.ModifierFlags)->Bool {
        held(command:flags.contains(.command),option:flags.contains(.option),control:flags.contains(.control))
    }
}
enum Command: UInt32,CaseIterable {
    case windows=1, launcher, layout, left, right, top, bottom, maximize, restore, nextDisplay, previousDisplay, windowsBack, launcherF4, shrink, enlarge
    case upperLeft,upperRight,lowerLeft,lowerRight,leftThird,middleThird,rightThird,leftTwoThirds,rightTwoThirds,center
    var placement:Placement? {
        switch self {
        case .left:return .left;case .right:return .right;case .top:return .top;case .bottom:return .bottom
        case .maximize:return .maximize;case .restore:return .restore;case .nextDisplay:return .nextDisplay
        case .previousDisplay:return .previousDisplay;case .shrink:return .shrink;case .enlarge:return .enlarge
        case .upperLeft:return .upperLeft;case .upperRight:return .upperRight;case .lowerLeft:return .lowerLeft;case .lowerRight:return .lowerRight
        case .leftThird:return .leftThird;case .middleThird:return .middleThird;case .rightThird:return .rightThird
        case .leftTwoThirds:return .leftTwoThirds;case .rightTwoThirds:return .rightTwoThirds;case .center:return .center;default:return nil
        }
    }
}
extension Command {
    init?(action:ShortcutAction){
        switch action{case .launcher:self = .launcher;case .layout:self = .layout
        default:guard let p=action.placement,let value=Self.allCases.first(where:{$0.placement==p}) else{return nil};self=value}
    }
}
extension ShortcutAction {
    var title:String{
        switch self{case .launcher:return L("Application launcher","Меню приложений");case .layout:return L("Open layout settings","Настройки раскладок");default:return placement?.text ?? rawValue}
    }
}
struct Shortcut {let command:Command,key:UInt32,modifiers:UInt32}
extension Placement {
    var shortcutLabel:String?{ShortcutAction(rawValue:rawValue)?.defaults?.label}
    var shortcutHint:String{shortcutLabel ?? L("No shortcut assigned","Сочетание не назначено")}
}
final class HotKeys {
    private var handler:EventHandlerRef?
    private var keys:[EventHotKeyRef]=[]
    private(set) var registered=Set<Command>()
    private let onPress:(Command)->Void
    init(onPress:@escaping(Command)->Void){self.onPress=onPress}
    deinit{stop()}
    @discardableResult func start(shortcut:SwitcherShortcut,launcherF4:Bool=false,switcherOnly:Bool=false,launcherF4Only:Bool=false,profile:ShortcutProfile=ShortcutProfile(),onlyAction:ShortcutAction?=nil)->Int {
        stop()
        var spec=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let code=InstallEventHandler(GetApplicationEventTarget(),{ _,event,userData in
            guard let data=userData,let event else{return OSStatus(eventNotHandledErr)}
            var id=EventHotKeyID(signature:0,id:0)
            let status=GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                         nil,MemoryLayout<EventHotKeyID>.size,nil,&id)
            guard status==noErr,id.signature==0x4154504E,let command=Command(rawValue:id.id) else{return OSStatus(eventNotHandledErr)}
            let owner=Unmanaged<HotKeys>.fromOpaque(data).takeUnretainedValue()
            DispatchQueue.main.async{owner.onPress(command)}
            return noErr
        },1,&spec,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard code==noErr else{return Command.allCases.count}
        let opt=UInt32(optionKey), ctrl=UInt32(controlKey), shift=UInt32(shiftKey)
        let switcherModifiers=shortcut == .controlOption ? ctrl|opt : opt
        var shortcutList:[Shortcut]=[
            .init(command:.windows,key:UInt32(kVK_Tab),modifiers:switcherModifiers),
            .init(command:.windowsBack,key:UInt32(kVK_Tab),modifiers:switcherModifiers|shift)]
        shortcutList.append(contentsOf:ShortcutAction.allCases.compactMap{action->Shortcut? in
            guard let command=Command(action:action),let chord=profile.binding(action) else{return nil}
            return .init(command:command,key:chord.key,modifiers:chord.modifiers)
        })
        if launcherF4 {shortcutList.append(.init(command:.launcherF4,key:UInt32(kVK_F4),modifiers:0))}
        if switcherOnly {shortcutList=shortcutList.filter{$0.command == .windows || $0.command == .windowsBack}}
        if launcherF4Only {shortcutList=shortcutList.filter{$0.command == .launcherF4}}
        if let onlyAction{guard let command=Command(action:onlyAction) else{stop();return 1};shortcutList=shortcutList.filter{$0.command==command}}
        // Command-Tab is owned by macOS, not a Carbon registration. Only
        // the explicit Command mode installs the isolated event tap below.
        if shortcut == .command {shortcutList.removeAll{$0.command == .windows || $0.command == .windowsBack}}
        for s in shortcutList {
            var ref:EventHotKeyRef?
            let id=EventHotKeyID(signature:0x4154504E,id:s.command.rawValue)
            if RegisterEventHotKey(s.key,s.modifiers,id,GetApplicationEventTarget(),0,&ref)==noErr,let ref {
                keys.append(ref);registered.insert(s.command)
            }
        }
        return shortcutList.count-keys.count
    }
    func stop(){
        for key in keys{UnregisterEventHotKey(key)};keys.removeAll();registered.removeAll()
        if let handler{RemoveEventHandler(handler);self.handler=nil}
    }
}

// User-selected Command-Tab replacement only. Other key events pass straight
// through; no text decoding, logging or storage. The tap runs on the main run
// loop, dispatches just the matched command and is removed when disabled.
final class CommandTabMonitor {
    private var port:CFMachPort?
    private var source:CFRunLoopSource?
    private let onPress:(Command)->Void
    private let onUnavailable:()->Void
    init(onPress:@escaping(Command)->Void,onUnavailable:@escaping()->Void){
        self.onPress=onPress;self.onUnavailable=onUnavailable
    }
    deinit{stop()}
    func start()->Bool {
        stop()
        // Do not attempt a potentially prompting tap unless the explicit
        // access preflights are already positive.
        guard PlatformWindowAccess.permitsConsumingTap(),CGPreflightListenEventAccess() else{return false}
        let mask=CGEventMask(1)<<CGEventType.keyDown.rawValue
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
            eventsOfInterest:mask,callback:{_,type,event,context in
                guard let context else{return Unmanaged.passUnretained(event)}
                let owner=Unmanaged<CommandTabMonitor>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    // Do not automatically override an OS/user disabled tap.
                    DispatchQueue.main.async{[weak owner] in owner?.onUnavailable()}
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown,event.getIntegerValueField(.keyboardEventKeycode)==Int64(kVK_Tab) else{
                    return Unmanaged.passUnretained(event)
                }
                let flags=event.flags
                guard SwitcherShortcut.command.matches(command:flags.contains(.maskCommand),option:flags.contains(.maskAlternate),control:flags.contains(.maskControl)) else{return Unmanaged.passUnretained(event)}
                guard PlatformWindowAccess.permitsConsumingTap(),CGPreflightListenEventAccess() else{
                    // No longer authorized: leave the OS shortcut untouched.
                    DispatchQueue.main.async{[weak owner] in owner?.onUnavailable()}
                    return Unmanaged.passUnretained(event)
                }
                let command:Command=flags.contains(.maskShift) ? .windowsBack:.windows
                DispatchQueue.main.async{[weak owner] in owner?.onPress(command)}
                return nil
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
final class F4LauncherMonitor {
    private var port:CFMachPort?
    private var source:CFRunLoopSource?
    private var pressState=F4PressState()
#if ATLAS_LAUNCHER_QA
    private(set) var qaEvents:[String]=[]
    private func trace(_ event:String){if qaEvents.count<24{qaEvents.append(event)}}
#endif
    private let onPress:()->Void
    private let onUnavailable:()->Void
    init(onPress:@escaping()->Void,onUnavailable:@escaping()->Void){
        self.onPress=onPress;self.onUnavailable=onUnavailable
    }
    deinit{stop()}
    static func unmodifiedF4(_ event:CGEvent)->Bool{
        event.getIntegerValueField(.keyboardEventKeycode)==Int64(kVK_F4) &&
        event.flags.intersection([.maskCommand,.maskAlternate,.maskControl,.maskShift]).isEmpty
    }
    func start()->Bool{
        stop()
        guard PlatformWindowAccess.permitsConsumingTap(),CGPreflightListenEventAccess() else{return false}
        let mask=(CGEventMask(1)<<CGEventType.keyDown.rawValue)|(CGEventMask(1)<<CGEventType.keyUp.rawValue)
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
            eventsOfInterest:mask,callback:{_,type,event,context in
                guard let context else{return Unmanaged.passUnretained(event)}
                let owner=Unmanaged<F4LauncherMonitor>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput{
#if ATLAS_LAUNCHER_QA
                    owner.trace("tapDisabled")
#endif
                    owner.pressState.reset()
                    DispatchQueue.main.async{[weak owner] in owner?.onUnavailable()}
                    return Unmanaged.passUnretained(event)
                }
                // Do no permission work for other keys; never inspect characters.
                guard (type == .keyDown || type == .keyUp),
                      event.getIntegerValueField(.keyboardEventKeycode)==Int64(kVK_F4) else{
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyUp ? owner.pressState.claimed:F4LauncherMonitor.unmodifiedF4(event) else{
                    if type == .keyDown{
                        // A distinct modified press belongs to macOS, including
                        // its keyUp after an earlier owned release was lost.
                        _=owner.pressState.press(autorepeat:event.getIntegerValueField(.keyboardEventAutorepeat) != 0,eligible:false)
                    }
#if ATLAS_LAUNCHER_QA
                    owner.trace(type == .keyUp ? "unownedUp":"modifiedDown")
#endif
                    return Unmanaged.passUnretained(event)
                }
                guard PlatformWindowAccess.permitsConsumingTap(),CGPreflightListenEventAccess() else{
                    owner.pressState.reset()
#if ATLAS_LAUNCHER_QA
                    owner.trace("permissionLost")
#endif
                    DispatchQueue.main.async{[weak owner] in owner?.onUnavailable()}
                    return Unmanaged.passUnretained(event)
                }
                if type == .keyUp{
                    _=owner.pressState.release()
#if ATLAS_LAUNCHER_QA
                    owner.trace("ownedUp")
#endif
                    return nil
                }
                let decision=owner.pressState.press(autorepeat:event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
#if ATLAS_LAUNCHER_QA
                owner.trace(decision.dispatch ? "dispatchDown":decision.consume ? "consumeRepeat":"unownedRepeat")
#endif
                if decision.dispatch{DispatchQueue.main.async{[weak owner] in owner?.onPress()}}
                return decision.consume ? nil:Unmanaged.passUnretained(event)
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
        source=nil;port=nil;pressState.reset()
    }
}
@MainActor final class DragSnap {
    private var monitor:Any?
    private var down:CGPoint?
    private var candidate:(WindowEntry,CGRect)?
    private let engine:WindowEngine
    var gap:CGFloat=0
    init(engine:WindowEngine){self.engine=engine}
    func configure(enabled:Bool) {
        stop()
        guard enabled,PlatformWindowAccess.permitsGlobalEventMonitor() else{return}
        monitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]) { [weak self] event in
            // AppKit delivers event monitor callbacks on the main thread.
            MainActor.assumeIsolated {self?.handle(event)}
        }
    }
    func stop() {if let monitor {NSEvent.removeMonitor(monitor)};monitor=nil;down=nil;candidate=nil}
    private func handle(_ event:NSEvent) {
        let pointer=WindowEngine.pointer()
        switch event.type {
        case .leftMouseDown:
            guard PlatformWindowAccess.permitsGlobalEventMonitor() else{stop();return}
            down=pointer;candidate=nil
        case .leftMouseDragged:
            guard candidate==nil,let start=down,hypot(pointer.x-start.x,pointer.y-start.y)>10 else{return}
            guard let e=engine.focused(),let w=e.element,let frame=AX.frame(w),!e.fullscreen,!e.minimized,
                  // Restrict to a titlebar-originating movement, not content,
                  // window controls, or resize handles. Opt-in only.
                  start.x>frame.minX+88,start.x<frame.maxX-12,start.y>frame.minY-30,start.y<frame.minY+44 else{
                down=nil;return
            }
            candidate=(e,frame)
        case .leftMouseUp:
            defer{down=nil;candidate=nil}
            guard let (e,before)=candidate,let w=e.element,
                  let current=engine.focused(),let live=current.element,CFEqual(w,live),
                  current.app?.processIdentifier==e.app?.processIdentifier,let after=AX.frame(live),
                  hypot(after.minX-before.minX,after.minY-before.minY)>4,
                  abs(after.width-before.width)<6,abs(after.height-before.height)<6 else{return}
            let displays=WindowEngine.displayFrames
            guard let i=displays.firstIndex(where:{$0.insetBy(dx:-14,dy:-14).contains(pointer)}),
                  let action=Geometry.snap(at:pointer,display:displays[i]) else{return}
            _=engine.place(e,action,gap:gap,displayIndex:i)
        default:break
        }
    }
}

enum AppCatalog {
    static func entry(at url:URL)->AppEntry?{
        guard url.isFileURL,url.pathExtension.lowercased()=="app" else{return nil}
        let canonical=url.resolvingSymlinksInPath().standardizedFileURL
        guard let bundle=Bundle(url:canonical) else{return nil}
        let localized=bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String
        let name=localized ?? bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ??
            bundle.object(forInfoDictionaryKey:"CFBundleName") as? String ?? canonical.deletingPathExtension().lastPathComponent
        return AppEntry(path:canonical.path,name:name,bundleID:bundle.bundleIdentifier ?? "",
                        category:bundle.object(forInfoDictionaryKey:"LSApplicationCategoryType") as? String)
    }
    static func scan(extraRoots:[String]=[])->[AppEntry] {
        let fm=FileManager.default
        let roots=[URL(fileURLWithPath:"/Applications",isDirectory:true),
                   URL(fileURLWithPath:"/System/Applications",isDirectory:true),
                   fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications",isDirectory:true)] + extraRoots.prefix(16).map{URL(fileURLWithPath:$0,isDirectory:true)}
        var result:[AppEntry]=[];var seen=Set<String>()
        func walk(_ root:URL,depth:Int) {
            guard depth<=2,result.count<1200,
                  let urls=try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles]) else{return}
            for u in urls where result.count<1200 {
                if u.pathExtension.lowercased()=="app" {
                    guard let entry=Self.entry(at:u),seen.insert(entry.id).inserted else{continue}
                    result.append(entry)
                } else if depth<2,u.pathExtension.isEmpty,
                          let values=try? u.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
                          values.isDirectory==true,values.isSymbolicLink != true {
                    walk(u,depth:depth+1)
                }
            }
        }
        for root in roots{walk(root,depth:0)}
        return result
    }
}

@MainActor final class IconCache {
    private let cache=NSCache<NSString,NSImage>()
#if ATLAS_MODE_QA
    private(set) var qaModeIconHits=0,qaModeIconMisses=0
    private(set) var qaModeDistinctFiles=Set<String>()
#endif
    // Launcher cells never synchronously resolve file icons on the UI thread.
    // Only two worker jobs can run at once; duplicate requests share one job.
    private struct PendingLauncherIcon {
        let job:BlockOperation
        let token:UUID
        var waiters:[UUID:CheckedContinuation<NSImage?,Never>]
    }
    private let launcherWorkers:OperationQueue = {
        let queue=OperationQueue()
        queue.name="AtlasPane.launcher-icons"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount=2
        return queue
    }()
    private var launcherPending:[String:PendingLauncherIcon]=[:]
    private var launcherEnabled=false
#if ATLAS_MODE_QA
    private(set) var qaModeLauncherIconCompleted=0
    var qaModeLauncherPendingCount:Int{launcherPending.count}
#endif
    func setLauncherIconWork(_ enabled:Bool){
        launcherEnabled=enabled
        if !enabled{cancelLauncherIconWork()}
    }
    private func cancelLauncherIconWork(){
        let old=launcherPending
        launcherPending.removeAll()
        launcherWorkers.cancelAllOperations()
        for request in old.values{
            for waiter in request.waiters.values{waiter.resume(returning:nil)}
        }
    }
    private func launcherIconKey(path:String,pixels:Int)->String{"file:"+path+":"+String(pixels)}
    func launcherIcon(path:String?,symbol:String,pixels:Int) async -> NSImage?{
        guard launcherEnabled,!Task.isCancelled else{return nil}
        guard let path else{return icon(path:nil,fixtureSymbol:symbol,pixelSize:pixels)}
        let key=launcherIconKey(path:path,pixels:pixels)
        if let cached=cache.object(forKey:key as NSString){
#if ATLAS_MODE_QA
            qaModeIconHits+=1
#endif
            return cached
        }
        let waiter=UUID()
        return await withTaskCancellationHandler(operation:{
            await withCheckedContinuation{(continuation:CheckedContinuation<NSImage?,Never>) in
                guard launcherEnabled,!Task.isCancelled else{continuation.resume(returning:nil);return}
                // Recheck after the suspension boundary before enqueueing.
                if let cached=cache.object(forKey:key as NSString){
                    continuation.resume(returning:cached);return
                }
                if var request=launcherPending[key]{
                    request.waiters[waiter]=continuation;launcherPending[key]=request;return
                }
#if ATLAS_MODE_QA
                qaModeIconMisses+=1
                if path.contains("/ModeApps/"){qaModeDistinctFiles.insert(path)}
#endif
                let token=UUID()
                let job=BlockOperation{[weak self] in
                    // File icon lookup is documented thread-safe. Each job
                    // draws its own copied image in its own bitmap context.
                    let raster=autoreleasepool{Self.launcherRaster(path:path,pixels:pixels)}
                    DispatchQueue.main.async{[weak self] in
                        self?.finishLauncherIcon(key:key,token:token,pixels:pixels,raster:raster)
                    }
                }
                launcherPending[key]=PendingLauncherIcon(job:job,token:token,waiters:[waiter:continuation])
                launcherWorkers.addOperation(job)
            }
        },onCancel:{[weak self] in
            Task{@MainActor in self?.cancelLauncherWaiter(key:key,id:waiter)}
        })
    }
    private func cancelLauncherWaiter(key:String,id:UUID){
        guard var request=launcherPending[key],let waiter=request.waiters.removeValue(forKey:id) else{return}
        if request.waiters.isEmpty{
            launcherPending.removeValue(forKey:key);request.job.cancel()
        }else{launcherPending[key]=request}
        waiter.resume(returning:nil)
    }
    private func finishLauncherIcon(key:String,token:UUID,pixels:Int,raster:CGImage?){
        guard let request=launcherPending[key],request.token==token else{return}
        launcherPending.removeValue(forKey:key)
        let image=raster.map{NSImage(cgImage:$0,size:NSSize(width:CGFloat(pixels)/2,height:CGFloat(pixels)/2))}
        if let image,let raster{
            cache.setObject(image,forKey:key as NSString,cost:raster.bytesPerRow*raster.height)
#if ATLAS_MODE_QA
            qaModeLauncherIconCompleted+=1
#endif
        }
        for waiter in request.waiters.values{waiter.resume(returning:image)}
    }
    nonisolated private static func launcherRaster(path:String,pixels:Int)->CGImage?{
        guard let source=NSWorkspace.shared.icon(forFile:path).copy() as? NSImage,
              let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context=NSGraphicsContext(bitmapImageRep:rep) else{return nil}
        NSGraphicsContext.saveGraphicsState()
        defer{NSGraphicsContext.restoreGraphicsState()}
        NSGraphicsContext.current=context
        context.imageInterpolation = .high
        let rect=CGRect(x:0,y:0,width:CGFloat(pixels),height:CGFloat(pixels))
        context.cgContext.clear(rect)
        source.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
        return rep.cgImage
    }
    init(){cache.countLimit=192;cache.totalCostLimit=48*1024*1024}
    func icon(path:String?,bundleID:String?=nil,fixtureSymbol:String="app.fill",pixelSize:Int=128)->NSImage {
        let pixels=pixelSize<=64 ? 64 : pixelSize<=128 ? 128 : 256
        let key=(path.map{"file:"+$0} ?? "symbol:"+fixtureSymbol)+":"+String(pixels)
        if let existing=cache.object(forKey:key as NSString){
#if ATLAS_MODE_QA
            qaModeIconHits+=1
#endif
            return existing
        }
#if ATLAS_MODE_QA
        qaModeIconMisses+=1
        if let path,path.contains("/ModeApps/"){qaModeDistinctFiles.insert(path)}
#endif
        let source=path.map{NSWorkspace.shared.icon(forFile:$0)} ?? NSImage(systemSymbolName:fixtureSymbol,accessibilityDescription:nil) ?? NSImage(size:NSSize(width:48,height:48))
        // Synthetic symbols remain vector; real file icons get one concrete
        // HiDPI raster instead of an NSImage drawing closure on every draw.
        if path==nil {cache.setObject(source,forKey:key as NSString,cost:pixels*pixels*4);return source}
        guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context=NSGraphicsContext(bitmapImageRep:rep) else{return source}
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context;context.imageInterpolation = NSImageInterpolation.high
        let rect=CGRect(x:0,y:0,width:CGFloat(pixels),height:CGFloat(pixels))
        context.cgContext.clear(rect)
        source.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        let size=NSSize(width:CGFloat(pixels)/2,height:CGFloat(pixels)/2);rep.size=size
        let image=NSImage(size:size);image.addRepresentation(rep)
        cache.setObject(image,forKey:key as NSString,cost:rep.bytesPerRow*rep.pixelsHigh)
        return image
    }
    // Only the explicit synthetic fixture resolves a fixed set of system bundle IDs.
    // No application inventory or user content is read by the fixture.
    func fixturePath(bundleID:String)->String?{
#if ATLAS_MODE_QA
        if ProcessInfo.processInfo.environment["ATLAS_MODE_QA"]=="1",
           Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QAMode",
           bundleID.hasPrefix("demo.atlas.mode."),let n=Int(bundleID.dropFirst("demo.atlas.mode.".count)),(0..<128).contains(n){
            return Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("ModeApps").appendingPathComponent(String(format:"Fixture%03d.app",n)).path
        }
#endif
        guard bundleID.hasPrefix("com.apple.") else{return nil}
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundleID)?.path
    }
    func fixtureSymbol(bundleID:String)->String{
        switch bundleID {
        case "com.apple.Terminal":return "terminal.fill"
        case "com.apple.Safari":return "safari"
        case "com.apple.finder":return "folder.fill"
        case "com.apple.Notes":return "note.text"
        case "com.apple.iCal":return "calendar"
        case "com.apple.mail":return "envelope.fill"
        case "com.apple.Maps":return "map.fill"
        case "com.apple.Photos":return "photo.fill"
        case "com.apple.Music":return "music.note"
        case "com.apple.SystemSettings":return "gearshape.fill"
        case "com.apple.Preview":return "photo.on.rectangle"
        case "demo.folio":return "book.closed.fill"
        default:return "app.fill"
        }
    }
    func clear(){cancelLauncherIconWork();cache.removeAllObjects()}
}
