import Foundation
import ApplicationServices
import CoreGraphics
import Darwin
import AtlasPaneCore

// AXUIElement.h in the public macOS 27.3 SDK declares two new CFString
// constants; the hosted builder has SDK 27.0 and cannot reference them at
// link time. Resolve only those two documented data symbols at runtime.
// AXIsProcessTrustedWithOptions itself is available on all supported systems.
// No TCC database, private API, entitlement or inferred permission is used.
enum PlatformWindowAccess {
    static var isGranular:Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion:27,minorVersion:3,patchVersion:0))
    }
    private struct TargetKeys {
        let target:String
        let allApplications:String
    }
    private static let targetKeys:TargetKeys? = {
        guard isGranular,let handle=dlopen(nil,RTLD_LAZY) else{return nil}
        defer{dlclose(handle)}
        func publicString(_ name:String)->String?{
            guard let address=dlsym(handle,name),
                  let raw=UnsafeRawPointer(address).load(as:UnsafeRawPointer?.self) else{return nil}
            // The documented declarations are CFStringRef const globals.
            // The loaded address is the address of the constant, not the
            // CFString object itself. These framework-owned constants live
            // for the lifetime of the process; never release them.
            let value=Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue()
            guard CFGetTypeID(value)==CFStringGetTypeID() else{return nil}
            return value as String
        }
        guard let target=publicString("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let all=publicString("kAXTrustedCheckTargetAllApplications") else{return nil}
        return TargetKeys(target:target,allApplications:all)
    }()
    // No prompt option. The API's answer is advisory and must be rechecked
    // before use; the OS still decides every actual AX request.
    private static func check(_ bundleID:String?,all:Bool)->Bool?{
        guard let keys=targetKeys else{return nil}
        let target=all ? keys.allApplications:bundleID
        guard let target,!target.isEmpty else{return nil}
        let options:[String:Any]=[keys.target:target]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
    static func scope()->WindowAccessScope {
        let trusted=AXIsProcessTrusted()
        return WindowAccessScope.resolve(trusted:trusted,granular:isGranular,
            allApplications:isGranular && trusted ? check(nil,all:true):nil)
    }
    static func allows(bundleID:String?)->Bool {
        let granular=isGranular
        // Unidentified target apps require an actual all-app preflight; do
        // not guess their identity or rely on another app's grant.
        return WindowAccessScope.permitsTarget(granular:granular,
            legacyTrusted:granular ? false:AXIsProcessTrusted(),
            targetTrusted:granular ? check(bundleID,all:bundleID==nil || bundleID?.isEmpty==true):nil)
    }
    // Only a named, currently running target supplied by an explicit UI
    // action may prompt. This never uses the all-app target constant.
    static func requestTarget(bundleID:String)->Bool {
        guard isGranular,let keys=targetKeys,
              WindowAccessScope.permitsExplicitTargetRequest(bundleID:bundleID,allApplicationsSentinel:keys.allApplications) else{return false}
        let prompt=kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options:[String:Any]=[keys.target:bundleID,prompt:true]
        _=AXIsProcessTrustedWithOptions(options as CFDictionary)
        return true // request invoked, not a permission grant
    }
    static func permitsGlobalEventMonitor()->Bool {
        scope().permitsGlobalEventMonitor
    }
    static func permitsConsumingTap()->Bool {
        // A consuming global Command-Tab tap is not an app-local action.
        // Do not ask for elevated PostEvent access to make it work; let the
        // normal Option-Tab hotkey remain available under selected-app access.
        permitsGlobalEventMonitor() && (!isGranular || CGPreflightPostEventAccess())
    }
}
