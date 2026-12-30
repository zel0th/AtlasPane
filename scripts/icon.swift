import AppKit
let image=NSImage(size:NSSize(width:1024,height:1024),flipped:false){_ in
    let bg=NSBezierPath(roundedRect:CGRect(x:100,y:100,width:824,height:824),xRadius:182,yRadius:182)
    NSGradient(starting:NSColor(srgbRed:0.33,green:0.52,blue:0.92,alpha:1),ending:NSColor(srgbRed:0.13,green:0.20,blue:0.44,alpha:1))!.draw(in:bg,angle:90)
    let outline=NSBezierPath(roundedRect:CGRect(x:220,y:230,width:584,height:564),xRadius:85,yRadius:85)
    NSColor.white.withAlphaComponent(0.94).setStroke();outline.lineWidth=30;outline.stroke()
    let tiles=[CGRect(x:277,y:507,width:216,height:228),CGRect(x:531,y:507,width:216,height:228),CGRect(x:277,y:289,width:470,height:179)]
    for (i,tile) in tiles.enumerated(){NSColor.white.withAlphaComponent([0.98,0.46,0.72][i]).setFill();NSBezierPath(roundedRect:tile,xRadius:35,yRadius:35).fill()}
    return true
}
guard CommandLine.arguments.count==2,let t=image.tiffRepresentation,let rep=NSBitmapImageRep(data:t),let data=rep.representation(using:.png,properties:[:])else{exit(1)}
try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
