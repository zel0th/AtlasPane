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
    public func canRequest(_ permission:PrivacyPermission,granted:Bool)->Bool {
        !granted && !requested.contains(permission)
    }
    public mutating func route(_ permission:PrivacyPermission,intent:PermissionIntent,granted:Bool)->PermissionRoute {
        if intent == .settings{return .settings}
        guard canRequest(permission,granted:granted) else{return .none}
        requested.insert(permission)
        return .nativeRequest
    }
}
