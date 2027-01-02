import Foundation

/// Spatial navigation operates on the same row-major projection as the UI,
/// including sparse empty cells. No global input or layout polling.
public enum LauncherNavigation {
    public enum Direction: Equatable { case left, right, up, down }
    public struct Target: Equatable {
        public let id: String
        public let page: Int
    }
    public static func target(cells:[String?],focused:String?,page:Int,columns:Int,rows:Int,paged:Bool,direction:Direction)->Target? {
        let cols=max(1,min(10,columns)),height=max(1,min(8,rows)),capacity=cols*height
        guard !cells.isEmpty else{return nil}
        let currentPage=max(0,min(page,(cells.count-1)/capacity))
        func result(_ index:Int)->Target?{
            guard let id=cells[index] else{return nil}
            return Target(id:id,page:paged ? index/capacity:0)
        }
        let start=focused.flatMap{id in cells.firstIndex(where:{$0==id})}
        if start == nil || (paged && start.map{$0/capacity != currentPage} == true){
            let first=paged ? currentPage*capacity:0
            let end=paged ? min(cells.count,first+capacity):cells.count
            if let index=(first..<end).first(where:{cells[$0] != nil}){return result(index)}
            // Sparse all-empty pages can be crossed without selecting a gap.
            let search:AnySequence<Int>
            if direction == .left || direction == .up {search=AnySequence((0..<first).reversed())}
            else {search=AnySequence(end..<cells.count)}
            return search.first(where:{cells[$0] != nil}).flatMap(result)
        }
        guard let index=start else{return nil}
        switch direction{
        case .left:
            return (0..<index).reversed().first(where:{cells[$0] != nil}).flatMap(result)
        case .right:
            return ((index+1)..<cells.count).first(where:{cells[$0] != nil}).flatMap(result)
        case .up,.down:
            let row=index/cols,column=index%cols,last=(cells.count-1)/cols
            let sign=direction == .up ? -1:1
            var next=row+sign
            while next>=0 && next<=last{
                let occupied=(next*cols..<min(cells.count,(next+1)*cols)).filter{cells[$0] != nil}
                if let chosen=occupied.min(by:{abs($0%cols-column)<abs($1%cols-column)}){return result(chosen)}
                next+=sign
            }
            return nil
        }
    }
}

/// A batch is an in-memory transaction over the established membership edit
/// implementation. Never writes application files or publishes partial edits.
public enum LauncherBulkEdit {
    public enum Operation { case hide, reveal, moveToRoot, moveToFolder(String), group(String) }
    public static func apply(_ operation:Operation,paths:[String],apps:[AppEntry],organizer:Organizer,freePlacement:Bool)->Organizer? {
        apply(operation,paths:paths,apps:apps,organizer:organizer,freePlacement:freePlacement,projectRoot:rootProjection)
    }
    // Opt-in diagnostic entry point. Identical algorithm, real projector;
    // benchmark may count calls without modifying the UI/model or state.
    static func rootProjection(_ apps:[AppEntry],_ organizer:Organizer)->[LauncherItem]{
        LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,
            showHidden:false,searchHidden:false,ordering:.custom,folderPlacement:.mixed)
    }
    static func apply(_ operation:Operation,paths:[String],apps:[AppEntry],organizer:Organizer,freePlacement:Bool,
                      projectRoot:([AppEntry],Organizer)->[LauncherItem])->Organizer? {
        let selected=Set(paths)
        guard !selected.isEmpty,selected.count==paths.count,paths.count<=1200,
              selected.isSubset(of:Set(apps.map(\.id))) else{return nil}
        var next=organizer
        let destination:String?
        switch operation{
        case .hide:
            guard selected.isDisjoint(with:organizer.hidden) else{return nil}
            next.hidden.formUnion(selected)
            return next.validForImport ? next:nil
        case .reveal:
            guard selected.isSubset(of:organizer.hidden) else{return nil}
            next.hidden.subtract(selected)
            return next.validForImport ? next:nil
        case .moveToRoot:
            guard selected.isDisjoint(with:organizer.hidden),paths.allSatisfy({organizer.folders[$0] != nil}) else{return nil}
            destination=nil
        case .moveToFolder(let folder):
            guard selected.isDisjoint(with:organizer.hidden),organizer.folders.values.contains(folder) else{return nil}
            destination=folder
        case .group(let proposed):
            guard paths.count>=2,selected.isDisjoint(with:organizer.hidden),paths.allSatisfy({organizer.folders[$0]==nil}) else{return nil}
            let savedIDs=(organizer.rootOrder ?? [])+Array((organizer.freeSlots ?? [:]).keys)
            let savedFolders=savedIDs.filter{$0.hasPrefix("folder:")}.map{String($0.dropFirst(7))}
            destination=LauncherLayoutEdit.uniqueFolderName(proposed,existing:Array(organizer.folders.values)+savedFolders)
        }
        if freePlacement || next.freeSlots != nil {
            let saved=next.freeSlots ?? [:]
            let initial=projectRoot(apps,next)
            guard let positions=LauncherFreeGrid.snapshot(items:initial,saved:saved),
                  let reconciled=LauncherFreeGrid.preservingInactive(active:positions,saved:saved) else{return nil}
            next.freeSlots=reconciled
        }
        // Capture visible dense root order before a new group so its first
        // selected tile keeps its existing rank, including when rank was nil.
        if next.rootOrder==nil {
            let initial=projectRoot(apps,next)
            next.rootOrder=initial.map(\.id)
        }
        for path in paths{
            // The penultimate-member rule may already have released a later
            // selected member. It is not a failure or a second mutation.
            if next.folders[path]==destination{continue}
            let mixed=projectRoot(apps,next)
            let sparse=next.freeSlots.map{_ in mixed}
            guard let edited=LauncherLayoutEdit.assignMembership(path,to:destination,organizer:next,
                mixedItems:mixed,sparseItems:sparse) else{return nil}
            next=edited
        }
        return next != organizer && next.validForImport ? next:nil
    }
}

/// Undo is deliberately one-step and fails closed if a subsequent edit or
/// preference change no longer matches the state that this edit produced.
public struct LauncherUndoRecord {
    public let before:Organizer, after:Organizer
    public let beforeOrdering:LauncherOrdering, afterOrdering:LauncherOrdering
    public init(before:Organizer,after:Organizer,beforeOrdering:LauncherOrdering,afterOrdering:LauncherOrdering){
        self.before=before;self.after=after;self.beforeOrdering=beforeOrdering;self.afterOrdering=afterOrdering
    }
    public func matches(_ current:Organizer,ordering:LauncherOrdering)->Bool{
        current==after && ordering==afterOrdering
    }
}
