/// State for the already-filtered, permission-authorized standard F4 key.
/// A non-autorepeat keyDown denotes a new press, even if an earlier keyUp
/// was swallowed during a focus or mode transition. Only an owned release
/// is consumed; a held key never dispatches a second toggle.
public struct F4PressState {
    public private(set) var claimed=false
    public init(){}
    public mutating func press(autorepeat:Bool,eligible:Bool=true)->(consume:Bool,dispatch:Bool){
        if !eligible{if !autorepeat{claimed=false};return (false,false)}
        if autorepeat{return (claimed,false)}
        claimed=true
        return (true,true)
    }
    public mutating func release()->Bool{
        let owned=claimed;claimed=false;return owned
    }
    public mutating func reset(){claimed=false}
}
