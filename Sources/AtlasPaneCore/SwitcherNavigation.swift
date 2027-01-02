import Foundation

public enum SwitcherArrow:CaseIterable,Equatable {case left,right,up,down}

/// The grid renders every row centered, including an incomplete final row.
/// Left/right never wrap. Up/down choose the nearest horizontal tile in the
/// adjacent row (ties choose the left tile), not a flat MRU +/-1 step.
public enum SwitcherSpatialNavigation {
    public static func index(current:Int?,direction:SwitcherArrow,count:Int,columns:Int)->Int? {
        guard count>0 else{return nil}
        guard let current,(0..<count).contains(current) else{return 0}
        // SwitcherGrid supports at most nine columns. Bound external callers
        // too, so centered-coordinate arithmetic never overflows.
        let cols=max(1,min(9,min(columns,count)))
        let start=current-current%cols,offset=current-start,length=min(cols,count-start)
        switch direction {
        case .left:return offset>0 ? current-1:current
        case .right:return offset+1<length ? current+1:current
        case .up,.down:
            let targetStart:Int
            if direction == .up {
                guard start>=cols else{return current};targetStart=start-cols
            }else{
                guard count-start>cols else{return current};targetStart=start+cols
            }
            let targetLength=min(cols,count-targetStart)
            let centeredX2=2*offset-(length-1)
            let targetOffset=max(0,min(targetLength-1,(centeredX2+targetLength-1)/2))
            return targetStart+targetOffset
        }
    }
}

public enum SwitcherEscapeAction:Equatable {case clearQuery,leaveSearch,dismiss}

/// Per-opening input policy only. Typing or clicking into search is explicit
/// intent to keep the panel open, even after the hotkey modifier is released.
/// Both local and global flagsChanged can deliver the same release; only the
/// first armed release commits. No timers or keyboard observation here.
public struct SwitcherKeyboardSession:Equatable {
    public private(set) var releaseArmed=false
    public private(set) var searching=false
    public private(set) var acceptsHeldText=false
    public init(){}
    public mutating func begin(holdToCommit:Bool){
        releaseArmed=holdToCommit;searching=false;acceptsHeldText=false
    }
    public mutating func enterSearch(modifierHeld:Bool){
        if releaseArmed && modifierHeld{acceptsHeldText=true}
        releaseArmed=false;searching=true
    }
    /// Returns true at most once per opening, and never after entering search.
    public mutating func modifierReleased()->Bool {
        let commit=releaseArmed;releaseArmed=false;acceptsHeldText=false;return commit
    }
    public mutating func explicitCommit(){releaseArmed=false;acceptsHeldText=false}
    public mutating func escape(hasQuery:Bool)->SwitcherEscapeAction {
        guard searching else{return .dismiss}
        if hasQuery{return .clearQuery}
        searching=false;acceptsHeldText=false;return .leaveSearch
    }
}
