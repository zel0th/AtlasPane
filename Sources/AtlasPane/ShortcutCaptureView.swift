import AppKit
import SwiftUI
import AtlasPaneCore

/// The recorder is a focused, visible AppKit control, not a keyboard monitor.
/// Key codes are retained only for an explicitly recorded chord.
struct ShortcutCaptureView:NSViewRepresentable {
    let active:()->Bool,record:(ShortcutChord)->Void,cancel:()->Void
    func makeNSView(context:Context)->ShortcutRecorderControl{
        let view=ShortcutRecorderControl();view.active=active;view.record=record;view.cancel=cancel
        return view
    }
    func updateNSView(_ view:ShortcutRecorderControl,context:Context){view.active=active;view.record=record;view.cancel=cancel}
    static func dismantleNSView(_ view:ShortcutRecorderControl,coordinator:()){view.active={false};view.record={_ in};view.cancel={}}
}
final class ShortcutRecorderControl:NSView {
    var active:()->Bool={false},record:(ShortcutChord)->Void={_ in},cancel:()->Void={}
    override var acceptsFirstResponder:Bool{true}
    override func viewDidMoveToWindow(){super.viewDidMoveToWindow();DispatchQueue.main.async{[weak self] in
        guard let self,self.active(),let window=self.window,window.isKeyWindow else{return}
        window.makeFirstResponder(self)
    }}
    override func draw(_ dirtyRect:NSRect){super.draw(dirtyRect)
        let border=NSBezierPath(roundedRect:bounds.insetBy(dx:1,dy:1),xRadius:5,yRadius:5)
        NSColor.controlBackgroundColor.setFill();border.fill();NSColor.controlAccentColor.setStroke();border.lineWidth=1;border.stroke()
        let text=L("⌘ / ⌃ / ⌥ + key · Esc cancels","⌘ / ⌃ / ⌥ + клавиша · Esc отменяет") as NSString
        text.draw(at:NSPoint(x:8,y:4),withAttributes:[.font:NSFont.systemFont(ofSize:11),.foregroundColor:NSColor.secondaryLabelColor])
    }
    override func mouseDown(with event:NSEvent){window?.makeFirstResponder(self)}
    override func performKeyEquivalent(with event:NSEvent)->Bool{
        guard active(),window?.isKeyWindow==true,window?.firstResponder===self else{return super.performKeyEquivalent(with:event)}
        keyDown(with:event);return true
    }
    override func keyDown(with event:NSEvent){
        guard active(),window?.isKeyWindow==true else{super.keyDown(with:event);return}
        guard !event.isARepeat else{return}
        let flags=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode==53,flags.intersection([.command,.control,.option,.shift]).isEmpty{cancel();return}
        var modifiers:UInt32=0
        if flags.contains(.control){modifiers |= ShortcutChord.control}
        if flags.contains(.option){modifiers |= ShortcutChord.option}
        if flags.contains(.shift){modifiers |= ShortcutChord.shift}
        if flags.contains(.command){modifiers |= ShortcutChord.command}
        record(ShortcutChord(key:UInt32(event.keyCode),modifiers:modifiers))
    }
    override func resignFirstResponder()->Bool{
        DispatchQueue.main.async{[weak self] in guard let self,self.active(),self.window?.firstResponder !== self else{return};self.cancel()}
        return super.resignFirstResponder()
    }
}
