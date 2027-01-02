import Foundation

/// Stable persisted physical virtual-key codes and Carbon modifier bits.
/// No text typed in other applications is read or retained.
public struct ShortcutChord:Codable,Hashable {
    public let key:UInt32
    public let modifiers:UInt32
    public init(key:UInt32,modifiers:UInt32){self.key=key;self.modifiers=modifiers}
    public static let command:UInt32=1<<8,shift:UInt32=1<<9,option:UInt32=1<<11,control:UInt32=1<<12
    public static let supportedModifiers=command|shift|option|control
    public static let labels:[UInt32:String]=[
        0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"−",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",36:"↩",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",47:".",48:"Tab",49:"Space",50:"`",51:"⌫",53:"Esc",65:"Keypad .",67:"Keypad *",69:"Keypad +",71:"Clear",75:"Keypad /",76:"Keypad ↩",78:"Keypad −",81:"Keypad =",82:"Keypad 0",83:"Keypad 1",84:"Keypad 2",85:"Keypad 3",86:"Keypad 4",87:"Keypad 5",88:"Keypad 6",89:"Keypad 7",91:"Keypad 8",92:"Keypad 9",96:"F5",97:"F6",98:"F7",99:"F3",100:"F8",101:"F9",103:"F11",105:"F13",106:"F16",107:"F14",109:"F10",111:"F12",113:"F15",114:"Help",115:"Home",116:"Page Up",117:"Delete",118:"F4",119:"End",120:"F2",121:"Page Down",122:"F1",123:"←",124:"→",125:"↓",126:"↑"]
    public var label:String{
        let prefix=(modifiers & Self.control != 0 ? "⌃":"")+(modifiers & Self.option != 0 ? "⌥":"")+(modifiers & Self.shift != 0 ? "⇧":"")+(modifiers & Self.command != 0 ? "⌘":"")
        return prefix+(Self.labels[key] ?? "?")
    }
    public var valid:Bool{
        Self.labels[key] != nil && modifiers & ~Self.supportedModifiers == 0 && modifiers & (Self.command|Self.option|Self.control) != 0
    }
    /// Keep all switcher modes, common system actions and local thumbnail
    /// resize commands outside the editable global command registry.
    public var reserved:Bool{
        let c=Self.control,o=Self.option,m=Self.command,s=Self.shift
        return (key==48 && [o,o|s,c|o,c|o|s,m,m|s].contains(modifiers)) ||
            (key==49 && [m,m|o,c,c|o|m].contains(modifiers)) ||
            (key==12 && modifiers==(m|c)) || (key==53 && modifiers==(m|o)) ||
            (modifiers==m && [0,6,7,8,9,12,13,16,17,31,37,45,46,50].contains(key)) ||
            (modifiers==(m|s) && [20,21,23,27,24,69,78].contains(key))
    }
}

public enum ShortcutAction:String,CaseIterable,Codable,Identifiable {
    case launcher,layout,left,right,top,bottom,upperLeft,upperRight,lowerLeft,lowerRight,leftThird,middleThird,rightThird,leftTwoThirds,rightTwoThirds,center,maximize,nextDisplay,previousDisplay,restore,shrink,enlarge
    public var id:String{rawValue}
    public var placement:Placement?{Placement(rawValue:rawValue)}
    public var defaults:ShortcutChord?{
        let base=ShortcutChord.control|ShortcutChord.option,cmd=ShortcutChord.command
        let key:UInt32,flags:UInt32
        switch self{
        case .launcher:key=49;flags=base
        case .layout:key=37;flags=base
        case .left:key=123;flags=base
        case .right:key=124;flags=base
        case .top:key=126;flags=base
        case .bottom:key=125;flags=base
        case .maximize:key=36;flags=base
        case .restore:key=51;flags=base
        case .nextDisplay:key=124;flags=base|cmd
        case .previousDisplay:key=123;flags=base|cmd
        case .shrink:key=27;flags=base
        case .enlarge:key=24;flags=base
        default:return nil
        }
        return ShortcutChord(key:key,modifiers:flags)
    }
}
public enum ShortcutValidation:Equatable {
    case invalid,reserved,duplicate(ShortcutAction)
}
public struct ShortcutProfile:Codable,Equatable {
    private var assigned:[String:ShortcutChord]
    public init(){assigned=Dictionary(uniqueKeysWithValues:ShortcutAction.allCases.compactMap{a in a.defaults.map{(a.rawValue,$0)}})}
    public func binding(_ action:ShortcutAction)->ShortcutChord?{assigned[action.rawValue]}
    public func validate(_ chord:ShortcutChord,for action:ShortcutAction)->ShortcutValidation?{
        if !chord.valid{return .invalid}
        if chord.reserved{return .reserved}
        if let clash=ShortcutAction.allCases.first(where:{$0 != action && binding($0)==chord}){return .duplicate(clash)}
        return nil
    }
    @discardableResult public mutating func set(_ chord:ShortcutChord?,for action:ShortcutAction)->ShortcutValidation?{
        if let chord,let error=validate(chord,for:action){return error}
        assigned[action.rawValue]=chord
        return nil
    }
    public static func load(_ data:Data?)->Self{
        guard let data, data.count<=16_384,let decoded=try? JSONDecoder().decode(Self.self,from:data),decoded.assigned.count<=ShortcutAction.allCases.count,
              decoded.assigned.allSatisfy({ entry in ShortcutAction(rawValue:entry.key).map{decoded.validate(entry.value,for:$0)==nil}==true}) else{return Self()}
        return decoded
    }
}

public enum SettingsSearch {
    public static func matches(query:String,fields:[String])->Bool{
        let words=query.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        let joined=fields.joined(separator:" ")
        return words.allSatisfy{joined.range(of:$0,options:[.caseInsensitive,.diacriticInsensitive]) != nil}
    }
}
