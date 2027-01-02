import Foundation
import CoreGraphics

public struct FractionFrame: Codable, Equatable, Hashable {
    public let x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var valid: Bool {
        [x, y, width, height].allSatisfy(\.isFinite) && x >= 0 && y >= 0 &&
        width > 0 && height > 0 && x + width <= 1.000001 && y + height <= 1.000001
    }
    public func frame(in area: CGRect, gap: CGFloat = 0) -> CGRect? {
        guard valid, area.width > 0, area.height > 0, gap.isFinite, gap >= 0 else { return nil }
        let raw = CGRect(x: area.minX + area.width * x,
                         y: area.minY + area.height * y,
                         width: area.width * width, height: area.height * height)
        let inset = raw.insetBy(dx: min(gap / 2, raw.width / 4), dy: min(gap / 2, raw.height / 4))
        // A saved integer frame can round-trip through fractions as a value
        // a few floating-point bits above or below an integer. Prevent an
        // outward integral conversion from adding a point on each restore.
        // Genuine fractional edges still round outward as CGRect.integral.
        func edge(_ value: CGFloat, upper: Bool) -> CGFloat {
            let nearest = value.rounded()
            if abs(value - nearest) <= 0.0000001 { return nearest }
            return value.rounded(upper ? .up : .down)
        }
        let x0 = edge(inset.minX, upper: false), x1 = edge(inset.maxX, upper: true)
        let y0 = edge(inset.minY, upper: false), y1 = edge(inset.maxY, upper: true)
        // Preserve outward rounding for an extremely small valid rectangle
        // whose two distinct edges both fall within the rounding tolerance.
        guard x1 > x0, y1 > y0 else { return inset.integral.intersection(area) }
        let result = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        return result.intersection(area)
    }
    public static func from(_ frame: CGRect, in area: CGRect) -> FractionFrame? {
        let f = frame.intersection(area)
        guard !f.isNull, f.width > 0, f.height > 0, area.width > 0, area.height > 0 else { return nil }
        return .init(x: (f.minX - area.minX) / area.width, y: (f.minY - area.minY) / area.height,
                     width: f.width / area.width, height: f.height / area.height)
    }
}
public enum Placement: String, CaseIterable, Codable, Identifiable {
    case left, right, top, bottom, upperLeft, upperRight, lowerLeft, lowerRight
    case leftThird, middleThird, rightThird, leftTwoThirds, rightTwoThirds, center, maximize
    case nextDisplay, previousDisplay, restore, shrink, enlarge
    public var id: String { rawValue }
    public var fraction: FractionFrame? {
        switch self {
        case .left: return .init(x: 0, y: 0, width: 0.5, height: 1)
        case .right: return .init(x: 0.5, y: 0, width: 0.5, height: 1)
        case .top: return .init(x: 0, y: 0, width: 1, height: 0.5)
        case .bottom: return .init(x: 0, y: 0.5, width: 1, height: 0.5)
        case .upperLeft: return .init(x: 0, y: 0, width: 0.5, height: 0.5)
        case .upperRight: return .init(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .lowerLeft: return .init(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .lowerRight: return .init(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: return .init(x: 0, y: 0, width: 1.0 / 3, height: 1)
        case .middleThird: return .init(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .rightThird: return .init(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)
        case .leftTwoThirds: return .init(x: 0, y: 0, width: 2.0 / 3, height: 1)
        case .rightTwoThirds: return .init(x: 1.0 / 3, y: 0, width: 2.0 / 3, height: 1)
        case .center: return .init(x: 0.15, y: 0.15, width: 0.7, height: 0.7)
        case .maximize: return .init(x: 0, y: 0, width: 1, height: 1)
        default: return nil
        }
    }
    public static var grid: [Placement] { allCases.filter { $0.fraction != nil } }
}
public enum Geometry {
    // All points used by the window engine have y increasing downward, including
    // display rects. Convert from AppKit only at the API boundary.
    public static func screenIndex(for rect: CGRect, areas: [CGRect]) -> Int? {
        guard !areas.isEmpty else { return nil }
        let intersections = areas.map { a -> CGFloat in
            let f = a.intersection(rect)
            return f.isNull ? 0 : f.width * f.height
        }
        if let best = intersections.indices.max(by: { intersections[$0] < intersections[$1] }),
           intersections[best] > 0 { return best }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        return areas.indices.min { a, b in
            hypot(areas[a].midX-center.x, areas[a].midY-center.y) <
            hypot(areas[b].midX-center.x, areas[b].midY-center.y)
        }
    }
    public static func clamp(_ rect: CGRect, to area: CGRect) -> CGRect {
        let w = min(max(rect.width, 1), area.width), h = min(max(rect.height, 1), area.height)
        return .init(x: min(max(rect.minX, area.minX), area.maxX-w),
                     y: min(max(rect.minY, area.minY), area.maxY-h), width: w, height: h)
    }
    /// Scale both dimensions by a common factor around the existing centre.
    /// At the display edge, cap expansion symmetrically rather than translate
    /// the window. An already-offscreen centre or incompatible min size is
    /// rejected, rather than abruptly moving the window to another position.
    public static func centeredScale(_ rect: CGRect, in area: CGRect, enlarge: Bool,
                                     minimum: CGSize = CGSize(width: 240, height: 160)) -> CGRect? {
        guard [rect.minX, rect.minY, rect.width, rect.height, area.minX, area.minY,
               area.width, area.height, minimum.width, minimum.height].allSatisfy(\.isFinite),
              rect.width > 0, rect.height > 0, area.width > 0, area.height > 0,
              minimum.width > 0, minimum.height > 0 else { return nil }
        let cx = rect.midX, cy = rect.midY
        let availableW = 2 * min(cx - area.minX, area.maxX - cx)
        let availableH = 2 * min(cy - area.minY, area.maxY - cy)
        let upper = min(availableW / rect.width, availableH / rect.height)
        let lower = max(min(1, minimum.width / rect.width), min(1, minimum.height / rect.height))
        guard upper > 0, lower <= upper, !enlarge || upper >= 1 else { return nil }
        let desired: CGFloat = enlarge ? (1 / 0.9) : 0.9
        let factor = min(max(desired, lower), upper)
        let w = rect.width * factor, h = rect.height * factor
        return CGRect(x: cx - w/2, y: cy - h/2, width: w, height: h)
    }
    public static func snap(at point: CGPoint, display: CGRect, threshold: CGFloat = 14) -> Placement? {
        guard display.insetBy(dx: -threshold, dy: -threshold).contains(point) else { return nil }
        let left = abs(point.x-display.minX) <= threshold, right = abs(point.x-display.maxX) <= threshold
        let top = abs(point.y-display.minY) <= threshold, bottom = abs(point.y-display.maxY) <= threshold
        if left && top { return .upperLeft }; if right && top { return .upperRight }
        if left && bottom { return .lowerLeft }; if right && bottom { return .lowerRight }
        if left { return .left }; if right { return .right }
        if top { return .maximize }; if bottom { return .bottom }
        return nil
    }
    public static func next(_ index: Int, count: Int, reverse: Bool) -> Int? {
        guard count > 1, (0..<count).contains(index) else { return nil }
        return (index + count + (reverse ? -1 : 1)) % count
    }
}
public enum Search {
    public static func matches(_ query: String, fields: [String]) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return terms.allSatisfy { t in
            fields.contains { $0.range(of: String(t), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}
public struct AppEntry: Codable, Hashable, Identifiable {
    public let path: String, name: String, bundleID: String
    // Optional for decoding existing fixtures/catalog records. Read once during discovery.
    public let category:String?
    public var id: String { path }
    public init(path: String, name: String, bundleID: String, category:String?=nil) {
        self.path = path; self.name = name; self.bundleID = bundleID
        self.category=category.map{String($0.prefix(128))}
    }
}
public struct Organizer: Codable, Equatable {
    public var favorites: Set<String> = []
    public var hidden: Set<String> = []
    public var folders: [String: String] = [:] // stable app path -> folder name
    public var aliases: [String: String] = [:]
    public var order: [String] = []
    // Optional for compatibility with earlier exported layouts.
    public var freeSlots: [String:Int]? = nil
    // Explicit root tile order; nil migrates existing app-based layouts unchanged.
    public var rootOrder: [String]? = nil
    public init() {}
    public func name(_ app: AppEntry) -> String { aliases[app.id] ?? app.name }
    public func entries(_ entries: [AppEntry], query: String, folder: String?, showHidden: Bool = false, customOrder: Bool = true) -> [AppEntry] {
        var rank: [String: Int] = [:]
        if customOrder { for (i, id) in order.enumerated() where rank[id] == nil { rank[id] = i } }
        return entries.filter { e in
            (showHidden || !hidden.contains(e.id)) &&
            (folder == nil || folders[e.id] == folder) &&
            Search.matches(query, fields: [name(e), e.name, e.bundleID])
        }.sorted { a, b in
            if favorites.contains(a.id) != favorites.contains(b.id) { return favorites.contains(a.id) }
            let ra = rank[a.id] ?? Int.max, rb = rank[b.id] ?? Int.max
            if ra != rb { return ra < rb }
            let cmp = name(a).localizedStandardCompare(name(b))
            return cmp == .orderedSame ? a.id < b.id : cmp == .orderedAscending
        }
    }
    public mutating func move(_ source: String, before target: String, valid: Set<String>) {
        guard valid.contains(source), valid.contains(target), source != target else { return }
        var seen = Set<String>()
        order = order.filter { valid.contains($0) && seen.insert($0).inserted }
        order += valid.subtracting(order).sorted()
        order.removeAll { $0 == source }
        if let i = order.firstIndex(of: target) { order.insert(source, at: i) }
    }
}
public struct LayoutSlot: Codable, Equatable, Identifiable {
    public var id = UUID()
    public let bundleID: String, title: String
    public let displayIndex: Int, fraction: FractionFrame
    public let displayID: UInt32?
    public init(bundleID: String, title: String, displayIndex: Int, fraction: FractionFrame, displayID: UInt32? = nil) {
        self.bundleID = bundleID; self.title = title; self.displayIndex = displayIndex; self.fraction = fraction; self.displayID = displayID
    }
}
public struct SavedLayout: Codable, Equatable, Identifiable {
    public var id = UUID()
    public let name: String, slots: [LayoutSlot]
    public init(name: String, slots: [LayoutSlot]) { self.name = name; self.slots = slots }
}


// Fail closed on stale public window-number matches. Window IDs alone do not
// identify a process instance or guarantee the recorded bounds remain valid.
public struct CaptureIdentity:Sendable {
    public let windowID: UInt32
    public let pid: Int32
    public let launchDate: Date
    public let frame: CGRect
    public let title: String
    public init(windowID: UInt32, pid: Int32, launchDate: Date, frame: CGRect, title: String) {
        self.windowID=windowID; self.pid=pid; self.launchDate=launchDate; self.frame=frame; self.title=title
    }
    public func matches(windowID: UInt32, pid: Int32, launchDate: Date?, frame: CGRect, title: String?) -> Bool {
        guard self.windowID==windowID,self.pid==pid,self.launchDate==launchDate,
              CaptureIdentity.sameBounds(self.frame,frame) else{return false}
        // Some windows do not expose a title through SC or CG. If both
        // provide one, make a changed title a reason to discard the sample.
        if let title,!title.isEmpty,!self.title.isEmpty{return title==self.title}
        return true
    }
    /// The exception needs positive matching evidence, not the normal
    /// optional-title allowance. Missing or changed SCK title fails closed.
    public func corroboratesDivergentTitle(windowID:UInt32,pid:Int32,launchDate:Date?,frame:CGRect,title:String?)->Bool{
        !self.title.isEmpty && title==self.title &&
        matches(windowID:windowID,pid:pid,launchDate:launchDate,frame:frame,title:title)
    }
    public static func sameBounds(_ a:CGRect,_ b:CGRect)->Bool {
        let values=[a.minX,a.minY,a.width,a.height,b.minX,b.minY,b.width,b.height]
        return values.allSatisfy(\.isFinite) && a.width>0 && a.height>0 && b.width>0 && b.height>0 &&
          abs(a.minX-b.minX)<5 && abs(a.minY-b.minY)<5 && abs(a.width-b.width)<5 && abs(a.height-b.height)<5
    }
}


/// A stale preview is valid only for the same public window identity and
/// exact AX element, and never extends its lifetime by being displayed.
public enum ThumbnailFallbackPolicy {
    public static let lifetime:TimeInterval=8
    public static let capacity=4
    public static func permits(captured:CaptureIdentity,current:CaptureIdentity,sameAXElement:Bool,
                               capturedAt:TimeInterval,now:TimeInterval)->Bool{
        let age=now-capturedAt
        return sameAXElement && age.isFinite && age>=0 && age<lifetime &&
            captured.title==current.title && captured.matches(windowID:current.windowID,pid:current.pid,
                launchDate:current.launchDate,frame:current.frame,title:current.title)
    }
}

public struct CaptureCandidate {
    public let id:UInt32, pid:Int32, frame:CGRect, title:String
    public init(id:UInt32,pid:Int32,frame:CGRect,title:String){
        self.id=id;self.pid=pid;self.frame=frame;self.title=title
    }
    // Public AX has no CGWindowID. A single matching owner/bounds is
    // required, or an exact title disambiguating entries at equal bounds.
    public static func resolve(pid:Int32,frame:CGRect,title:String,candidates:[CaptureCandidate])->UInt32? {
        let matches=candidates.filter{$0.pid==pid && CaptureIdentity.sameBounds($0.frame,frame)}
        if matches.count==1{
            let match=matches[0]
            return title.isEmpty || match.title.isEmpty || title==match.title ? match.id:nil
        }
        guard !title.isEmpty else{return nil}
        let exact=matches.filter{$0.title==title}
        return exact.count==1 ? exact[0].id:nil
    }
    /// Conservative exception for applications that expose a different AX
    /// document title and WindowServer title. Require exactly one AX window
    /// and one on-screen CG candidate for this process, exact bounds (not
    /// fuzzy), nonempty distinct titles, and no competing same-bounds row,
    /// including offscreen rows. Callers must revalidate both sources before
    /// and after the exact-ID screenshot, and must not cache this exception.
    public static func singleVisibleTitleDivergence(pid:Int32,frame:CGRect,title:String,
        axWindowCount:Int,visibleIDs:Set<UInt32>,candidates:[CaptureCandidate])->CaptureCandidate? {
        guard axWindowCount==1,!title.isEmpty else{return nil}
        let owner=candidates.filter{$0.pid==pid}
        let visible=owner.filter{visibleIDs.contains($0.id)}
        guard visible.count==1,let match=visible.first,match.id != 0,
            !match.title.isEmpty,match.title != title,match.frame==frame,
            CaptureIdentity.sameBounds(match.frame,frame),
            owner.filter({CaptureIdentity.sameBounds($0.frame,frame)}).count==1
        else{return nil}
        return match
    }
    // If more than one AX row points to the same CG ID, neither row
    // is a reliable identity. Retain only one-to-one associations.
    public static func dropDuplicateIDs(_ ids:[UInt32?])->[UInt32?] {
        var counts:[UInt32:Int]=[:]
        for id in ids.compactMap({$0}){counts[id,default:0]+=1}
        return ids.map{item in
            guard let id=item,counts[id]==1 else{return nil}
            return id
        }
    }
}

// A capture bridge can keep working after cancellation. This state machine
// does not begin another native request until the actual previous callback
// returns, retains only the latest pending work and invalidates stale results.
public struct LatestRequestQueue<Value> {
    public struct Work {
        public let ticket:Int, value:Value
    }
    private var generation=0
    private var running:Int?
    private var pending:Work?
    public init(){}
    @discardableResult public mutating func enqueue(_ value:Value)->Int {
        generation &+= 1
        pending=Work(ticket:generation,value:value)
        return generation
    }
    public mutating func invalidate(){
        generation &+= 1
        pending=nil
    }
    public mutating func take()->Work? {
        guard running==nil,let work=pending else{return nil}
        pending=nil;running=work.ticket
        return work
    }
    public func isCurrent(_ ticket:Int)->Bool {running==ticket && generation==ticket}
    @discardableResult public mutating func finish(_ ticket:Int)->Bool {
        guard running==ticket else{return false}
        running=nil;return true
    }
}
