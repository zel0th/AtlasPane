import AppKit
import ApplicationServices
import CoreGraphics

// External to the fixture's main run loop. Fail closed on process identity,
// foreground, trust, and ambiguous control matches. Never prompt for permission.
func die(_ message:String,_ code:Int32=2)->Never{print(message);exit(code)}
let args=CommandLine.arguments
guard args.count==4,let pid=pid_t(args[1]),pid>0,
      let app=NSRunningApplication(processIdentifier:pid),
      app.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher",
      !app.isTerminated,NSWorkspace.shared.frontmostApplication?.processIdentifier==pid,
      AXIsProcessTrusted() else{die("preflight: fixture foreground or AX unavailable")}
let action=args[2],identifier=args[3]
guard ["press","visible","scroll"].contains(action),identifier.hasPrefix("launcher.") else{die("invalid request")}
func get(_ e:AXUIElement,_ key:String)->CFTypeRef?{
    var value:CFTypeRef?
    return AXUIElementCopyAttributeValue(e,key as CFString,&value) == .success ? value:nil
}
func string(_ e:AXUIElement,_ key:String)->String?{get(e,key) as? String}
func frame(_ e:AXUIElement)->CGRect?{
    guard let p=get(e,kAXPositionAttribute),CFGetTypeID(p)==AXValueGetTypeID(),
          let s=get(e,kAXSizeAttribute),CFGetTypeID(s)==AXValueGetTypeID() else{return nil}
    var point=CGPoint.zero,size=CGSize.zero
    guard AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size),
          size.width>0,size.height>0,[point.x,point.y,size.width,size.height].allSatisfy(\.isFinite) else{return nil}
    return CGRect(origin:point,size:size)
}
let root=AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(root,0.12)
guard let windows=get(root,kAXWindowsAttribute) as? [AXUIElement],
      let raw=get(root,kAXFocusedWindowAttribute),CFGetTypeID(raw)==AXUIElementGetTypeID() else{die("focused fixture window unavailable")}
let window=raw as! AXUIElement
var windowPID:pid_t=0
guard windows.contains(where:{CFEqual($0,window)}),AXUIElementGetPid(window,&windowPID) == .success,
      windowPID==pid,let viewport=frame(window) else{die("exact owned window unavailable")}
var stack=[window],matches:[AXUIElement]=[],scrollAreas:[CGRect]=[],count=0
let deadline=ProcessInfo.processInfo.systemUptime+2
while let item=stack.popLast(),count<1800,ProcessInfo.processInfo.systemUptime<deadline{
    count+=1
    AXUIElementSetMessagingTimeout(item,0.12)
    var owner:pid_t=0
    guard AXUIElementGetPid(item,&owner) == .success,owner==pid else{continue}
    let role=string(item,kAXRoleAttribute)
    if role==kAXScrollAreaRole,let rect=frame(item),viewport.intersects(rect){scrollAreas.append(rect.intersection(viewport))}
    if string(item,kAXIdentifierAttribute)==identifier,let rect=frame(item),
       viewport.contains(CGPoint(x:rect.midX,y:rect.midY)){
        if (action=="scroll" && role==kAXScrollAreaRole) || (action != "scroll" && role==kAXButtonRole){
            if !matches.contains(where:{CFEqual($0,item)}){matches.append(item)}
        }
    }
    if let children=get(item,kAXChildrenAttribute) as? [AXUIElement]{stack.append(contentsOf:children.prefix(300).reversed())}
}
guard matches.count==1,let item=matches.first,let rect=frame(item),
      NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else{die("unique visible control not proven, matches=\(matches.count) visited=\(count)")}
if identifier.hasPrefix("launcher.item."),!scrollAreas.isEmpty,
   !scrollAreas.contains(where:{$0.contains(CGPoint(x:rect.midX,y:rect.midY))}){
    die("item center outside visible scroll area")
}
if action=="press"{
    guard AXUIElementPerformAction(item,kAXPressAction as CFString) == .success else{die("AXPress refused")}
}else if action=="scroll"{
    // Prefer a supported native AX action; if not offered, post one scroll only
    // to the exact disposable PID over its proven owned visible scroll area.
    if AXUIElementPerformAction(item,"AXScrollDownByPage" as CFString) != .success {
        guard CGPreflightPostEventAccess(),
              let event=CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:-780,wheel2:0,wheel3:0) else{die("scroll preflight unavailable")}
        event.location=CGPoint(x:rect.midX,y:rect.midY)
        event.postToPid(pid)
    }
}
print("verified \(action) \(identifier)")
