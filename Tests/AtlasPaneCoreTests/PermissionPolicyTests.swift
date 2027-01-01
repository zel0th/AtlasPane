import XCTest
@testable import AtlasPaneCore

final class PermissionPolicyTests:XCTestCase {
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
