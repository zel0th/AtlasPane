// Modern macOS can authorize selected applications without granting access to
// every app. A positive legacy preflight alone does not identify that scope.
public enum WindowAccessScope:Equatable {
    case unconfirmed,selectedApplications,allApplications,scopeUnverified
    public var permitsWindowActions:Bool {self == .selectedApplications || self == .allApplications}
    public var permitsGlobalEventMonitor:Bool {self == .allApplications}
    public static func resolve(trusted:Bool,granular:Bool,allApplications:Bool?)->Self{
        guard trusted else{return .unconfirmed}
        if !granular{return .allApplications}
        guard let allApplications else{return .scopeUnverified}
        return allApplications ? .allApplications:.selectedApplications
    }
    public static func permitsExplicitTargetRequest(bundleID:String?,allApplicationsSentinel:String?)->Bool{
        guard let bundleID,!bundleID.isEmpty,let allApplicationsSentinel,!allApplicationsSentinel.isEmpty else{return false}
        return bundleID != allApplicationsSentinel
    }
    // A checked target is required on modern systems even if the initial
    // all-app check was positive: authorization can change at any time.
    public static func permitsTarget(granular:Bool,legacyTrusted:Bool,targetTrusted:Bool?)->Bool{
        granular ? targetTrusted == true:legacyTrusted
    }
}

// Explicit requests and System Settings are mutually exclusive actions.
// No permission grant is stored. The caller must pass the current OS preflight.
public enum PrivacyPermission:Hashable,CaseIterable {
    case accessibility,screenCapture,inputMonitoring
}
public enum PermissionIntent:Equatable {
    case request,settings
}
public enum PermissionRoute:Equatable {
    case nativeRequest,settings,none
}
public struct PermissionRequestGate:Equatable {
    private var requested:Set<PrivacyPermission>=[]
    public init(){}
    public func canRequest(_ permission:PrivacyPermission,granted:Bool,granularAX:Bool=false)->Bool {
        // Modern AX onboarding uses the user's explicit per-app Settings
        // choices, not a prompt aimed at all applications.
        !(granularAX && permission == .accessibility) && !granted && !requested.contains(permission)
    }
    public mutating func route(_ permission:PrivacyPermission,intent:PermissionIntent,granted:Bool,granularAX:Bool=false)->PermissionRoute {
        if intent == .settings{return .settings}
        guard canRequest(permission,granted:granted,granularAX:granularAX) else{return .none}
        requested.insert(permission)
        return .nativeRequest
    }
}
