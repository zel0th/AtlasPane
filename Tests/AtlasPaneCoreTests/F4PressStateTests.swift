import XCTest
@testable import AtlasPaneCore

final class F4PressStateTests:XCTestCase {
    func testMissingReleaseDoesNotSwallowNextDistinctPress(){
        var state=F4PressState()
        let first=state.press(autorepeat:false);XCTAssertTrue(first.consume);XCTAssertTrue(first.dispatch)
        // Missing keyUp in the event stream: the next non-repeat press still opens/closes.
        let second=state.press(autorepeat:false);XCTAssertTrue(second.consume);XCTAssertTrue(second.dispatch)
        XCTAssertTrue(state.release());XCTAssertFalse(state.claimed)
    }
    func testHeldKeyAndUnownedReleaseDoNotToggle(){
        var state=F4PressState()
        XCTAssertFalse(state.release())
        let orphanRepeat=state.press(autorepeat:true);XCTAssertFalse(orphanRepeat.consume);XCTAssertFalse(orphanRepeat.dispatch)
        XCTAssertTrue(state.press(autorepeat:false).dispatch)
        for _ in 0..<4{let repeatEvent=state.press(autorepeat:true);XCTAssertTrue(repeatEvent.consume);XCTAssertFalse(repeatEvent.dispatch)}
        XCTAssertTrue(state.release());XCTAssertFalse(state.release())
        XCTAssertTrue(state.press(autorepeat:false).dispatch)
    }
    func testModifiedFreshPressDoesNotInheritStaleClaim(){
        var state=F4PressState();XCTAssertTrue(state.press(autorepeat:false).dispatch)
        let modified=state.press(autorepeat:false,eligible:false)
        XCTAssertFalse(modified.consume);XCTAssertFalse(modified.dispatch);XCTAssertFalse(state.release())
        XCTAssertTrue(state.press(autorepeat:false).dispatch)
        let changedModifiersDuringHold=state.press(autorepeat:true,eligible:false)
        XCTAssertFalse(changedModifiersDuringHold.consume);XCTAssertFalse(changedModifiersDuringHold.dispatch)
        XCTAssertTrue(state.release())
    }
    func testResetOnPermissionLossDoesNotClaimUnrelatedRelease(){
        var state=F4PressState();XCTAssertTrue(state.press(autorepeat:false).dispatch)
        state.reset();XCTAssertFalse(state.claimed);XCTAssertFalse(state.release())
        XCTAssertFalse(state.press(autorepeat:true).dispatch);XCTAssertTrue(state.press(autorepeat:false).dispatch)
    }
}
