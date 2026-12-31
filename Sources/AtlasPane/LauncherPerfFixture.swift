#if ATLAS_LAUNCHER_QA
import AppKit
import SwiftUI
import Combine
import AtlasPaneCore

@MainActor private final class LegacyAnchorProbe:ObservableObject {@Published var anchor:String?}
@MainActor enum LauncherPerfFixture {
    static func run(to folder:URL){
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"]=="true",
              ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"]=="github-hosted",
              Bundle.main.bundleIdentifier=="com.zel0th.AtlasPane.QALauncher" else{exit(2)}
        let logical=CGSize(width:2560,height:1440)
        let model=AtlasModel(fixture:true)
        model.apps += (0..<500).map{AppEntry(path:"fixture:perf-\($0)",name:"QA \($0)",bundleID:"demo.atlas")}
        model.launcherPaged=false;model.launcherFullscreen=true;model.launcherResumePolicy = .remember
        model.show(.launcher);model.loadWallpaper(url:nil,targetSize:logical)
        let ids=model.launchItems.map(\.id)
        let legacy=LegacyAnchorProbe();var oldPublishes=0,newPublishes=0
        let oldToken=legacy.objectWillChange.sink{oldPublishes+=1}
        let newToken=model.objectWillChange.sink{newPublishes+=1}
        for id in ids{legacy.anchor=id;model.recordLauncherAnchor(id)}
        oldToken.cancel();newToken.cancel()
        let anchorPass=oldPublishes==ids.count && newPublishes==0 && model.launcherAnchor==ids.last
        model.resetLauncherPosition();let resetPass=model.launcherAnchor==nil
        var report:[String:Any]=["scope":"synthetic_offscreen_2560x1440_points_5120x2880_bitmap_not_physical_75Hz", "anchorWrites":ids.count,"legacyPublisherEvents":oldPublishes,"optimizedPublisherEvents":newPublishes,"anchorPassed":anchorPass,"resetPassed":resetPass]
        var baselineImage:CGImage?,optimizedImage:CGImage?
        func edgeSample(_ image:CGImage)->Int?{
            guard let tiny=image.cropping(to:CGRect(x:79,y:720,width:1,height:1)),
                  let ctx=CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data=ctx.data else{return nil}
            ctx.draw(tiny,in:CGRect(x:0,y:0,width:1,height:1));return Int(data.assumingMemoryBound(to:UInt8.self)[0])
        }
        if let cg=CGContext(data:nil,width:2560,height:1440,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue){
            for i in 0..<32 {cg.setFillColor(i.isMultiple(of:2) ? NSColor.black.cgColor:NSColor.white.cgColor);cg.fill(CGRect(x:CGFloat(i*80),y:0,width:80,height:1440))}
            if let source=cg.makeImage(){
                let start=ProcessInfo.processInfo.systemUptime
                let prepared=LauncherWallpaperRenderer.prepare(source,blur:10,targetSize:logical)
                report["wallpaperPreparationMs"]=(ProcessInfo.processInfo.systemUptime-start)*1000
                report["wallpaperPreparedPixels"]=[prepared.width,prepared.height]
                if let before=source.dataProvider?.data,let after=prepared.dataProvider?.data{
                    report["wallpaperPixelDataChanged"] = !CFEqual(before,after)
                }
                report["wallpaperSizePreserved"]=prepared.width==source.width && prepared.height==source.height
                baselineImage=source;optimizedImage=prepared
                if let before=edgeSample(source),let after=edgeSample(prepared){
                    report["wallpaperEdgeBefore"]=before;report["wallpaperEdgeAfter"]=after
                    report["wallpaperEdgeBlurred"]=before<10 && after>20 && after<235
                }
            }
        }
        if let path=model.icons.fixturePath(bundleID:"com.apple.finder"){
            let icon1=model.icons.icon(path:path,pixelSize:230)
            let icon2=model.icons.icon(path:path,pixelSize:230)
            report["iconCachePointerReused"]=icon1===icon2
            report["iconConcrete256Pixels"]=icon1.representations.contains{$0.pixelsWide==256 && $0.pixelsHigh==256 && $0 is NSBitmapImageRep}
        }
        let host=NSHostingView(rootView:AppLaunchSurface(model:model).frame(width:logical.width,height:logical.height))
        host.frame=CGRect(origin:.zero,size:logical)
        let window=NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=host;window.setContentSize(logical)
        host.layoutSubtreeIfNeeded()
        report["hostPoints"]=[host.bounds.width,host.bounds.height];report["actualWindowBackingScale"]=window.backingScaleFactor
        func finish(){
            let hardPass=anchorPass && resetPass && (report["wallpaperEdgeBlurred"] as? Bool == true) && (report["wallpaperSizePreserved"] as? Bool == true)
            report["deterministicOutcome"]=hardPass ? "pass_anchor_and_preblur":"fail_anchor_or_preblur"
            do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);let data=try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted]);try data.write(to:folder.appendingPathComponent("report.json"),options:.atomic);print(String(decoding:data,as:UTF8.self))}catch{exit(3)}
            window.orderOut(nil);exit(hardPass ? 0:3)
        }
        guard abs(host.bounds.width-logical.width)<1,abs(host.bounds.height-logical.height)<1,
              let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:5120,pixelsHigh:2880,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)
        else{report["renderOutcome"]="inconclusive_host_geometry_or_bitmap";finish();return}
        bitmap.size=logical;report["bitmapPixels"]=[bitmap.pixelsWide,bitmap.pixelsHigh]
        func render()->Double{let start=ProcessInfo.processInfo.systemUptime;host.layoutSubtreeIfNeeded();host.cacheDisplay(in:host.bounds,to:bitmap);return (ProcessInfo.processInfo.systemUptime-start)*1000}
        func scrollView(_ v:NSView)->NSScrollView?{if let s=v as? NSScrollView{return s};for child in v.subviews{if let s=scrollView(child){return s}};return nil}
        // Render the same synthetic stripes/viewport through the old live
        // blur and new prepared-image paths. This is bitmap wall time, not
        // frame rate, and never modifies a screen resolution.
        if let baselineImage {model.qaLiveWallpaperBlur=true;model.qaSetWallpaper(baselineImage)}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.5){
            if baselineImage != nil {
                report["liveBlurWarmupBitmapMs"]=render()
                report["liveBlurBitmapRenderMs"]=(0..<2).map{_ in render()}
            }
            if let optimizedImage {model.qaLiveWallpaperBlur=false;model.qaSetWallpaper(optimizedImage)}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5){
            let warmup=render();report["optimizedWarmupBitmapMs"]=warmup;report["optimizedBitmapRenderMs"]=(0..<2).map{_ in render()}
            report["renderOutcome"]="native_bitmap_capture_completed_not_frame_rate"
            if let scroll=scrollView(host){
                let clip=scroll.contentView;let before=clip.bounds.origin;let doc=clip.documentRect
                let extent=max(doc.minY,doc.maxY-clip.bounds.height)
                let y=before.y+500<=extent ? before.y+500:max(doc.minY,before.y-500)
                clip.scroll(to:CGPoint(x:before.x,y:y));scroll.reflectScrolledClipView(clip);host.layoutSubtreeIfNeeded()
                report["programmaticScrollBeforeY"]=before.y;report["programmaticScrollAfterY"]=clip.bounds.origin.y
                report["programmaticScrollOutcome"]=abs(clip.bounds.origin.y-before.y)>1 ? "native_clip_moved_not_wheel":"inconclusive_clip_did_not_move"
                report["postScrollBitmapMs"]=render()
            }else{report["programmaticScrollOutcome"]="inconclusive_no_exposed_scrollview"}
            if let png=bitmap.representation(using:.png,properties:[:]){
                try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                try? png.write(to:folder.appendingPathComponent("launcher-5k.png"),options:.atomic);report["bitmapPngBytes"]=png.count
            }
            finish()
            }
        }
    }
}
#endif
