import Foundation
import CoreGraphics

// Persist the explicit shortcut without losing the previous Ctrl-Option preference.
public enum SwitcherShortcut:String,CaseIterable,Codable,Hashable {
    case option, controlOption, command
    public static func load(raw:String?,legacyAlternative:Bool)->Self {
        raw.flatMap(Self.init(rawValue:)) ?? (legacyAlternative ? .controlOption:.option)
    }
    // Shift only determines direction. Ignore Caps Lock, but never claim a
    // different Control/Option/Command shortcut.
    public func matches(command:Bool,option:Bool,control:Bool)->Bool {
        switch self {
        case .option:return option && !command && !control
        case .controlOption:return control && option && !command
        case .command:return command && !option && !control
        }
    }
    public func held(command:Bool,option:Bool,control:Bool)->Bool {
        switch self {
        case .option:return option
        case .controlOption:return option && control
        case .command:return command
        }
    }
}
public enum SwitcherOrder:String,CaseIterable,Codable,Hashable {
    case recent, application
}

public struct SwitcherVisibility:Equatable {
    public var minimized:Bool, hidden:Bool, fullscreen:Bool
    public init(minimized:Bool=true,hidden:Bool=true,fullscreen:Bool=true){
        self.minimized=minimized;self.hidden=hidden;self.fullscreen=fullscreen
    }
    public func includes(minimized:Bool,hidden:Bool,fullscreen:Bool)->Bool {
        (!minimized || self.minimized) && (!hidden || self.hidden) && (!fullscreen || self.fullscreen)
    }
}

public enum SwitcherStyle:String,CaseIterable,Codable,Hashable {
    case thumbnails, icons, titles
}

// Layout only changes when the window catalog or selected style changes;
// no display polling or per-thumbnail resizing.
public enum SwitcherGrid {
    public static func columns(count:Int,width:CGFloat,style:SwitcherStyle)->Int {
        guard style != .titles else{return 1}
        let ideal:CGFloat = style == .icons ? 106:260
        let finiteWidth=width.isFinite ? max(0,min(width,100_000)):0
        let capacity=max(1,Int(max(0,finiteWidth-24)/ideal))
        return min(max(1,count),min(style == .icons ? 9:5,capacity))
    }
    public static func panelSize(count:Int,available:CGSize,style:SwitcherStyle,searchable:Bool=false)->CGSize {
        let n=max(1,count)
        let maxWidth=available.width.isFinite ? max(1,available.width-48):1
        let maxHeight=available.height.isFinite ? max(1,available.height-48):1
        let ideal:CGFloat=style == .icons ? 106:260
        let cols=columns(count:n,width:maxWidth,style:style)
        let rows=(n-1)/cols+1
        let width:CGFloat=style == .titles ? 560:max(340,CGFloat(cols)*ideal+24)
        let row:CGFloat=style == .icons ? 116:(style == .titles ? 44:184)
        return CGSize(width:min(maxWidth,width),height:min(maxHeight,min(CGFloat(rows),style == .titles ? 9:3)*row+52+(searchable ? 38:0)))
    }
}

public struct LauncherItem:Identifiable,Equatable {
    public let app:AppEntry?
    public let folder:String?
    public let members:[AppEntry]
    public var id:String {
        if let app{return "app:"+app.id}
        return "folder:"+(folder ?? "")
    }
    public static func group(entries:[AppEntry],folderByID:[String:String],groupFolders:Bool)->[LauncherItem] {
        if !groupFolders{return entries.map{LauncherItem(app:$0,folder:nil,members:[])}}
        var grouped:[String:[AppEntry]]=[:]
        for app in entries {
            if let folder=folderByID[app.id],!folder.isEmpty{grouped[folder,default:[]].append(app)}
        }
        var seen=Set<String>()
        return entries.compactMap{app in
            guard let folder=folderByID[app.id],let members=grouped[folder] else{return LauncherItem(app:app,folder:nil,members:[])}
            guard seen.insert(folder).inserted else{return nil}
            return LauncherItem(app:nil,folder:folder,members:members)
        }
    }
    public static func pageCount(total:Int,columns:Int,rows:Int)->Int {
        let capacity=max(1,min(10,max(1,columns))*min(8,max(1,rows)))
        return total<=0 ? 1:(total-1)/capacity+1
    }
}

public enum LauncherOrdering:String,CaseIterable,Codable,Hashable {
    case custom, alphabetical
}
public enum LauncherDisplayArea:String,CaseIterable,Codable,Hashable {
    case workArea, includeDockArea
    // The full-screen launcher can cover only its own display's menu-bar
    // strip, while workArea still preserves all Dock reservations. No
    // presentation options or global settings need to change.
    public func frame(display:CGRect,visible:CGRect,coverMenuBar:Bool=false)->CGRect {
        let safe=display.intersection(visible)
        guard !display.isEmpty,!display.isInfinite,!display.isNull,!safe.isNull,!safe.isEmpty else{return visible}
        let top=coverMenuBar ? display.maxY:safe.maxY
        let reserved=self == .workArea ? safe:display
        return CGRect(x:reserved.minX,y:reserved.minY,width:reserved.width,height:top-reserved.minY)
    }
}

// One projection only, not an unbounded per-query cache. The model invalidates
// when the source catalog or organizer changes, and releases it on panel close.
public struct LauncherProjectionCache {
    private struct Key:Equatable {
        let query:String, folder:String?, showHidden:Bool, searchHidden:Bool, customOrder:Bool
    }
    private var cached:(key:Key,items:[LauncherItem])?
    public init(){}
    public mutating func invalidate(){cached=nil}
    public static func project(apps:[AppEntry],organizer:Organizer,query:String,folder:String?,showHidden:Bool,searchHidden:Bool,customOrder:Bool=true)->[LauncherItem]{
        let entries=organizer.entries(apps,query:query,folder:query.isEmpty ? folder:nil,showHidden:showHidden || (!query.isEmpty && searchHidden),customOrder:customOrder)
        return LauncherItem.group(entries:entries,folderByID:organizer.folders,groupFolders:query.isEmpty && folder==nil)
    }
    public mutating func items(apps:[AppEntry],organizer:Organizer,query:String,folder:String?,showHidden:Bool,searchHidden:Bool,customOrder:Bool=true)->[LauncherItem]{
        let key=Key(query:query,folder:folder,showHidden:showHidden,searchHidden:searchHidden,customOrder:customOrder)
        if let cached,cached.key==key{return cached.items}
        let result=Self.project(apps:apps,organizer:organizer,query:query,folder:folder,showHidden:showHidden,searchHidden:searchHidden,customOrder:customOrder)
        cached=(key,result);return result
    }
}

public struct LauncherGridCell:Identifiable,Equatable {
    public let index:Int,item:LauncherItem?
    public var id:String{item?.id ?? "empty:"+String(index)}
}
// Explicit linear positions, stable across page/column changes; only a single
// root projection. Reserve a bounded grid and never lossy-truncate the catalog.
public enum LauncherFreeGrid {
    public static let maxSlots=2400
    public static func cells(items:[LauncherItem],saved:[String:Int],padding:Int)->[LauncherGridCell]{
        let step=max(1,min(80,padding))
        var placed:[Int:LauncherItem]=[:],pending:[LauncherItem]=[]
        for item in items{
            if let slot=saved[item.id],slot>=0,slot<maxSlots,placed[slot]==nil{placed[slot]=item}
            else{pending.append(item)}
        }
        var next=(placed.keys.max() ?? -1)+1
        var gap=0
        for item in pending{
            if next<maxSlots{placed[next]=item;next+=1}
            else{
                while placed[gap] != nil{gap+=1}
                placed[gap]=item
            }
        }
        let used=(placed.keys.max() ?? -1)+1
        // At least one visible empty destination, but never create an unbounded
        // sparse array because of imported positions.
        let length=min(max(maxSlots,items.count),max(step,((used+step)/step)*step))
        return (0..<length).map{LauncherGridCell(index:$0,item:placed[$0])}
    }
    public static func move(_ id:String,to destination:Int,cells:[LauncherGridCell])->[String:Int]?{
        guard destination>=0,destination<maxSlots,
              let source=cells.first(where:{$0.item?.id==id}),source.index != destination,
              source.index<maxSlots,let target=cells.first(where:{$0.index==destination}) else{return nil}
        var result:[String:Int]=[:]
        for cell in cells{
            if let item=cell.item,cell.index<maxSlots{result[item.id]=cell.index}
        }
        result[id]=destination
        if let occupant=target.item{result[occupant.id]=source.index}
        return result
    }
}

public extension Organizer {
    var validForImport:Bool {
        let ids=Array(favorites)+Array(hidden)+Array(folders.keys)+Array(aliases.keys)+order
        guard ids.count<=7200,folders.count<=1200,aliases.count<=1200,order.count<=1200,
              favorites.count<=1200,hidden.count<=1200 else{return false}
        if let freeSlots {
            guard freeSlots.count<=1200,freeSlots.keys.allSatisfy({$0.utf8.count<=4103 && ($0.hasPrefix("app:") || $0.hasPrefix("folder:"))}),
                  freeSlots.values.allSatisfy({$0>=0 && $0<LauncherFreeGrid.maxSlots}),Set(freeSlots.values).count==freeSlots.count else{return false}
        }
        return ids.allSatisfy{!$0.isEmpty && $0.utf8.count<=4096}
            && folders.values.allSatisfy{!$0.isEmpty && $0.count<=60}
            && aliases.values.allSatisfy{!$0.isEmpty && $0.count<=80}
            && Set(order).count==order.count
    }
}


// Shared cyclic selection arithmetic for live selection and steps buffered
// while a fresh window catalog is in flight. No allocation or polling.
public enum SwitcherSelection {
    public static func index(start:Int,steps:Int,count:Int)->Int? {
        guard count>0 else{return nil}
        func normalized(_ x:Int)->Int {
            let r=x % count
            return r<0 ? r+count:r
        }
        let a=normalized(start),b=normalized(steps)
        // Reduce before addition, also safe for adversarial Int.max inputs.
        return a>=count-b ? a-(count-b):a+b
    }
    public static func accumulate(_ pending:Int,delta:Int)->Int {
        let (value,overflow)=pending.addingReportingOverflow(delta)
        return overflow ? (delta>0 ? Int.max:Int.min):value
    }
}


// Launcher restoration is evaluated only on opening; no timer, observer or
// background work. The timestamp belongs to the current app session.
public enum LauncherResumePolicy:String,CaseIterable,Codable,Hashable {
    case alwaysFirst, afterFiveMinutes, remember
    private static let preferenceKey="launcherResumePolicy"
    public static func load(from store:UserDefaults)->Self {
        Self(rawValue:store.string(forKey:preferenceKey) ?? "") ?? .afterFiveMinutes
    }
    public func save(to store:UserDefaults){
        store.set(rawValue,forKey:Self.preferenceKey)
    }
    public func resets(lastClosed:Date?,now:Date)->Bool {
        guard let lastClosed else{return true}
        let elapsed=now.timeIntervalSince(lastClosed)
        guard elapsed.isFinite,elapsed>=0 else{return true}
        switch self {
        case .alwaysFirst:return true
        case .afterFiveMinutes:return elapsed>=300
        case .remember:return false
        }
    }
}
