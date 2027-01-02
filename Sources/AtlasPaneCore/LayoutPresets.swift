import Foundation
import CoreGraphics

public enum LayoutDimension: String, CaseIterable, Hashable {
    case x,y,width,height
}

/// Fractions are edited without AX or screen enumeration. Position cannot
/// cross the display edge; enlarging keeps the origin unless it must clamp.
public enum LayoutEditorGeometry {
    public static let minimum = 0.01
    public static func normalized(_ frame:FractionFrame)->FractionFrame {
        func finite(_ value:Double,_ fallback:Double)->Double {value.isFinite ? value:fallback}
        let w=min(1,max(minimum,finite(frame.width,0.8)))
        let h=min(1,max(minimum,finite(frame.height,0.8)))
        return .init(x:min(1-w,max(0,finite(frame.x,0.1))),
                     y:min(1-h,max(0,finite(frame.y,0.1))),width:w,height:h)
    }
    public static func value(_ frame:FractionFrame,_ dimension:LayoutDimension)->Double {
        switch dimension{case .x:return frame.x;case .y:return frame.y;case .width:return frame.width;case .height:return frame.height}
    }
    public static func positionLimit(_ frame:FractionFrame,_ dimension:LayoutDimension)->Double {
        switch dimension{case .x:return max(0,1-frame.width);case .y:return max(0,1-frame.height);default:return 1}
    }
    public static func adjusting(_ frame:FractionFrame,_ dimension:LayoutDimension,to value:Double)->FractionFrame {
        let f=normalized(frame)
        guard value.isFinite else{return f}
        switch dimension {
        case .x:return normalized(.init(x:value,y:f.y,width:f.width,height:f.height))
        case .y:return normalized(.init(x:f.x,y:value,width:f.width,height:f.height))
        case .width:return normalized(.init(x:f.x,y:f.y,width:value,height:f.height))
        case .height:return normalized(.init(x:f.x,y:f.y,width:f.width,height:value))
        }
    }
}

public struct WindowLayoutPreset: Codable, Equatable, Identifiable {
    public var id=UUID()
    public let name:String
    public let fraction:FractionFrame
    public init?(name:String,fraction:FractionFrame){
        let n=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !n.isEmpty,n.count<=96,fraction.valid else{return nil}
        self.name=n;self.fraction=fraction
    }
    public var valid:Bool { !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.count<=96 && fraction.valid }
}
public struct LayoutFavorite: Codable, Hashable {
    public enum Kind:String,Codable,Hashable {case preset,workspace}
    public let kind:Kind
    public let id:UUID
    public init(_ kind:Kind,id:UUID){self.kind=kind;self.id=id}
}
public struct LayoutFavoriteBook: Codable, Equatable {
    public static let limit=8
    public private(set) var items:[LayoutFavorite]=[]
    public init(){}
    public mutating func retain(_ valid:Set<LayoutFavorite>){
        var seen=Set<LayoutFavorite>()
        items=Array(items.filter{valid.contains($0) && seen.insert($0).inserted}.prefix(Self.limit))
    }
    @discardableResult public mutating func toggle(_ item:LayoutFavorite,valid:Set<LayoutFavorite>)->Bool {
        retain(valid)
        guard valid.contains(item) else{return false}
        if items.contains(item){items.removeAll{$0==item};return true}
        guard items.count<Self.limit else{return false}
        items.append(item);return true
    }
}
