import AppKit
import SwiftUI
import AtlasPaneCore

enum LauncherBackdrop:String,CaseIterable,Hashable {
    case wallpaper,glass
    var label:String {self == .wallpaper ? L("System wallpaper","Системные обои"):L("Glass","Эффект стекла")}
}
extension SwitcherStyle {
    var label:String {
        switch self{case .thumbnails:return L("Thumbnails","Миниатюры");case .icons:return L("Icons","Значки");case .titles:return L("Titles","Заголовки")}
    }
}
extension Placement {
    var menuSymbol:String {
        switch self {
        case .left:return "rectangle.lefthalf.filled"
        case .right:return "rectangle.righthalf.filled"
        case .top:return "rectangle.tophalf.filled"
        case .bottom:return "rectangle.bottomhalf.filled"
        case .upperLeft:return "rectangle.inset.topleft.filled"
        case .upperRight:return "rectangle.inset.topright.filled"
        case .lowerLeft:return "rectangle.inset.bottomleft.filled"
        case .lowerRight:return "rectangle.inset.bottomright.filled"
        case .nextDisplay:return "arrow.right.to.line"
        case .previousDisplay:return "arrow.left.to.line"
        case .restore:return "arrow.uturn.backward"
        case .shrink:return "arrow.down.right.and.arrow.up.left"
        case .enlarge:return "arrow.up.left.and.arrow.down.right"
        case .maximize:return "rectangle.fill"
        default:return "rectangle.split.3x1"
        }
    }
}
struct WindowSwitchSurface:View {
    @ObservedObject var model:AtlasModel
    @State private var confirm:WindowEntry?
    @FocusState private var searchFocused:Bool
    @AccessibilityFocusState private var accessibilityWindow:UUID?
    var body:some View {
        let rows=model.filtered
        GeometryReader{g in
            VStack(spacing:8){
                if model.trusted{
                    // A non-editing search entry cannot accidentally become a
                    // first responder on held-hotkey opening and disarm it.
                    // Typing or explicitly clicking replaces it with a native
                    // text field; the controller already canceled release.
                    Group{
                        if model.switcherSearchActive{
                            HStack(spacing:8){
                                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                                TextField(L("Search windows","Поиск окон"),text:Binding(get:{model.query},set:model.setSwitcherQuery))
                                    .textFieldStyle(.plain).focused($searchFocused).onAppear{searchFocused=true}
                                    .accessibilityLabel(L("Search windows and applications","Поиск окон и приложений"))
                                if !model.query.isEmpty{Button{model.setSwitcherQuery("")}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel(L("Clear search","Очистить поиск"))}
                            }
                        }else{
                            Button{model.beginSwitcherSearch()}label:{
                                HStack(spacing:8){Image(systemName:"magnifyingglass");Text(L("Type to search windows","Начните вводить название окна"));Spacer(minLength:0)}
                                    .foregroundStyle(.secondary).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(L("Search windows and applications","Поиск окон и приложений"))
                        }
                    }.padding(9).background(.thinMaterial,in:Capsule()).frame(maxWidth:380)
                }
                if !model.trusted{
                    VStack(spacing:10){
                        Label(L("Allow window management","Разрешите управление окнами"),systemImage:"lock.shield").font(.headline)
                        Text(model.windowAccessShortDetail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .fixedSize(horizontal:false,vertical:true)
                        if model.canRequest(.accessibility){Button(L("Request access","Запросить доступ")){model.requestAX()}}
                        if let target=model.permissionTarget{
                            Button{model.requestTargetAX(target)}label:{
                                Text(L("Request: ","Запросить: ")+target.name).lineLimit(1)
                            }.help(L("Ask only for this application's windows","Запросить доступ только к окнам этого приложения"))
                        }
                        Button(model.usesGranularAX ? L("Choose apps in Settings","Выбрать приложения в настройках"):L("Open Accessibility settings","Открыть настройки доступа")){model.openAXSettings()}
                        Button(L("Check access","Проверить доступ")){model.checkPermissions()}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }else if rows.isEmpty{
                    VStack(spacing:8){
                        if model.loadingWindows{ProgressView().controlSize(.small)}
                        Text(model.loadingWindows ? L("Looking for windows…","Поиск окон…"):(model.query.isEmpty ? L("No windows","Нет окон"):L("No matching windows","Нет подходящих окон")))
                        if !model.loadingWindows && model.windowAccessScope == .selectedApplications{
                            Text(L("Only authorized apps are listed.","Показаны только разрешённые приложения.")).font(.caption).foregroundStyle(.secondary)
                            Button(L("Choose apps in Settings","Выбрать приложения в настройках")){model.openAXSettings()}
                            if let target=model.permissionTarget{
                                Button{model.requestTargetAX(target)}label:{Text(L("Request: ","Запросить: ")+target.name).lineLimit(1)}
                            }
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    if model.windowAccessScope == .selectedApplications{
                        HStack{
                            Label(L("Selected apps only","Только выбранные приложения"),systemImage:"lock.shield").font(.caption).foregroundStyle(.secondary)
                            Spacer(minLength:4)
                            if let target=model.permissionTarget{
                                Button{model.requestTargetAX(target)}label:{
                                    Text(L("Request: ","Запросить: ")+target.name).lineLimit(1)
                                }.controlSize(.small)
                            }
                            Button(L("Settings","Настройки")){model.openAXSettings()}.controlSize(.small)
                        }
                    }
                    ScrollViewReader{proxy in
                        ScrollView {
                            let cols=SwitcherGrid.columns(count:rows.count,width:g.size.width,style:model.switcherStyle,thumbnailPercent:model.switcherThumbnailPercent)
                            LazyVStack(spacing:8){
                                ForEach(Array(stride(from:0,to:rows.count,by:cols)),id:\.self){offset in
                                    HStack(spacing:8){
                                        ForEach(rows[offset..<min(offset+cols,rows.count)]){window in
                                            tile(window).frame(width:tileWidth(g.size.width,columns:cols)).id(window.id)
                                        }
                                    }.frame(maxWidth:.infinity)
                                }
                            }.padding(.vertical,4)
                        }.onChange(of:model.selected){_,id in if let id{proxy.scrollTo(id,anchor:.center)}}
                            .onChange(of:model.switcherThumbnailPercent){_,_ in if let id=model.selected{proxy.scrollTo(id,anchor:.center)}}
                    }
                    if !model.message.isEmpty{Text(model.message).font(.caption).lineLimit(2)}
                    if model.switcherStyle == .thumbnails {
                        thumbnailSizeControls
                        if !model.captureEnabled || !model.screenGranted {
                            HStack{
                                if !model.captureEnabled || model.canRequest(.screenCapture){
                                    Button(L("Enable window previews","Разрешить миниатюры")){model.enablePreviews()}.controlSize(.small)
                                }
                                if !model.screenGranted{
                                    Button(L("Screen recording settings","Настройки записи экрана")){model.openScreenSettings()}.controlSize(.small)
                                }
                            }
                        }else{
                            Text(captureSummary(rows)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }.padding(12)
                .onAppear{model.switcherGridWidth=g.size.width}
                .onChange(of:g.size.width){_,width in model.switcherGridWidth=width}
        }.background(.regularMaterial,in:RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(.primary.opacity(0.13)))
            .clipShape(RoundedRectangle(cornerRadius:22))
            .onChange(of:model.query){_,_ in if !model.filtered.contains(where:{$0.id==model.selected}){model.selected=model.filtered.first?.id}}
            .onChange(of:model.switcherSearchActive){_,active in searchFocused=active}
            // Focus assistive technology only in response to explicit result
            // navigation, not when a character changes the search projection.
            .onChange(of:model.switcherNavigationRevision){_,_ in accessibilityWindow=model.selected}
            .alert(L("Close this window?","Закрыть окно?"),isPresented:Binding(get:{confirm != nil},set:{if !$0{confirm=nil}})){
                Button(L("Cancel","Отмена"),role:.cancel){confirm=nil}
                Button(L("Close","Закрыть"),role:.destructive){if let w=confirm{_=model.engine.close(w);model.loadWindows()};confirm=nil}
            }message:{Text(L("The application may ask to save changes.","Приложение может предложить сохранить изменения."))}
    }
    private var thumbnailSizeControls:some View {
        HStack(spacing:6){
            Button{model.adjustSwitcherThumbnailSize(larger:false)}label:{Image(systemName:"minus.circle").frame(width:22,height:20)}
                .buttonStyle(.plain).disabled(model.switcherThumbnailPercent<=SwitcherThumbnailSize.range.lowerBound)
                .help(L("Shrink all thumbnails (⌘⇧−)","Уменьшить все миниатюры (⌘⇧−)"))
                .accessibilityLabel(L("Shrink all thumbnails","Уменьшить все миниатюры"))
            Button{model.setSwitcherThumbnailPercent(SwitcherThumbnailSize.standard)}label:{
                Text("\(model.switcherThumbnailPercent)%").font(.caption.monospacedDigit()).frame(minWidth:42)
            }.buttonStyle(.plain).help(L("Reset thumbnail size","Сбросить размер миниатюр"))
                .accessibilityLabel(L("Reset thumbnail size","Сбросить размер миниатюр"))
                .accessibilityValue("\(model.switcherThumbnailPercent)%")
            Button{model.adjustSwitcherThumbnailSize(larger:true)}label:{Image(systemName:"plus.circle").frame(width:22,height:20)}
                .buttonStyle(.plain).disabled(model.switcherThumbnailPercent>=SwitcherThumbnailSize.range.upperBound)
                .help(L("Enlarge all thumbnails (⌘⇧+)","Увеличить все миниатюры (⌘⇧+)"))
                .accessibilityLabel(L("Enlarge all thumbnails","Увеличить все миниатюры"))
        }.foregroundStyle(.secondary).frame(maxWidth:.infinity)
    }
    private func tileWidth(_ available:CGFloat,columns:Int)->CGFloat {
        let maxWidth=SwitcherGrid.tileMaximumWidth(style:model.switcherStyle,thumbnailPercent:model.switcherThumbnailPercent)
        return max(40,min(maxWidth,(available-24-CGFloat(columns-1)*8)/CGFloat(columns)))
    }
    private func icon(_ w:WindowEntry,size:CGFloat)->some View {
        Image(nsImage:model.icons.icon(path:w.app?.bundleURL?.path ?? (model.fixture ? model.icons.fixturePath(bundleID:w.bundleID):nil),fixtureSymbol:model.icons.fixtureSymbol(bundleID:w.bundleID))).resizable().scaledToFit().frame(width:size,height:size)
    }
    private func title(_ w:WindowEntry)->String {
        w.title.isEmpty ? L("Untitled window","Окно без заголовка"):w.title
    }
    private struct WindowStatusBadge:Identifiable{let symbol:String,label:String;var id:String{symbol}}
    private func statusLabels(_ w:WindowEntry)->[WindowStatusBadge] {
        var result:[WindowStatusBadge]=[]
        if w.minimized{result.append(.init(symbol:"minus.circle.fill",label:L("Minimized","Свёрнуто")))}
        if w.hidden{result.append(.init(symbol:"eye.slash.fill",label:L("Hidden application","Приложение скрыто")))}
        if w.fullscreen{result.append(.init(symbol:"arrow.up.left.and.arrow.down.right",label:L("Full screen","Полный экран")))}
        return result
    }
    private func badges(_ w:WindowEntry)->some View{
        HStack(spacing:5){ForEach(statusLabels(w)){status in
            Image(systemName:status.symbol).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                .help(status.label).accessibilityLabel(status.label)
        }}.frame(height:14)
    }
    private func identity(_ w:WindowEntry,centered:Bool=false)->some View{
        VStack(alignment:centered ? .center:.leading,spacing:2){
            Text(title(w)).font(.system(size:12,weight:.medium)).lineLimit(1)
            Text(w.appName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth:.infinity,alignment:centered ? .center:.leading)
    }
    private func previewStatus(_ w:WindowEntry)->String{
        if model.thumbnails[w.id] != nil{
            return model.staleThumbnailIDs.contains(w.id) ? L("Last preview","Последний снимок"):L("Window preview","Миниатюра окна")
        }
        if !model.captureEnabled{return L("Previews off","Миниатюры выключены")}
        if !model.screenGranted || model.thumbnailOutcome == .noPermission{return L("Screen access required","Нет доступа к экрану")}
        if model.thumbnailOutcome==nil{return L("Waiting for previews","Ожидание миниатюр")}
        return L("No preview","Нет миниатюры")
    }
    private func captureSummary(_ rows:[WindowEntry])->String{
        let count=rows.reduce(0){$0+(model.thumbnails[$1.id] == nil ? 0:1)}
        if model.thumbnailOutcome==nil && count==0{return L("Preparing window previews…","Подготовка миниатюр…")}
        let last=rows.reduce(0){$0+(model.staleThumbnailIDs.contains($1.id) && model.thumbnails[$1.id] != nil ? 1:0)}
        let summary=L("Previews: ","Миниатюры: ")+"\(count) / \(rows.count)"
        let cached=last>0 ? L(" · Last snapshots: "," · Последние снимки: ")+"\(last)":""
        if model.thumbnailOutcome==nil{return summary+cached+L(" · Preparing…"," · Подготовка…")}
        return summary+cached+(count<rows.count ? L(" · Icons for unavailable windows"," · Для остальных окон значки"):"")
    }
    private func tile(_ w:WindowEntry)->some View {
        let selected=model.selected==w.id
        let status=statusLabels(w).map(\.label)
        let detail=(status+(model.switcherStyle == .thumbnails ? [previewStatus(w)]:[])).joined(separator:", ")
        return Button{model.selected=w.id;model.focus(w)}label:{
            Group{
                switch model.switcherStyle{
                case .titles:
                    HStack(spacing:8){icon(w,size:26);identity(w);badges(w)}
                        .frame(maxWidth:.infinity,alignment:.leading).padding(7)
                case .icons:
                    VStack(spacing:5){icon(w,size:54);identity(w,centered:true);badges(w)}.frame(maxWidth:.infinity).padding(6)
                case .thumbnails:
                    VStack(alignment:.leading,spacing:6){
                        HStack(spacing:6){icon(w,size:26);identity(w)}
                        badges(w)
                        ZStack{
                            RoundedRectangle(cornerRadius:6).fill(.primary.opacity(0.05))
                            if let thumb=model.thumbnails[w.id]{
                                Image(nsImage:thumb).resizable().scaledToFit()
                                if model.staleThumbnailIDs.contains(w.id){
                                    VStack{Spacer();Text(L("Last preview","Последний снимок"))
                                        .font(.caption2).padding(.horizontal,6).padding(.vertical,3)
                                        .background(.regularMaterial,in:Capsule())}
                                        .padding(4)
                                }
                            }else{
                                VStack(spacing:4){icon(w,size:46)
                                    Text(previewStatus(w)).font(.caption2).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                                }.padding(4)
                            }
                        }.frame(height:SwitcherGrid.previewHeight(thumbnailPercent:model.switcherThumbnailPercent))
                    }.padding(7)
                }
            }.contentShape(Rectangle()).background(selected ? Color.accentColor.opacity(0.14):Color.clear,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(selected ? Color.accentColor:Color.clear,lineWidth:2))
        }.buttonStyle(.plain)
            .help(([title(w),w.appName]+status).joined(separator:"\n"))
            .accessibilityLabel(w.appName+", "+title(w))
            .accessibilityValue(detail)
            .accessibilityAddTraits(selected ? .isSelected:[])
            .accessibilityFocused($accessibilityWindow,equals:w.id)
        .contextMenu{
            Button(L("Focus","Активировать")){model.focus(w)}
            Button(w.minimized ? L("Restore","Восстановить"):L("Minimize","Свернуть")){_=model.engine.minimize(w);model.loadWindows()}
            Button(L("Full screen","Полный экран")){_=model.engine.fullscreen(w);model.loadWindows()}
            Button(L("Hide app","Скрыть приложение")){model.engine.hide(w);model.loadWindows()}
            Menu(L("Arrange","Разместить")){ForEach(Placement.allCases){p in Button(p.text){model.selected=w.id;model.move(p)}}}
            Divider();Button(L("Close window…","Закрыть окно…"),role:.destructive){confirm=w}
        }
    }
}

// Per-cell state avoids invalidating the launcher grid when one icon arrives.
private struct LauncherArtwork:View{
    let cache:IconCache
    let path:String?
    let symbol:String
    let pixels:Int
    let size:CGFloat
    private struct Request:Hashable,Sendable{let path:String?;let symbol:String;let pixels:Int}
    @State private var loaded:NSImage?
    @State private var loadedRequest:Request?
    init(cache:IconCache,path:String?,symbol:String,pixels:Int,size:CGFloat){
        self.cache=cache;self.path=path;self.symbol=symbol;self.pixels=pixels;self.size=size
    }
    private var request:Request{Request(path:path,symbol:symbol,pixels:pixels)}
    var body:some View{
        let key=request
        Group{
            if loadedRequest==key,let loaded{Image(nsImage:loaded).resizable().scaledToFit()}
            else{Image(systemName:symbol).resizable().scaledToFit().padding(size*0.15).foregroundStyle(.secondary)}
        }
        .frame(width:size,height:size)
        .task(id:key){@MainActor in
            guard let image=await cache.launcherIcon(path:key.path,symbol:key.symbol,pixels:key.pixels),
                  !Task.isCancelled else{return}
            loaded=image;loadedRequest=key
        }
    }
}

#if ATLAS_LAUNCHER_QA
private struct LauncherFixtureRectsKey:PreferenceKey {
    static var defaultValue:[String:CGRect]{[:]}
    static func reduce(value:inout [String:CGRect],nextValue:()->[String:CGRect]){
        value.merge(nextValue(),uniquingKeysWith:{_,new in new})
    }
}
#endif
private extension View {
    @ViewBuilder func launcherFixtureRect(_ id:String,model:AtlasModel)->some View {
#if ATLAS_LAUNCHER_QA
        if model.fixture {
            self.background(GeometryReader { proxy in
                Color.clear.preference(key:LauncherFixtureRectsKey.self,
                    value:[id:proxy.frame(in:.named("atlas.fixture.launcher"))])
            }.allowsHitTesting(false))
        }else{self}
#else
        self
#endif
    }
    @ViewBuilder func launcherFixtureSurface(_ model:AtlasModel)->some View {
#if ATLAS_LAUNCHER_QA
        if model.fixture{
            self.coordinateSpace(name:"atlas.fixture.launcher")
                .onPreferenceChange(LauncherFixtureRectsKey.self){values in
                    MainActor.assumeIsolated{model.qaLauncherRects=values}
                }
        }else{self}
#else
        self
#endif
    }
}

// A launcher drag is entirely local to this surface. Do not start a system
// pasteboard drag from a SwiftUI Button: native tracking may never begin,
// even when the window receives mouseDown/Dragged/Up. Keep hit geometry out
// of ObservableObject so scrolling updates only these bounded visible rects.
private final class LauncherDragGeometry {
    private(set) var tiles:[String:CGRect]=[:]
    private var tokens:[String:UUID]=[:]
    var viewport:CGRect = .null
    var folderExit:CGRect = .null
    private var suppressedID:String?
    private var suppressedUntil:TimeInterval=0
    func record(_ id:String,token:UUID,rect:CGRect){
        if rect.isNull || rect.isEmpty || rect.isInfinite{remove(id,token:token);return}
        tiles[id]=rect;tokens[id]=token
    }
    func remove(_ id:String,token:UUID){
        guard tokens[id]==token else{return}
        tiles.removeValue(forKey:id);tokens.removeValue(forKey:id)
    }
    func suppressClick(_ id:String){
        suppressedID=id
        suppressedUntil=ProcessInfo.processInfo.systemUptime+0.3
    }
    func permitsClick(_ id:String)->Bool{
        suppressedID != id || ProcessInfo.processInfo.systemUptime>=suppressedUntil
    }
    func target(at point:CGPoint,excluding source:String)->LauncherPointerHit?{
        LauncherPointerHit.resolve(point:point,viewport:viewport,tiles:tiles,excluding:source)
    }
}
private struct LauncherTileMeasurement:ViewModifier{
    let id:String
    let geometry:LauncherDragGeometry
    @State private var token=UUID()
    func body(content:Content)->some View{
        content.onGeometryChange(for:CGRect.self){$0.frame(in:.named("atlas.launcher.drag"))} action:{rect in
            geometry.record(id,token:token,rect:rect)
        }.onDisappear{geometry.remove(id,token:token)}
    }
}
private struct LauncherPointerDrag<Preview:View>:ViewModifier {
    let id:String
    let geometry:LauncherDragGeometry
    let preview:Preview
    let changed:(String)->Void
    let finish:(String,CGPoint)->Void
    @GestureState private var translation:CGSize? = nil
    func body(content:Content)->some View {
        content.contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:8,coordinateSpace:.named("atlas.launcher.drag"))
                .updating($translation){value,state,_ in state=value.translation}
                .onChanged{_ in geometry.suppressClick(id);changed(id)}
                .onEnded{value in
                    geometry.suppressClick(id)
                    finish(id,value.location)
                })
            .overlay{
                if let translation{
                    ZStack{
                        RoundedRectangle(cornerRadius:12).strokeBorder(Color.accentColor.opacity(0.75),lineWidth:2)
                        preview.opacity(0.78).offset(translation)
                            .shadow(color:.black.opacity(0.3),radius:5,y:3)
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }.zIndex(translation == nil ? 0:1)
    }
}

struct AppLaunchSurface:View {
    @ObservedObject var model:AtlasModel
    @Environment(\.displayScale) private var displayScale
    @State private var editApp:AppEntry?
    @State private var editFolder=false
    @State private var editText=""
    @State private var renamingFolder:String?
    @State private var folderTitleDraft=""
    @State private var folderTitleError=false
    @FocusState private var folderTitleFocused:Bool
    @State private var dragGeometry=LauncherDragGeometry()
    @FocusState private var searchFocused:Bool
    var body:some View {
        let items=model.launchItems
        let cols=min(10,max(4,model.columns)),rows=min(8,max(3,model.launcherRows))
        let free=model.freePlacementActive
        let cells=free ? model.freeGridCells:[]
        let pages=LauncherItem.pageCount(total:free ? cells.count:items.count,columns:cols,rows:rows)
        let folder=model.query.isEmpty && !model.showHidden ? model.selectedFolder:nil
        let inFolder=folder != nil
        GeometryReader { geo in
            let gridWidth=geo.size.width*0.84*CGFloat(model.launcherGridWidth/100)
            let contentHeight=max(100,geo.size.height-model.launcherTopInset)
            let organizerHeight:CGFloat=model.launcherEditing ? 42:0
            let folderHeightBudget=max(100,contentHeight-154-organizerHeight)
            let cellHeight=inFolder ? max(58,min(124,folderHeightBudget/CGFloat(rows))) :
                max(64,(contentHeight-(model.showHidden ? 146:104)-organizerHeight)/CGFloat(rows))
            let iconSize=max(28,min(115,min(cellHeight-(model.launcherHideNames ? 12:32),gridWidth/CGFloat(cols)-14)))
            let position=min(model.launcherPage,pages-1)
            let first=position*cols*rows
            let displayed=model.launcherPaged ? Array(items.dropFirst(first).prefix(cols*rows)):items
            let displayedCells=model.launcherPaged ? Array(cells.dropFirst(first).prefix(cols*rows)):cells
            let usedRows=max(1,min(rows,(displayed.count+cols-1)/cols))
            let folderGridHeight=min(folderHeightBudget,cellHeight*CGFloat(usedRows))
            let folderContentFits=cellHeight*CGFloat(max(1,(displayed.count+cols-1)/cols))<=folderGridHeight+0.5
            ZStack{
                Group{
                    if model.launcherBackdrop == .wallpaper,let wallpaper=model.wallpaper{
                        let image=Image(nsImage:wallpaper).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height)
#if ATLAS_LAUNCHER_QA
                        if model.fixture && model.qaLiveWallpaperBlur {
                            // Reference path for a bounded hosted A/B only.
                            image.blur(radius:model.launcherBlur).clipped().overlay(.black.opacity(0.12))
                        }else{image.clipped().overlay(.black.opacity(0.12))}
#else
                        // Wallpaper is decoded and blurred once off-main.
                        // No panel-sized live effect during scrolling.
                        image.clipped().overlay(.black.opacity(0.12))
#endif
                    }else{Rectangle().fill(.ultraThinMaterial)}
                }.contentShape(Rectangle()).onTapGesture{
                    if model.launcherEditing{model.resetLauncherSelection()}
                    else if inFolder{leaveFolder()}
                    else if model.showHidden{model.setHiddenLauncher(false)}
                    else if model.launcherDismissBlank{model.dismiss?()}
                }
                VStack(spacing:inFolder ? 18:14){
                    if let folder{
                        HStack(spacing:10){
                            Button{leaveFolder()}label:{
                                Image(systemName:"chevron.left").font(.headline).frame(width:30,height:30)
                            }.buttonStyle(.plain).accessibilityLabel(L("Back to applications","К списку приложений"))
                                .accessibilityIdentifier("launcher.back")
                            if renamingFolder==folder{
                                TextField(L("Folder name","Название папки"),text:$folderTitleDraft)
                                    // Match the native control foreground and opaque
                                    // text background, not the wallpaper/material's
                                    // inherited tint. This remains legible in both modes.
                                    .textFieldStyle(.plain).focused($folderTitleFocused)
                                    .foregroundColor(Color(nsColor:.textColor))
                                    .padding(.horizontal,8).padding(.vertical,4)
                                    .background(Color(nsColor:.textBackgroundColor),in:RoundedRectangle(cornerRadius:7))
                                    .font(.system(size:18)).frame(maxWidth:250)
                                    .onAppear{folderTitleFocused=true}
                                    .accessibilityIdentifier("launcher.folder.rename.field")
                                    .launcherFixtureRect("launcher.folder.rename.field",model:model)
                                    .onSubmit{saveRename(folder)}
                                    .onExitCommand{cancelRename()}
                                Button{saveRename(folder)}label:{Image(systemName:"checkmark")}
                                    .accessibilityLabel(L("Save","Сохранить"))
                                    .accessibilityIdentifier("launcher.folder.rename.save")
                                    .launcherFixtureRect("launcher.folder.rename.save",model:model)
                                    .buttonStyle(.borderedProminent)
                                Button{cancelRename()}label:{Image(systemName:"xmark")}
                                    .accessibilityLabel(L("Cancel","Отмена")).buttonStyle(.bordered)
                                if folderTitleError{
                                    Text(L("Choose a nonempty unique name","Введите непустое уникальное название"))
                                        .font(.caption).foregroundStyle(.orange).lineLimit(2)
                                }
                            }else{
                                Button{startRename(folder)}label:{
                                    HStack(spacing:6){
                                        Text(folder).font(.system(size:24,weight:.medium)).lineLimit(1)
                                        Image(systemName:"pencil").font(.caption)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel(L("Rename folder","Переименовать папку")+" "+folder)
                                    .accessibilityIdentifier("launcher.folder.rename")
                                    .launcherFixtureRect("launcher.folder.rename",model:model)
                                Label(L("Drag here to move out","Перетащите сюда в главное меню"),systemImage:"arrow.up.right.square")
                                    .font(.caption).lineLimit(2).padding(.horizontal,9).padding(.vertical,6)
                                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:8))
                                    .foregroundStyle(Color.primary)
                                    .contentShape(Rectangle())
                                    .help(L("Drag an app from this folder here","Перетащите приложение из этой папки сюда"))
                                    .accessibilityIdentifier("launcher.folder.move-out")
                                    .launcherFixtureRect("launcher.folder.move-out",model:model)
                                    .onGeometryChange(for:CGRect.self){$0.frame(in:.named("atlas.launcher.drag"))} action:{dragGeometry.folderExit=$0}
                                    .onDisappear{dragGeometry.folderExit = .null}
                                launcherEditButton
                                launcherUndoButton
                            }
                        }.foregroundStyle(model.wallpaper != nil ? Color.white:Color.primary)
                            .shadow(color:model.wallpaper != nil ? .black.opacity(0.55):.clear,radius:2,y:1)
                    }else{
                        VStack(spacing:8){
                            if model.showHidden{
                                HStack(spacing:10){
                                    Button{model.setHiddenLauncher(false)}label:{
                                        Image(systemName:"chevron.left").font(.headline).frame(width:30,height:30)
                                    }.buttonStyle(.plain)
                                    .accessibilityLabel(L("Back to applications","К списку приложений"))
                                    .accessibilityIdentifier("launcher.hidden.back").launcherFixtureRect("launcher.hidden.back",model:model)
                                    Text(L("Hidden applications","Скрытые приложения")).font(.system(size:23,weight:.medium))
                                }.foregroundStyle(model.wallpaper != nil ? Color.white:Color.primary)
                                    .shadow(color:model.wallpaper != nil ? .black.opacity(0.55):.clear,radius:2,y:1)
                            }
                            HStack(spacing:9){
                                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                                TextField(model.showHidden ? L("Search hidden apps","Поиск скрытых приложений"):L("Search apps","Поиск приложений"),
                                          text:$model.query).textFieldStyle(.plain).focused($searchFocused)
                                    .accessibilityIdentifier("launcher.search").launcherFixtureRect("launcher.search",model:model)
                                if !model.query.isEmpty{
                                    Button{model.query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)
                                        .accessibilityLabel(L("Clear search","Очистить поиск"))
                                        .accessibilityIdentifier("launcher.search.clear").launcherFixtureRect("launcher.search.clear",model:model)
                                }
                                if !model.showHidden{
                                    Button{model.setHiddenLauncher(true)}label:{Image(systemName:"eye.slash")}
                                        .buttonStyle(.plain).help(L("Show hidden","Показать скрытые"))
                                        .accessibilityLabel(L("Show hidden","Показать скрытые"))
                                        .accessibilityIdentifier("launcher.hidden.open").launcherFixtureRect("launcher.hidden.open",model:model)
                                }
                                launcherEditButton
                                launcherUndoButton
                                Menu{
                                    Button(L("Settings…","Настройки…")){model.navigate?(.settings)}
                                    Button(L("Refresh apps","Обновить список")){model.loadApps(force:true)}
                                    Button(model.showHidden ? L("Back to applications","К списку приложений"):L("Show hidden","Показать скрытые")){
                                        model.setHiddenLauncher(!model.showHidden)
                                    }
                                    Divider()
                                    Picker(L("Sort by","Сортировать по"),selection:$model.launcherOrdering){
                                        Text(L("Custom","Пользовательский")).tag(LauncherOrdering.custom)
                                        Text(L("Alphabetical","По алфавиту")).tag(LauncherOrdering.alphabetical)
                                        Text(L("Most used","По использованию")).tag(LauncherOrdering.usage)
                                    }
                                    Picker(L("Folders","Папки"),selection:$model.launcherFolderPlacement){
                                        Text(L("Mixed with apps","Вместе с приложениями")).tag(LauncherFolderPlacement.mixed)
                                        Text(L("Folders first","Сначала папки")).tag(LauncherFolderPlacement.foldersFirst)
                                    }
                                }label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize()
                            }.padding(10).background(.regularMaterial,in:Capsule()).frame(maxWidth:380)
                        }.padding(.top,16)
                    }
                    VStack(spacing:12){
                        if model.launcherEditing{launcherOrganizerControls}
                        if model.loadingApps && items.isEmpty{
                            ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity).frame(height:inFolder ? folderGridHeight:nil)
                        }else if items.isEmpty{
                            Text(L("No matching apps","Нет подходящих приложений")).foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity).frame(height:inFolder ? folderGridHeight:nil)
                        }else{
                            ScrollViewReader{scroll in
                            ScrollView{
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:cols),spacing:0){
                                    if free{
                                        ForEach(displayedCells){cell in
                                            Group{
                                                if let item=cell.item {
                                                    if let app=item.app{appTile(app,size:iconSize,height:cellHeight,inFolder:false)}
                                                    else if let folder=item.folder{folderTile(folder,apps:item.members,size:iconSize,height:cellHeight)}
                                                }else{emptyCell(cell.index,height:cellHeight)}
                                            }.id(cell.id)
                                        }
                                    }else{
                                        ForEach(displayed){item in
                                            Group{
                                                if let app=item.app{appTile(app,size:iconSize,height:cellHeight,inFolder:inFolder)}
                                                else if let folder=item.folder{folderTile(folder,apps:item.members,size:iconSize,height:cellHeight)}
                                            }.id(item.id)
                                        }
                                    }
                                }.scrollTargetLayout().frame(maxWidth:gridWidth).frame(maxWidth:.infinity)
                                .background(Color.clear.contentShape(Rectangle()).onTapGesture{
                                    if model.launcherEditing{model.resetLauncherSelection()}
                                    else if model.showHidden{model.setHiddenLauncher(false)}
                                    else if !inFolder && model.launcherDismissBlank{model.dismiss?()}
                                })
                            }.accessibilityIdentifier("launcher.scroll").launcherFixtureRect("launcher.scroll",model:model)
                            .onGeometryChange(for:CGRect.self){$0.frame(in:.named("atlas.launcher.drag"))} action:{dragGeometry.viewport=$0}
                            .scrollPosition(id:Binding<String?>(
                                get:{model.launcherPaged ? nil:model.launcherAnchor},
                                set:{model.recordLauncherAnchor($0)}
                            ),anchor:.top)
                            .scrollDisabled(inFolder ? folderContentFits : model.launcherPaged && cellHeight*CGFloat(rows)<=contentHeight-100)
                            // .hidden is only a preference on macOS and still
                            // displays a legacy white track with a mouse.
                            // .never affects this grid alone, not scrolling or AX.
                            .scrollIndicators(.never,axes:.vertical)
                            .frame(height:inFolder ? folderGridHeight:nil)
                            .onChange(of:model.launcherFocusedID){_,id in
                                if !model.launcherPaged,let id{scroll.scrollTo(id,anchor:nil)}
                            }
                            }
                        }
                        if model.launcherPaged && pages>1{
                            HStack(spacing:14){
                                Button{model.launcherPage=max(0,model.launcherPage-1)}label:{Image(systemName:"chevron.left")}.accessibilityLabel(L("Previous page","Предыдущая страница")).accessibilityIdentifier("launcher.previous").launcherFixtureRect("launcher.previous",model:model).disabled(model.launcherPage==0)
                                Text("\(min(model.launcherPage+1,pages)) / \(pages)").font(.caption.monospacedDigit())
                                Button{model.launcherPage=min(pages-1,model.launcherPage+1)}label:{Image(systemName:"chevron.right")}.accessibilityLabel(L("Next page","Следующая страница")).accessibilityIdentifier("launcher.next").launcherFixtureRect("launcher.next",model:model).disabled(model.launcherPage>=pages-1)
                            }.buttonStyle(.borderless)
                        }
                        if !model.message.isEmpty{Text(model.message).font(.caption)}
                    }
                    .padding(inFolder ? 18:0)
                    .frame(maxWidth:inFolder ? max(1,min(geo.size.width-24,gridWidth+36)):.infinity)
                    .background{
                        if inFolder{
                            RoundedRectangle(cornerRadius:30,style:.continuous)
                                .fill(.ultraThinMaterial)
                                .overlay{RoundedRectangle(cornerRadius:30,style:.continuous)
                                    .strokeBorder(.white.opacity(0.16),lineWidth:1)}
                                .shadow(color:.black.opacity(0.14),radius:18,y:8)
                        }
                    }
                }
                .padding(.top,model.launcherTopInset)
                .padding(.bottom,inFolder ? 0:16)
                .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:inFolder ? .center:.top)
            }
        }
        .coordinateSpace(name:"atlas.launcher.drag")
        .clipShape(RoundedRectangle(cornerRadius:model.launcherIsFullscreen ? 0:24))
        .launcherFixtureRect("launcher.root",model:model).launcherFixtureSurface(model)
        .onAppear{searchFocused=model.selectedFolder==nil}
        .onDisappear{model.launcherTextEntryActive=false}
        .onChange(of:model.launcherFocusedID){_,id in if id != nil{searchFocused=false}}
        .onChange(of:renamingFolder){_,name in model.launcherTextEntryActive=name != nil || editApp != nil}
        .onChange(of:editApp){_,app in model.launcherTextEntryActive=app != nil || renamingFolder != nil}
        .onChange(of:model.query){_,_ in model.resetLauncherPosition();model.resetLauncherSelection(endEditing:!model.showHidden && !model.query.isEmpty)}
        .onChange(of:model.selectedFolder){_,folder in
            model.resetLauncherPosition();model.resetLauncherSelection();searchFocused=folder==nil
            if renamingFolder != folder{cancelRename()}
        }
        .onChange(of:model.launcherPaged){_,_ in model.resetLauncherPosition();model.resetLauncherSelection()}
        .onChange(of:model.showHidden){_,_ in model.resetLauncherPosition();model.resetLauncherSelection(endEditing:true);searchFocused=true}
        .onChange(of:model.launcherOrdering){_,new in if new != .custom{model.resetLauncherPosition()}}
        .onChange(of:model.launcherFolderPlacement){_,_ in model.resetLauncherPosition()}
        .onChange(of:pages){_,new in
            if !model.loadingApps{model.launcherPage=min(model.launcherPage,max(0,new-1))}
        }
        .onChange(of:model.loadingApps){_,loading in
            if !loading{model.launcherPage=min(model.launcherPage,max(0,pages-1))}
        }
        .sheet(item:$editApp){app in
            VStack(alignment:.leading,spacing:14){
                Text(editFolder ? L("Assign folder","Назначить папку"):L("Display name","Имя приложения")).font(.headline)
                TextField(editFolder ? L("Folder (empty to remove)","Папка (пусто — удалить)"):L("Name (empty to reset)","Имя (пусто — сброс)"),text:$editText)
                HStack{Spacer();Button(L("Cancel","Отмена")){editApp=nil}.keyboardShortcut(.cancelAction)
                    Button(L("Save","Сохранить")){if editFolder{model.assign(app,folder:editText)}else{model.alias(app,name:editText)};editApp=nil}.keyboardShortcut(.defaultAction)}
            }.padding(24).frame(width:370)
        }
    }
    private var launcherEditButton:some View{
        Button{
            model.toggleLauncherEditing();searchFocused=false
        }label:{
            Label(model.launcherEditing ? L("Done","Готово"):L("Edit","Изменить"),
                  systemImage:model.launcherEditing ? "checkmark.circle.fill":"checkmark.circle")
                .labelStyle(.iconOnly)
        }.buttonStyle(.plain)
        .help(model.launcherEditing ? L("Finish organizing","Завершить редактирование"):L("Edit application arrangement","Редактировать расположение приложений"))
        .accessibilityLabel(model.launcherEditing ? L("Done","Готово"):L("Edit","Изменить"))
        .accessibilityIdentifier("launcher.edit")
        .launcherFixtureRect("launcher.edit",model:model)
        .disabled(!model.launcherEditing && !model.launcherCanSelect)
    }
    private var launcherUndoButton:some View{
        Button{model.undoLauncherEdit()}label:{Image(systemName:"arrow.uturn.backward")}
            .buttonStyle(.plain)
            .help(L("Undo last organizer change (⌘Z)","Отменить последнее изменение расположения (⌘Z)"))
            .accessibilityLabel(L("Undo","Отменить"))
            .accessibilityIdentifier("launcher.undo").launcherFixtureRect("launcher.undo",model:model)
            .disabled(!model.launcherCanUndo)
    }
    private var launcherOrganizerControls:some View{
        HStack(spacing:8){
            Text(L("Selected: \(model.launcherSelectedIDs.count)","Выбрано: \(model.launcherSelectedIDs.count)"))
                .font(.caption.monospacedDigit())
            if model.showHidden{
                Button(L("Show selected","Показать выбранные")){model.performLauncherBulk(.reveal)}
                    .disabled(model.launcherSelectedIDs.isEmpty)
                    .accessibilityIdentifier("launcher.edit.reveal").launcherFixtureRect("launcher.edit.reveal",model:model)
            }else{
                if model.selectedFolder==nil{
                    Button(L("Group","Сгруппировать")){model.groupLauncherSelection()}
                        .disabled(model.launcherSelectedIDs.count<2)
                        .accessibilityIdentifier("launcher.edit.group").launcherFixtureRect("launcher.edit.group",model:model)
                }else{
                    Button(L("Move out","В главное меню")){model.performLauncherBulk(.moveToRoot)}
                        .disabled(model.launcherSelectedIDs.isEmpty)
                        .accessibilityIdentifier("launcher.edit.move-out").launcherFixtureRect("launcher.edit.move-out",model:model)
                }
                Menu{
                    Menu(L("Move to folder","Переместить в папку")){
                        ForEach(model.folderNames.filter{$0 != model.selectedFolder},id:\.self){folder in
                            Button(folder){model.performLauncherBulk(.moveToFolder(folder))}
                        }
                    }.disabled(model.folderNames.filter{$0 != model.selectedFolder}.isEmpty || model.launcherSelectedIDs.isEmpty)
                    Button(L("Hide selected from launcher","Скрыть выбранные в меню")){model.performLauncherBulk(.hide)}
                        .disabled(model.launcherSelectedIDs.isEmpty)
                    Divider()
                    Button(L("Clear selection","Снять выделение")){model.resetLauncherSelection()}
                        .disabled(model.launcherSelectedIDs.isEmpty)
                }label:{Label(L("Actions","Действия"),systemImage:"ellipsis.circle").labelStyle(.iconOnly)}
                    .accessibilityLabel(L("Actions","Действия")).accessibilityIdentifier("launcher.edit.actions")
            }
            Button(L("Done","Готово")){model.toggleLauncherEditing()}
        }.buttonStyle(.bordered).controlSize(.small).padding(6)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:10))
    }
    @ViewBuilder private func selectionDecoration(_ id:String)->some View{
        if model.launcherFocusedID==id || model.launcherSelectedIDs.contains(id){
            RoundedRectangle(cornerRadius:13)
                .fill(model.launcherSelectedIDs.contains(id) ? Color.accentColor.opacity(0.20):Color.clear)
                .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(Color.accentColor,lineWidth:2)}
                .padding(3).allowsHitTesting(false)
        }
    }
    private func startRename(_ folder:String){
        folderTitleError=false;folderTitleDraft=folder;renamingFolder=folder
        folderTitleFocused=true
    }
    private func cancelRename(){
        renamingFolder=nil;folderTitleError=false;folderTitleDraft="";folderTitleFocused=false
    }
    private func saveRename(_ folder:String){
        if LauncherLayoutEdit.normalizedFolderName(folderTitleDraft)==folder{cancelRename();return}
        if model.renameLauncherFolder(folder,to:folderTitleDraft){cancelRename()}
        else{folderTitleError=true}
    }
    private func leaveFolder(){
        cancelRename();model.selectedFolder=nil;model.resetLauncherPosition()
    }
    private func icon(_ app:AppEntry,size:CGFloat)->some View{
        let path=model.fixture ? model.icons.fixturePath(bundleID:app.bundleID):app.path
        let requested=Int(ceil(size*displayScale))
        let pixels=requested<=64 ? 64 : requested<=128 ? 128 : 256
        return LauncherArtwork(cache:model.icons,path:path,symbol:model.icons.fixtureSymbol(bundleID:app.bundleID),pixels:pixels,size:size)
    }
    private func name(_ value:String,inFolder:Bool=false)->some View{
        Text(value).font(.system(size:13,weight:.medium)).lineLimit(2).multilineTextAlignment(.center)
            .foregroundStyle(!inFolder && model.wallpaper != nil ? Color.white:Color.primary)
            .shadow(color:!inFolder && model.wallpaper != nil ? .black.opacity(0.55):.clear,radius:2,y:1)
    }
    private func completeDrag(_ source:String,at point:CGPoint){
        if model.launcherCanEdit,model.selectedFolder != nil,renamingFolder==nil,
           source.hasPrefix("app:"),dragGeometry.folderExit.contains(point){
            let accepted=model.moveLauncherMemberOut(source)
#if ATLAS_LAUNCHER_QA
            if model.fixture{
                model.qaLauncherPointerDrop.merge(["source":source,"target":"folder.move-out",
                    "point":[Double(point.x),Double(point.y)],"insideRootExit":true,
                    "insideViewport":false,"accepted":accepted],uniquingKeysWith:{_,new in new})
            }
#endif
            return
        }
        let target=model.launcherCanEdit ? dragGeometry.target(at:point,excluding:source):nil
#if ATLAS_LAUNCHER_QA
        if model.fixture{
            model.qaLauncherPointerDrop.merge(["source":source,"target":target?.id ?? "",
                "point":[Double(point.x),Double(point.y)],"targetCount":dragGeometry.tiles.count,
                "insideViewport":dragGeometry.viewport.contains(point),"accepted":false],uniquingKeysWith:{_,new in new})
        }
#endif
        guard let target else{return}
        // Resolve the cell index at release, never retain an old index
        // across sorting, paging or a layout change during a gesture.
        let freeIndex=model.freePlacementActive ? model.freeGridCells.first(where:{$0.id==target.id})?.index:nil
        let accepted:Bool
        if target.id.hasPrefix("empty:"){
            accepted=freeIndex.map{model.moveFreeItem(source,to:$0)} ?? false
        }else{
            accepted=model.dropLauncherItem(source,on:target.id,zone:target.zone,freeIndex:freeIndex)
        }
#if ATLAS_LAUNCHER_QA
        if model.fixture{model.qaLauncherPointerDrop["accepted"]=accepted}
#endif
    }
    private func measuredTile<V:View>(_ tile:V,id:String)->some View{
        tile.modifier(LauncherTileMeasurement(id:id,geometry:dragGeometry))
    }
    @ViewBuilder private func draggableTile<V:View,P:View>(_ tile:V,id:String,preview:P)->some View{
        if model.launcherCanEdit && !model.launcherEditing{
            measuredTile(tile,id:id)
                .modifier(LauncherPointerDrag(id:id,geometry:dragGeometry,preview:preview,changed:{source in
#if ATLAS_LAUNCHER_QA
                    if model.fixture && model.qaLauncherPointerDrop["gestureSource"]==nil{
                        model.qaLauncherPointerDrop["gestureSource"]=source
                    }
#endif
                },finish:{source,point in completeDrag(source,at:point)}))
        }else{tile}
    }
    @ViewBuilder private func appTile(_ app:AppEntry,size:CGFloat,height:CGFloat,inFolder:Bool)->some View{
        let id="app:"+app.id
        let art=icon(app,size:size)
        let tile=Button{
            if dragGeometry.permitsClick(id){
                if model.launcherEditing{model.toggleLauncherSelection(id)}else{model.open(app)}
            }
        }label:{
            VStack(spacing:6){
                art
                if !model.launcherHideNames{name(model.organizer.name(app),inFolder:inFolder)}
            }.frame(maxWidth:.infinity,minHeight:height).contentShape(Rectangle()).opacity(!model.showHidden && model.organizer.hidden.contains(app.id) ? 0.53:1)
                .background{selectionDecoration(id)}
                .overlay(alignment:.topLeading){
                    if model.launcherEditing{
                        Image(systemName:model.launcherSelectedIDs.contains(id) ? "checkmark.circle.fill":"circle")
                            .font(.title3).foregroundStyle(Color.accentColor).padding(5).accessibilityHidden(true).allowsHitTesting(false)
                    }
                }
        }.buttonStyle(.plain).accessibilityLabel(model.organizer.name(app))
        .accessibilityAddTraits(model.launcherSelectedIDs.contains(id) ? .isSelected:[])
        .accessibilityIdentifier("launcher.item."+id).launcherFixtureRect("launcher.item."+id,model:model)
        .contextMenu{
            Button(L("Open","Открыть")){model.open(app)}
            Button(model.organizer.favorites.contains(app.id) ? L("Remove favorite","Убрать из избранного"):L("Favorite","В избранное")){model.favorite(app)}
            if inFolder && model.launcherCanEdit{
                Button(L("Move to main menu","В главное меню")){_=model.moveLauncherMemberOut(id)}
            }
            Button(L("Assign folder…","Назначить папку…")){editFolder=true;editText=model.organizer.folders[app.id] ?? "";editApp=app}
            Button(L("Rename…","Переименовать…")){editFolder=false;editText=model.organizer.aliases[app.id] ?? "";editApp=app}
            Button(model.organizer.hidden.contains(app.id) ? L("Show again","Показать снова"):L("Hide from launcher","Скрыть в меню")){model.hideApp(app)}
            if !model.fixture{Button(L("Reveal in Finder","Показать в Finder")){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:app.path)])}}
        }
        if model.showHidden && !model.launcherEditing{
            tile.overlay(alignment:.topTrailing){
                Button{model.hideApp(app)}label:{Image(systemName:"eye").frame(width:26,height:26).background(.regularMaterial,in:Circle())}
                    .buttonStyle(.plain).help(L("Show again","Показать снова"))
                    .accessibilityLabel(L("Show again","Показать снова"))
                    .accessibilityIdentifier("launcher.hidden.restore:"+app.id).launcherFixtureRect("launcher.hidden.restore:"+app.id,model:model)
            }
        }else{
            draggableTile(tile,id:id,preview:art.scaleEffect(min(1,64/size)).accessibilityHidden(true).allowsHitTesting(false))
        }
    }
    private func folderTile(_ folder:String,apps:[AppEntry],size:CGFloat,height:CGFloat)->some View{
        let id="folder:"+folder
        let tile=Button{
            if dragGeometry.permitsClick(id) && model.launcherSelectedIDs.isEmpty{model.selectedFolder=folder;model.resetLauncherPosition()}
        }label:{
            VStack(spacing:6){
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(size*0.22),spacing:size*0.065),count:3),spacing:size*0.065){
                    ForEach(Array(apps.prefix(9))){app in icon(app,size:size*0.22)}
                }.frame(width:size,height:size,alignment:.top).padding(.top,size*0.085)
                    .frame(width:size,height:size).background(.regularMaterial,in:RoundedRectangle(cornerRadius:size*0.23))
                if !model.launcherHideNames{name(folder)}
            }.frame(maxWidth:.infinity,minHeight:height).contentShape(Rectangle()).background{selectionDecoration(id)}
        }.buttonStyle(.plain).disabled(model.launcherEditing && !model.launcherSelectedIDs.isEmpty).accessibilityLabel(folder).accessibilityIdentifier("launcher.item."+id).launcherFixtureRect("launcher.item."+id,model:model)
        .contextMenu{
            Button(L("Rename folder…","Переименовать папку…")){
                model.selectedFolder=folder;model.resetLauncherPosition();startRename(folder)
            }
        }
        return draggableTile(tile,id:id,preview:Image(systemName:"folder.fill").font(.system(size:min(64,size))).foregroundStyle(.blue).accessibilityHidden(true).allowsHitTesting(false))
    }
    private func emptyCell(_ index:Int,height:CGFloat)->some View{
        let tile=RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.16),style:StrokeStyle(lineWidth:1,dash:[4,5]))
            .padding(6).frame(maxWidth:.infinity,minHeight:height,maxHeight:height)
            .contentShape(Rectangle())
            .accessibilityLabel(L("Empty cell","Свободная ячейка")+" "+String(index+1))
            .accessibilityIdentifier("launcher.empty:"+String(index))
            .launcherFixtureRect("launcher.empty:"+String(index),model:model)
        return measuredTile(tile,id:"empty:"+String(index))
    }
}
