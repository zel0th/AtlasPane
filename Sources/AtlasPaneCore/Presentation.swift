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

/// One saved preference for the whole thumbnail collection. No per-window
/// settings, display name/ID persistence or change to the bounded capture cache.
public enum SwitcherThumbnailSize {
    public static let range=70...150
    public static let step=10
    public static let standard=100
    private static let key="switcherThumbnailPercent"
    public static func normalized(_ value:Int)->Int {
        min(range.upperBound,max(range.lowerBound,value))
    }
    public static func scale(_ value:Int)->CGFloat { CGFloat(normalized(value))/100 }
    public static func adjusted(_ value:Int,larger:Bool)->Int {
        normalized(normalized(value)+(larger ? step : -step))
    }
    public static func load(from store:UserDefaults)->Int {
        normalized(store.object(forKey:key) as? Int ?? standard)
    }
    public static func save(_ value:Int,to store:UserDefaults){store.set(normalized(value),forKey:key)}
}

// Layout changes only for the catalog, selected style or explicit shared size;
// no display polling, per-thumbnail resizing or re-capture.
public enum SwitcherGrid {
    private static func idealWidth(style:SwitcherStyle,thumbnailPercent:Int)->CGFloat {
        style == .icons ? 106:(260*SwitcherThumbnailSize.scale(thumbnailPercent)).rounded()
    }
    public static func previewHeight(thumbnailPercent:Int)->CGFloat {
        132*SwitcherThumbnailSize.scale(thumbnailPercent)
    }
    public static func tileMaximumWidth(style:SwitcherStyle,thumbnailPercent:Int)->CGFloat {
        style == .titles ? 540:(style == .icons ? 110:280*SwitcherThumbnailSize.scale(thumbnailPercent))
    }
    public static func columns(count:Int,width:CGFloat,style:SwitcherStyle,thumbnailPercent:Int=SwitcherThumbnailSize.standard)->Int {
        guard style != .titles else{return 1}
        let ideal=idealWidth(style:style,thumbnailPercent:thumbnailPercent)
        let finiteWidth=width.isFinite ? max(0,min(width,100_000)):0
        let capacity=max(1,Int(max(0,finiteWidth-24)/ideal))
        return min(max(1,count),min(style == .icons ? 9:5,capacity))
    }
    public static func panelSize(count:Int,available:CGSize,style:SwitcherStyle,searchable:Bool=false,thumbnailPercent:Int=SwitcherThumbnailSize.standard)->CGSize {
        let n=max(1,count)
        let maxWidth=available.width.isFinite ? max(1,available.width-48):1
        let maxHeight=available.height.isFinite ? max(1,available.height-48):1
        let ideal=idealWidth(style:style,thumbnailPercent:thumbnailPercent)
        let cols=columns(count:n,width:maxWidth,style:style,thumbnailPercent:thumbnailPercent)
        let rows=(n-1)/cols+1
        let minimum:CGFloat=style == .thumbnails ? max(240,340*SwitcherThumbnailSize.scale(thumbnailPercent)):340
        let width:CGFloat=style == .titles ? 560:max(minimum,CGFloat(cols)*ideal+24)
        let row:CGFloat=style == .icons ? 116:(style == .titles ? 44:52+previewHeight(thumbnailPercent:thumbnailPercent))
        let sizeControls:CGFloat=style == .thumbnails && count>0 ? 30:0
        return CGSize(width:min(maxWidth,width),height:min(maxHeight,min(CGFloat(rows),style == .titles ? 9:3)*row+52+sizeControls+(searchable ? 38:0)))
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
    case custom, alphabetical, usage
}
public enum LauncherFolderPlacement:String,CaseIterable,Codable,Hashable {
    case mixed, foldersFirst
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
        let query:String, folder:String?, showHidden:Bool, searchHidden:Bool
        let ordering:LauncherOrdering, folderPlacement:LauncherFolderPlacement
    }
    private var cached:(key:Key,items:[LauncherItem])?
    public init(){}
    public mutating func invalidate(){cached=nil}

    // Compatibility for the pure fixture and existing callers. showHidden now
    // means the dedicated hidden-only screen, not 'mix both catalogs'.
    public static func project(apps:[AppEntry],organizer:Organizer,query:String,folder:String?,showHidden:Bool,searchHidden:Bool,customOrder:Bool=true)->[LauncherItem]{
        project(apps:apps,organizer:organizer,query:query,folder:folder,showHidden:showHidden,searchHidden:searchHidden,
                ordering:customOrder ? .custom:.alphabetical)
    }
    public static func project(apps:[AppEntry],organizer:Organizer,query:String,folder:String?,showHidden:Bool,searchHidden:Bool,
                               ordering:LauncherOrdering,folderPlacement:LauncherFolderPlacement = .mixed,usage:[String:Int]=[:])->[LauncherItem]{
        let source=showHidden ? apps.filter{organizer.hidden.contains($0.id)}:apps
        let grouped=query.isEmpty && folder==nil && !showHidden
        // Explicit hidden search is the only exception to visible-only root
        // browsing, and never leaks visible items into the hidden screen.
        let selected=query.isEmpty && !showHidden ? folder:nil
        let includeHidden=showHidden || (!query.isEmpty && searchHidden)
        let entries=ordering == .custom ? organizer.entries(source,query:query,folder:selected,showHidden:includeHidden):source.filter{app in
            (includeHidden || !organizer.hidden.contains(app.id)) && (selected==nil || organizer.folders[app.id]==selected) &&
            Search.matches(query,fields:[organizer.name(app),app.name,app.bundleID])
        }
        var items=LauncherItem.group(entries:entries,folderByID:organizer.folders,groupFolders:grouped)
        let roots=grouped ? organizer.rootOrder ?? []:(folder != nil && query.isEmpty && !showHidden ? organizer.order.map{"app:"+$0}:[])
        let folderFirst=grouped && folderPlacement == .foldersFirst
        var rootRank:[String:Int]=[:]
        if ordering == .custom {
            for (i,id) in roots.enumerated() where rootRank[id]==nil {rootRank[id]=i}
        }
        // Compute usage once per tile, not inside the sort comparator. Folder
        // usage is the sum of its currently visible members. Counts are bounded.
        func label(_ item:LauncherItem)->String{item.app.map(organizer.name) ?? item.folder ?? ""}
        func count(_ item:LauncherItem)->Int{
            if let app=item.app{return min(1_000_000,max(0,usage[app.id] ?? 0))}
            return item.members.reduce(0){min(1_000_000,$0+min(1_000_000,max(0,usage[$1.id] ?? 0)))}
        }
        if ordering != .custom || !rootRank.isEmpty || folderFirst{
            let ranked=items.enumerated().map{(index:$0.offset,item:$0.element,
                label:label($0.element),count:ordering == .usage ? count($0.element):0)}
            items=ranked.sorted{a,b in
                if folderFirst && (a.item.folder != nil) != (b.item.folder != nil){return a.item.folder != nil}
                if ordering == .custom {
                    let ra=rootRank[a.item.id] ?? Int.max,rb=rootRank[b.item.id] ?? Int.max
                    return ra==rb ? a.index<b.index:ra<rb
                }
                if ordering == .usage && a.count != b.count{return a.count>b.count}
                let cmp=a.label.localizedStandardCompare(b.label)
                return cmp == .orderedSame ? a.item.id<b.item.id:cmp == .orderedAscending
            }.map(\.item)
        }
        return items
    }
    public mutating func items(apps:[AppEntry],organizer:Organizer,query:String,folder:String?,showHidden:Bool,searchHidden:Bool,customOrder:Bool=true)->[LauncherItem]{
        items(apps:apps,organizer:organizer,query:query,folder:folder,showHidden:showHidden,searchHidden:searchHidden,
              ordering:customOrder ? .custom:.alphabetical)
    }
    public mutating func items(apps:[AppEntry],organizer:Organizer,query:String,folder:String?,showHidden:Bool,searchHidden:Bool,
                               ordering:LauncherOrdering,folderPlacement:LauncherFolderPlacement = .mixed,usage:[String:Int]=[:])->[LauncherItem]{
        // Callers invalidate on catalog/layout/usage mutations. Keys are bounded;
        // never hash the whole catalog or usage dictionary on every scroll read.
        let key=Key(query:query,folder:folder,showHidden:showHidden,searchHidden:searchHidden,ordering:ordering,folderPlacement:folderPlacement)
        if let cached,cached.key==key{return cached.items}
        let result=Self.project(apps:apps,organizer:organizer,query:query,folder:folder,showHidden:showHidden,searchHidden:searchHidden,
                                ordering:ordering,folderPlacement:folderPlacement,usage:usage)
        cached=(key,result);return result
    }
}

public enum LauncherUsageCounter{
    // One bounded local count per app, not timestamps, history or telemetry.
    public static func record(_ id:String,counts:[String:Int],valid:Set<String>)->[String:Int]?{
        guard valid.contains(id),id.utf8.count<=4096 else{return nil}
        var result=counts
        if result[id]==nil && result.count>=1200 {
            result=result.filter{valid.contains($0.key)}
            if result.count>=1200 {
                guard let oldest=result.keys.min(by:{a,b in
                    let ra=result[a] ?? 0,rb=result[b] ?? 0
                    return ra==rb ? a<b:ra<rb
                }) else{return nil}
                result.removeValue(forKey:oldest)
            }
        }
        let count=min(999_999,max(0,result[id] ?? 0))
        result[id]=count+1
        return result==counts ? nil:result
    }
}

public enum LauncherDropZone:Equatable{
    case before, center, after
    // Central icon area creates/joins a folder; the left/right edge and
    // whitespace above/below the icon move the tile. Invalid points fail closed.
    public static func at(location:CGPoint,size:CGSize)->Self?{
        guard size.width.isFinite,size.height.isFinite,size.width>0,size.height>0,
              location.x.isFinite,location.y.isFinite,location.x>=0,location.x<=size.width,
              location.y>=0,location.y<=size.height else{return nil}
        let x=location.x/size.width,y=location.y/size.height
        if x>=0.26 && x<=0.74 && y>=0.13 && y<=0.87{return .center}
        return x<0.5 ? .before:.after
    }
}

// Resolve one actual visible tile from the local pointer's release position.
// No pasteboard payload, no offscreen match, and no ambiguous target.
public struct LauncherPointerHit:Equatable {
    public let id:String
    public let zone:LauncherDropZone
    public static func resolve(point:CGPoint,viewport:CGRect,tiles:[String:CGRect],excluding source:String)->Self?{
        guard point.x.isFinite,point.y.isFinite,!viewport.isNull,!viewport.isInfinite,viewport.contains(point) else{return nil}
        var found:Self?
        for (id,rect) in tiles where id != source && !rect.isNull && !rect.isInfinite && rect.contains(point){
            guard found==nil,
                  let zone=LauncherDropZone.at(location:CGPoint(x:point.x-rect.minX,y:point.y-rect.minY),size:rect.size) else{return nil}
            found=Self(id:id,zone:zone)
        }
        return found
    }
}

// Broad local categories rather than heuristics on localized app names.
// No filesystem/network access; both applications must agree.
public enum LauncherFolderCategory {
    public static func suggestedName(_ a:AppEntry,_ b:AppEntry,russian:Bool)->String?{
        func bucket(_ category:String?)->String?{
            guard let category,category.hasPrefix("public.app-category.") else{return nil}
            let key=String(category.dropFirst("public.app-category.".count))
            switch key{
            case "productivity","business","finance","reference":return "office"
            case "music","video","photography","graphics-design","entertainment":return "media"
            case "utilities","developer-tools":return "utilities"
            case "social-networking":return "social"
            case "education":return "education"
            case "lifestyle","healthcare-fitness","medical":return "lifestyle"
            case "news","weather":return "information"
            case "travel","navigation":return "travel"
            case "books":return "books"
            case "sports":return "sports"
            case "games":return "games"
            default:return key.hasSuffix("-games") ? "games":nil
            }
        }
        guard let key=bucket(a.category),bucket(b.category)==key else{return nil}
        let labels:[String:(String,String)]=[
            "office":("Office","Офис"),"media":("Media","Медиа"),"utilities":("Utilities","Утилиты"),
            "social":("Social","Общение"),"education":("Education","Образование"),
            "lifestyle":("Lifestyle","Образ жизни"),"information":("Information","Информация"),
            "travel":("Travel","Путешествия"),"books":("Books","Книги"),"sports":("Sports","Спорт"),
            "games":("Games","Игры")]
        guard let label=labels[key] else{return nil}
        return russian ? label.1:label.0
    }
}

public enum LauncherLayoutEdit {
    private static func preserveOrder(_ visible:[String],old:[String])->[String]{
        var seen=Set<String>()
        return Array((visible+old).filter{seen.insert($0).inserted}.prefix(1200))
    }
    // A folder is keyed by its name in every persisted structure. Rename all
    // references together, including unavailable/hidden members and sparse cells.
    public static func normalizedFolderName(_ proposed:String)->String?{
        let name=proposed.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !name.isEmpty,name.count<=60,!name.unicodeScalars.contains(where:{
            CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
        }) else{return nil}
        return name
    }
    private static func folderKey(_ name:String)->String{
        name.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
    }
    private static func storedFolderNames(_ organizer:Organizer)->[String]{
        let ids=(organizer.rootOrder ?? [])+Array((organizer.freeSlots ?? [:]).keys)
        return Array(organizer.folders.values)+ids.filter{$0.hasPrefix("folder:")}.map{String($0.dropFirst(7))}
    }
    public static func renameFolder(_ old:String,to proposed:String,organizer:Organizer)->Organizer?{
        guard let name=normalizedFolderName(proposed),name != old,organizer.folders.values.contains(old),
              !organizer.folders.values.contains(where:{$0 != old && folderKey($0)==folderKey(name)}) else{return nil}
        let oldID="folder:"+old,newID="folder:"+name
        var result=organizer
        for (id,folder) in organizer.folders where folder==old{result.folders[id]=name}
        if let previous=organizer.rootOrder {
            // Any newID without live members is a stale imported key; retain
            // the old folder's position, not the stale position.
            result.rootOrder=previous.filter{$0 != newID}.map{$0==oldID ? newID:$0}
        }
        if var previous=organizer.freeSlots{
            let position=previous.removeValue(forKey:oldID)
            previous.removeValue(forKey:newID)
            if let position{previous[newID]=position}
            result.freeSlots=previous
        }
        return result.validForImport ? result:nil
    }
    // Release a member into the root. When one member remains, dissolve the
    // folder and give the remaining member its former slot. Membership counts
    // include hidden and unavailable paths; their hidden flags never change.
    public static func moveOut(_ source:String,folder:String,organizer:Organizer,
                               mixedItems:[LauncherItem],sparseItems:[LauncherItem]?=nil,
                               allowHiddenSource:Bool=false)->Organizer?{
        guard source.hasPrefix("app:") else{return nil}
        let path=String(source.dropFirst(4)),folderID="folder:"+folder
        let hiddenSource=organizer.hidden.contains(path)
        guard organizer.folders[path]==folder,(!hiddenSource || allowHiddenSource),
              Set(mixedItems.map(\.id)).count==mixedItems.count,
              !mixedItems.contains(where:{$0.id==source}) else{return nil}
        let tile=mixedItems.first(where:{$0.id==folderID})
        guard hiddenSource || tile?.members.contains(where:{$0.id==path})==true else{return nil}
        var result=organizer
        result.folders.removeValue(forKey:path)
        let remaining=result.folders.filter{$0.value==folder}.map(\.key)
        let keepFolder=remaining.count>1
        let survivor=remaining.count==1 ? remaining.first:nil
        if let survivor{result.folders.removeValue(forKey:survivor)}
        let inheritedID=survivor.map{"app:"+$0} ?? source
        let released=survivor == nil ? [source]:[inheritedID,source]
        let releasedSet=Set(released)
        var ids=mixedItems.map(\.id).filter{!releasedSet.contains($0)}
        if let index=ids.firstIndex(of:folderID){
            if keepFolder{ids.insert(source,at:index+1)}
            else{ids.replaceSubrange(index...index,with:released)}
            let previous=(organizer.rootOrder ?? []).filter{!releasedSet.contains($0) && (keepFolder || $0 != folderID)}
            result.rootOrder=preserveOrder(ids,old:previous)
        }else{
            // All members can be hidden. Do not materialize unrelated hidden
            // apps or change visible positions; retain any saved folder rank.
            guard hiddenSource else{return nil}
            if var previous=organizer.rootOrder {
                previous.removeAll{releasedSet.contains($0)}
                if let index=previous.firstIndex(of:folderID){
                    if keepFolder{previous.insert(source,at:index+1)}
                    else{previous.replaceSubrange(index...index,with:released)}
                }else{previous.append(contentsOf:released)}
                result.rootOrder=preserveOrder(previous,old:[])
            }
        }
        if let saved=organizer.freeSlots{
            guard let sparseItems,Set(sparseItems.map(\.id))==Set(mixedItems.map(\.id)),
                  var positions=LauncherFreeGrid.snapshot(items:sparseItems,saved:saved) else{return nil}
            let folderSlot=positions[folderID] ?? (hiddenSource ? saved[folderID]:nil)
            var excluded=releasedSet
            if !keepFolder{positions.removeValue(forKey:folderID);excluded.insert(folderID)}
            if let folderSlot{
                let otherSaved=saved.filter{!excluded.contains($0.key) && $0.key != folderID}
                var unavailable=Set(positions.values).union(otherSaved.values)
                // The old folder's occupied slot is the survivor's position,
                // even if the survivor will remain hidden until explicitly shown.
                if !keepFolder,!Set(positions.values).contains(folderSlot){positions[inheritedID]=folderSlot;unavailable.insert(folderSlot)}
                for id in released where positions[id]==nil{
                    let forward=(folderSlot+1)..<LauncherFreeGrid.maxSlots
                    guard let available=forward.first(where:{!unavailable.contains($0)}) ??
                        (0...folderSlot).first(where:{!unavailable.contains($0)}) else{return nil}
                    positions[id]=available;unavailable.insert(available)
                }
            }else if !hiddenSource{return nil}
            // No saved slot for an invisible folder: leave visible geometry
            // unchanged. Released hidden apps appear normally when restored.
            guard let reconciled=LauncherFreeGrid.preservingInactive(active:positions,saved:saved,excluding:excluded) else{return nil}
            result.freeSlots=reconciled
        }
        return result.validForImport ? result:nil
    }
    // The assign/remove sheet (including hidden search and legacy views) uses
    // the same departure transaction as the pointer and context-menu routes.
    public static func assignMembership(_ path:String,to destination:String?,organizer:Organizer,
                                        mixedItems:[LauncherItem],sparseItems:[LauncherItem]?=nil)->Organizer?{
        let source="app:"+path
        guard !path.isEmpty,path.utf8.count<=4096,
              destination.map({normalizedFolderName($0)==$0}) ?? true else{return nil}
        let old=organizer.folders[path]
        guard old != destination else{return nil}
        var result=organizer
        if let old{
            guard let released=moveOut(source,folder:old,organizer:organizer,mixedItems:mixedItems,
                                       sparseItems:sparseItems,allowHiddenSource:true) else{return nil}
            result=released
        }
        if let destination{
            let folderID="folder:"+destination
            let existing=result.folders.values.contains(destination)
            result.folders[path]=destination
            if var rank=result.rootOrder{
                let sourceIndex=rank.firstIndex(of:source)
                if !existing,let sourceIndex{
                    rank[sourceIndex]=folderID
                    // An imported stale folder key must not move this tile.
                    result.rootOrder=preserveOrder(rank.enumerated().filter{$0.offset==sourceIndex || $0.element != folderID}.map(\.element),old:[])
                }else{result.rootOrder=rank.filter{$0 != source}}
            }
            if var slots=result.freeSlots{
                if let sourceSlot=slots.removeValue(forKey:source),!existing{slots[folderID]=sourceSlot}
                result.freeSlots=slots
            }
        }
        return result.validForImport ? result:nil
    }
    public static func uniqueFolderName(_ base:String,existing:[String])->String{
        let name=String((normalizedFolderName(base) ?? "New Folder").prefix(54))
        let used=Set(existing.map(folderKey))
        if !used.contains(folderKey(name)){return name}
        for suffix in 2...3601{
            let candidate=name+" "+String(suffix)
            if !used.contains(folderKey(candidate)){return candidate}
        }
        return name+" "+String(UUID().uuidString.prefix(5))
    }
    // Operate on the exact rendered projection. When folders are partitioned,
    // a separate mixed projection preserves the positions of the other kind.
    // The sparse projection reconstructs the *previous* custom free grid;
    // automatic dense sorting must not compact or reposition its saved gaps.
    public static func drop(source:String,target:String,zone:LauncherDropZone,items:[LauncherItem],
                            organizer:Organizer,inFolder:Bool,folderPlacement:LauncherFolderPlacement,
                            newFolderName:String,slots:[String:Int]?=nil,mixedItems:[LauncherItem]?=nil,
                            sparseItems:[LauncherItem]?=nil)->Organizer?{
        guard source != target,let a=items.first(where:{$0.id==source}),let b=items.first(where:{$0.id==target}) else{return nil}
        var result=organizer,ids=items.map(\.id)
        let mixed=mixedItems ?? items
        let saved=slots ?? organizer.freeSlots
        let center=zone == .center
        if !inFolder {
            // The projections may differ only by order, never membership.
            let expected=Set(ids)
            guard expected.count==ids.count,mixed.count==ids.count,Set(mixed.map(\.id))==expected else{return nil}
            if let sparseItems{
                guard sparseItems.count==ids.count,Set(sparseItems.map(\.id))==expected else{return nil}
            }
        }
        if !inFolder,center,let app=a.app {
            // Moving onto an existing folder or another app has no nesting.
            let folder:String
            if let existing=b.folder{
                folder=existing
            }else if let other=b.app {
                folder=uniqueFolderName(newFolderName,existing:storedFolderNames(organizer))
                result.folders[other.id]=folder
            }else{return nil}
            result.folders[app.id]=folder
            let folderID="folder:"+folder
            // The folder inherits the target's position in mixed mode.
            ids=mixed.map(\.id).filter{$0 != source}
            guard let index=ids.firstIndex(of:target) else{return nil}
            ids[index]=folderID
            let previous=(result.rootOrder ?? []).filter{$0 != source && $0 != target}
            result.rootOrder=preserveOrder(ids,old:previous)
            if let saved{
                guard var positions=LauncherFreeGrid.snapshot(items:sparseItems ?? mixed,saved:saved),
                      let targetSlot=positions[target] else{return nil}
                positions.removeValue(forKey:source);positions.removeValue(forKey:target)
                positions[folderID]=targetSlot
                guard let reconciled=LauncherFreeGrid.preservingInactive(active:positions,saved:saved,excluding:[source,target,folderID]) else{return nil}
                result.freeSlots=reconciled
            }
            return result
        }
        // A separate folders-first preference is an explicit partition, not
        // an invitation to silently change that preference when dragging.
        let sameKind=(a.folder != nil) == (b.folder != nil)
        guard inFolder || folderPlacement == .mixed || sameKind else{return nil}
        ids.removeAll{$0==source}
        guard let targetIndex=ids.firstIndex(of:target) else{return nil}
        ids.insert(source,at:targetIndex+(zone == .after ? 1:0))
        guard ids != items.map(\.id) else{return nil}
        if inFolder {
            let byID=Dictionary(uniqueKeysWithValues:items.compactMap{item in item.app.map{(item.id,$0.id)}})
            let paths=ids.compactMap{byID[$0]}
            result.order=preserveOrder(paths,old:result.order)
        }else{
            // In folders-first mode, reorder just that category in the mixed
            // logical order. Toggling back must not group every folder first.
            let selectedKind=a.folder != nil
            let affected=Set(mixed.filter{folderPlacement == .mixed || ($0.folder != nil) == selectedKind}.map(\.id))
            if folderPlacement == .foldersFirst {
                let ranked=ids.filter{affected.contains($0)}
                var cursor=0
                ids=mixed.map{item in
                    guard affected.contains(item.id) else{return item.id}
                    defer{cursor+=1};return ranked[cursor]
                }
            }
            result.rootOrder=preserveOrder(ids,old:result.rootOrder ?? [])
            if let saved{
                guard var positions=LauncherFreeGrid.snapshot(items:sparseItems ?? mixed,saved:saved) else{return nil}
                // Rotate only the affected category's occupied cells, from
                // source to target; never renumber gaps or the other category.
                let current=positions.filter{affected.contains($0.key)}.sorted{$0.value<$1.value}
                let occupied=current.map(\.value)
                var ranked=current.map(\.key)
                ranked.removeAll{$0==source}
                guard let index=ranked.firstIndex(of:target),ranked.count+1==occupied.count else{return nil}
                ranked.insert(source,at:index+(zone == .after ? 1:0))
                for (id,slot) in zip(ranked,occupied){positions[id]=slot}
                guard let reconciled=LauncherFreeGrid.preservingInactive(active:positions,saved:saved) else{return nil}
                result.freeSlots=reconciled
            }
        }
        return result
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
    // Materialize the exact occupied cells only for an accepted edit, not on
    // mode changes or reads. The catalog is bounded to 1200 apps.
    public static func snapshot(items:[LauncherItem],saved:[String:Int])->[String:Int]?{
        guard items.count<=1200,Set(items.map(\.id)).count==items.count else{return nil}
        let occupied=cells(items:items,saved:saved,padding:1).compactMap{cell in
            cell.item.map{($0.id,cell.index)}
        }
        guard occupied.count==items.count,occupied.allSatisfy({$0.1>=0 && $0.1<maxSlots}) else{return nil}
        return Dictionary(uniqueKeysWithValues:occupied)
    }
    // Preserve stored but currently unshown tiles when their positions remain
    // available. Active assignments win a conflict; malformed imported
    // positions never survive reconciliation.
    public static func preservingInactive(active:[String:Int],saved:[String:Int],excluding:Set<String> = [])->[String:Int]?{
        func valid(_ id:String,_ index:Int)->Bool{
            id.utf8.count<=4103 && (id.hasPrefix("app:") || id.hasPrefix("folder:")) && index>=0 && index<maxSlots
        }
        var occupied=Set(active.values)
        guard active.count<=1200,occupied.count==active.count,active.allSatisfy({valid($0.key,$0.value)}) else{return nil}
        var result=active
        for (id,index) in saved.sorted(by:{$0.key<$1.key}) where result.count<1200 {
            guard result[id]==nil,!excluding.contains(id),valid(id,index),occupied.insert(index).inserted else{continue}
            result[id]=index
        }
        return result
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
        if let rootOrder {
            guard rootOrder.count<=1200,Set(rootOrder).count==rootOrder.count,rootOrder.allSatisfy({$0.utf8.count<=4103 && ($0.hasPrefix("app:") || $0.hasPrefix("folder:"))}) else{return false}
        }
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
