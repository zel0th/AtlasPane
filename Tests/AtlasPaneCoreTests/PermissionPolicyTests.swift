import XCTest
@testable import AtlasPaneCore

final class PermissionPolicyTests:XCTestCase {
    func testGranularAccessNeverConflatesSomeAppsWithAllApps(){
        XCTAssertEqual(WindowAccessScope.resolve(trusted:false,granular:true,allApplications:nil),.unconfirmed)
        XCTAssertEqual(WindowAccessScope.resolve(trusted:true,granular:false,allApplications:nil),.allApplications)
        XCTAssertEqual(WindowAccessScope.resolve(trusted:true,granular:true,allApplications:true),.allApplications)
        XCTAssertEqual(WindowAccessScope.resolve(trusted:true,granular:true,allApplications:false),.selectedApplications)
        XCTAssertEqual(WindowAccessScope.resolve(trusted:true,granular:true,allApplications:nil),.scopeUnverified)
        XCTAssertTrue(WindowAccessScope.selectedApplications.permitsWindowActions)
        XCTAssertFalse(WindowAccessScope.selectedApplications.permitsGlobalEventMonitor)
        XCTAssertFalse(WindowAccessScope.scopeUnverified.permitsWindowActions)
        XCTAssertFalse(WindowAccessScope.scopeUnverified.permitsGlobalEventMonitor)
    }
    func testGranularTargetNeedsFreshPositivePreflight(){
        XCTAssertTrue(WindowAccessScope.permitsTarget(granular:false,legacyTrusted:true,targetTrusted:nil))
        XCTAssertFalse(WindowAccessScope.permitsTarget(granular:false,legacyTrusted:false,targetTrusted:true))
        XCTAssertTrue(WindowAccessScope.permitsTarget(granular:true,legacyTrusted:false,targetTrusted:true))
        XCTAssertFalse(WindowAccessScope.permitsTarget(granular:true,legacyTrusted:true,targetTrusted:false))
        XCTAssertFalse(WindowAccessScope.permitsTarget(granular:true,legacyTrusted:true,targetTrusted:nil))
    }
    func testExplicitGranularPromptNeverRequestsAllApps(){
        XCTAssertTrue(WindowAccessScope.permitsExplicitTargetRequest(bundleID:"com.example.Target",allApplicationsSentinel:"ALL"))
        XCTAssertFalse(WindowAccessScope.permitsExplicitTargetRequest(bundleID:"ALL",allApplicationsSentinel:"ALL"))
        XCTAssertFalse(WindowAccessScope.permitsExplicitTargetRequest(bundleID:nil,allApplicationsSentinel:"ALL"))
        XCTAssertFalse(WindowAccessScope.permitsExplicitTargetRequest(bundleID:"",allApplicationsSentinel:"ALL"))
        XCTAssertFalse(WindowAccessScope.permitsExplicitTargetRequest(bundleID:"com.example.Target",allApplicationsSentinel:nil))
    }
    func testModernAXRoutesOnlyThroughExplicitSettingsWithoutBroadPrompt(){
        var gate=PermissionRequestGate()
        XCTAssertFalse(gate.canRequest(.accessibility,granted:false,granularAX:true))
        XCTAssertEqual(gate.route(.accessibility,intent:.request,granted:false,granularAX:true),.none)
        XCTAssertEqual(gate.route(.accessibility,intent:.settings,granted:false,granularAX:true),.settings)
        XCTAssertEqual(gate.route(.accessibility,intent:.settings,granted:true,granularAX:true),.settings)
        XCTAssertEqual(gate.route(.screenCapture,intent:.request,granted:false,granularAX:true),.nativeRequest)
        XCTAssertEqual(gate.route(.inputMonitoring,intent:.request,granted:false,granularAX:true),.nativeRequest)
        // Modern AX did not consume or silently broaden another permission.
        XCTAssertTrue(gate.canRequest(.accessibility,granted:false))
    }
    func testNativeRequestDoesNotAlsoRouteToSettingsAndOnlyHappensOnce(){
        var gate=PermissionRequestGate()
        XCTAssertTrue(gate.canRequest(.accessibility,granted:false))
        XCTAssertEqual(gate.route(.accessibility,intent:.request,granted:false),.nativeRequest)
        XCTAssertFalse(gate.canRequest(.accessibility,granted:false))
        XCTAssertEqual(gate.route(.accessibility,intent:.request,granted:false),.none)
        // The separate Window management row shares exactly the same AX key.
        XCTAssertEqual(gate.route(.accessibility,intent:.request,granted:false),.none)
        XCTAssertEqual(gate.route(.accessibility,intent:.settings,granted:false),.settings)
    }
    func testGrantedRequestsAreNoOpsAndSettingsNeverConsumesRequest(){
        var gate=PermissionRequestGate()
        for permission in PrivacyPermission.allCases{
            XCTAssertFalse(gate.canRequest(permission,granted:true))
            XCTAssertEqual(gate.route(permission,intent:.request,granted:true),.none)
            XCTAssertEqual(gate.route(permission,intent:.settings,granted:true),.settings)
            XCTAssertEqual(gate.route(permission,intent:.settings,granted:false),.settings)
            XCTAssertTrue(gate.canRequest(permission,granted:false))
        }
    }
    func testOptionalPermissionsRemainIndependent(){
        var gate=PermissionRequestGate()
        for permission in PrivacyPermission.allCases{
            XCTAssertEqual(gate.route(permission,intent:.request,granted:false),.nativeRequest)
            XCTAssertEqual(gate.route(permission,intent:.request,granted:false),.none)
        }
    }
    func testRestartDoesNotPersistAFalseGrantOrPromptFlag(){
        var gate=PermissionRequestGate()
        XCTAssertEqual(gate.route(.screenCapture,intent:.request,granted:false),.nativeRequest)
        XCTAssertFalse(gate.canRequest(.screenCapture,granted:false))
        gate=PermissionRequestGate()
        // A new process asks its OS preflight; the request history does not
        // change its result, nor does a previously granted value become cached.
        XCTAssertFalse(gate.canRequest(.screenCapture,granted:true))
        XCTAssertTrue(gate.canRequest(.screenCapture,granted:false))
    }
}
