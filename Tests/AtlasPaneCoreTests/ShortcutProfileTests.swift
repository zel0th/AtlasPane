import Foundation
import XCTest
@testable import AtlasPaneCore

final class ShortcutProfileTests:XCTestCase {
    private let modifiers=ShortcutChord.control|ShortcutChord.option
    func testDefaultsPreservePriorBindingsAndUnassignedLayouts(){
        let p=ShortcutProfile()
        XCTAssertEqual(p.binding(.launcher),ShortcutChord(key:49,modifiers:modifiers))
        XCTAssertEqual(p.binding(.layout)?.label,"⌃⌥L")
        XCTAssertEqual(p.binding(.left)?.label,"⌃⌥←")
        XCTAssertEqual(p.binding(.nextDisplay)?.label,"⌃⌥⌘→")
        XCTAssertNil(p.binding(.center));XCTAssertNil(p.binding(.upperLeft))
        XCTAssertEqual(Set(ShortcutAction.allCases.compactMap(\.placement)),Set(Placement.allCases))
    }
    func testRejectsDuplicateSingleKeyAndReservedShortcuts(){
        var p=ShortcutProfile();let old=p
        XCTAssertEqual(p.set(p.binding(.left),for:.right),.duplicate(.left))
        XCTAssertEqual(p.set(.init(key:0,modifiers:0),for:.left),.invalid)
        XCTAssertEqual(p.set(.init(key:48,modifiers:ShortcutChord.command),for:.left),.reserved)
        XCTAssertEqual(p.set(.init(key:48,modifiers:ShortcutChord.option|ShortcutChord.shift),for:.left),.reserved)
        XCTAssertEqual(p.set(.init(key:27,modifiers:ShortcutChord.command|ShortcutChord.shift),for:.left),.reserved)
        XCTAssertEqual(p.set(.init(key:53,modifiers:ShortcutChord.command|ShortcutChord.option),for:.left),.reserved)
        XCTAssertEqual(p.set(.init(key:8,modifiers:ShortcutChord.command),for:.left),.reserved)
        XCTAssertEqual(p,old)
    }
    func testRoundtripPreservesExplicitClearAndCustomAssignment()throws{
        var p=ShortcutProfile();XCTAssertNil(p.set(nil,for:.launcher))
        let custom=ShortcutChord(key:38,modifiers:modifiers|ShortcutChord.shift)
        XCTAssertNil(p.set(custom,for:.upperLeft))
        let loaded=ShortcutProfile.load(try JSONEncoder().encode(p))
        XCTAssertEqual(loaded,p);XCTAssertNil(loaded.binding(.launcher));XCTAssertEqual(loaded.binding(.upperLeft),custom)
        XCTAssertEqual(ShortcutProfile.load(nil),ShortcutProfile());XCTAssertEqual(ShortcutProfile.load(Data("bad".utf8)),ShortcutProfile())
    }
    func testReservationRejectsCorruptProfile(){
        let data=Data("{\"assigned\":{\"launcher\":{\"key\":48,\"modifiers\":256}}}".utf8)
        XCTAssertEqual(ShortcutProfile.load(data),ShortcutProfile())
    }
    func testSettingsSearchLocalizedTermsAndMultipleWords(){
        XCTAssertTrue(SettingsSearch.matches(query:"  Запись ЭКРАНА ",fields:["Разрешения","Запись экрана, мониторинг ввода"]))
        XCTAssertTrue(SettingsSearch.matches(query:"window shortcuts",fields:["Window switcher","shortcuts"]))
        XCTAssertFalse(SettingsSearch.matches(query:"window moon",fields:["window","shortcuts"]))
        XCTAssertTrue(SettingsSearch.matches(query:"écran",fields:["Ecran"]))
    }
}
