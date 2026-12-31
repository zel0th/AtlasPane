import AppKit
import SwiftUI
import UniformTypeIdentifiers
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
        case .maximize:return "rectangle.fill"
        default:return "rectangle.split.3x1"
        }
    }
}
struct WindowSwitchSurface:View {
    @ObservedObject var model:AtlasModel
    @State private var confirm:WindowEntry?
    @FocusState private var searchFocused:Bool
    var body:some View {
        let rows=model.filtered
        GeometryReader{g in
            VStack(spacing:8){
                if model.trusted && !model.holdToSwitch{
                    HStack(spacing:8){
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField(L("Search windows","Поиск окон"),text:$model.query).textFieldStyle(.plain).focused($searchFocused)
                        if !model.query.isEmpty{Button{model.query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                    }.padding(9).background(.thinMaterial,in:Capsule()).frame(maxWidth:380).onAppear{searchFocused=true}
                }
                if !model.trusted{
                    VStack(spacing:10){
                        Label(L("Allow window management","Разрешите управление окнами"),systemImage:"lock.shield").font(.headline)
                        Button(L("Open Accessibility settings","Открыть универсальный доступ")){model.requestAX()}
                        Button(L("Check access","Проверить доступ")){model.checkPermissions()}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }else if rows.isEmpty{
                    VStack(spacing:8){
                        if model.loadingWindows{ProgressView().controlSize(.small)}
                        Text(model.loadingWindows ? L("Looking for windows…","Поиск окон…"):(model.query.isEmpty ? L("No windows","Нет окон"):L("No matching windows","Нет подходящих окон")))
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    ScrollViewReader{proxy in
                        ScrollView {
                            let cols=SwitcherGrid.columns(count:rows.count,width:g.size.width,style:model.switcherStyle)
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
                    }
                    if !model.message.isEmpty{Text(model.message).font(.caption).lineLimit(2)}
                    if model.switcherStyle == .thumbnails {
                        if !model.captureEnabled || !model.screenGranted {
                            Button(L("Enable window previews","Разрешить миниатюры")){model.enablePreviews()}.controlSize(.small)
                        } else if model.thumbnailOutcome == .noTargets || model.thumbnailOutcome == .completed(0) || model.thumbnailOutcome == .unavailable {
                            Text(L("Window previews unavailable; icons shown instead.","Миниатюры недоступны; показаны значки.")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.padding(12)
        }.background(.regularMaterial,in:RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(.primary.opacity(0.13)))
            .clipShape(RoundedRectangle(cornerRadius:22))
            .onChange(of:model.query){_,_ in if !model.filtered.contains(where:{$0.id==model.selected}){model.selected=model.filtered.first?.id}}
            .alert(L("Close this window?","Закрыть окно?"),isPresented:Binding(get:{confirm != nil},set:{if !$0{confirm=nil}})){
                Button(L("Cancel","Отмена"),role:.cancel){confirm=nil}
                Button(L("Close","Закрыть"),role:.destructive){if let w=confirm{_=model.engine.close(w);model.loadWindows()};confirm=nil}
            }message:{Text(L("The application may ask to save changes.","Приложение может предложить сохранить изменения."))}
    }
    private func tileWidth(_ available:CGFloat,columns:Int)->CGFloat {
        let maxWidth=model.switcherStyle == .titles ? 540:(model.switcherStyle == .icons ? 110:280)
        return max(40,min(CGFloat(maxWidth),(available-24-CGFloat(columns-1)*8)/CGFloat(columns)))
    }
    private func icon(_ w:WindowEntry,size:CGFloat)->some View {
        Image(nsImage:model.icons.icon(path:w.app?.bundleURL?.path ?? (model.fixture ? model.icons.fixturePath(bundleID:w.bundleID):nil),fixtureSymbol:model.icons.fixtureSymbol(bundleID:w.bundleID))).resizable().scaledToFit().frame(width:size,height:size)
    }
    private func tile(_ w:WindowEntry)->some View {
        let title=w.title.isEmpty ? w.appName:w.title
        let selected=model.selected==w.id
        return Button{model.selected=w.id;model.focus(w)}label:{
            Group{
                switch model.switcherStyle{
                case .titles:
                    HStack(spacing:8){icon(w,size:24);Text(title).lineLimit(1);Spacer(minLength:0);if w.minimized{Image(systemName:"minus.circle").foregroundStyle(.secondary)}}
                        .frame(maxWidth:.infinity,alignment:.leading).padding(7)
                case .icons:
                    VStack(spacing:5){icon(w,size:60);Text(title).font(.caption).lineLimit(1)}.frame(maxWidth:.infinity).padding(6)
                case .thumbnails:
                    VStack(alignment:.leading,spacing:6){
                        HStack(spacing:5){icon(w,size:22);Text(title).font(.system(size:12,weight:.medium)).lineLimit(1);Spacer(minLength:0);if w.minimized{Image(systemName:"minus.circle").font(.caption)}}
                        ZStack{
                            RoundedRectangle(cornerRadius:6).fill(.primary.opacity(0.05))
                            if let thumb=model.thumbnails[w.id]{Image(nsImage:thumb).resizable().scaledToFit()}
                            else{icon(w,size:52)}
                        }.frame(height:132)
                    }.padding(7)
                }
            }.contentShape(Rectangle()).background(selected ? Color.accentColor.opacity(0.14):Color.clear,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(selected ? Color.accentColor:Color.clear,lineWidth:2))
        }.buttonStyle(.plain)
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

struct AppLaunchSurface:View {
    @ObservedObject var model:AtlasModel
    @Environment(\.displayScale) private var displayScale
    @State private var editApp:AppEntry?
    @State private var editFolder=false
    @State private var editText=""
    @FocusState private var searchFocused:Bool
    var body:some View {
        let items=model.launchItems
        let cols=min(10,max(4,model.columns)),rows=min(8,max(3,model.launcherRows))
        let free=model.freePlacementActive
        let cells=free ? model.freeGridCells:[]
        let pages=LauncherItem.pageCount(total:free ? cells.count:items.count,columns:cols,rows:rows)
        let folder=model.query.isEmpty ? model.selectedFolder:nil
        let inFolder=folder != nil
        GeometryReader { geo in
            let gridWidth=geo.size.width*0.84*CGFloat(model.launcherGridWidth/100)
            let contentHeight=max(100,geo.size.height-model.launcherTopInset)
            let folderHeightBudget=max(100,contentHeight-154)
            let cellHeight=inFolder ? max(58,min(124,folderHeightBudget/CGFloat(rows))) :
                max(64,(contentHeight-104)/CGFloat(rows))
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
                    if inFolder{leaveFolder()}
                    else if model.launcherDismissBlank{model.dismiss?()}
                }
                VStack(spacing:inFolder ? 18:14){
                    if let folder{
                        HStack(spacing:10){
                            Button{leaveFolder()}label:{
                                Image(systemName:"chevron.left").font(.headline).frame(width:30,height:30)
                            }.buttonStyle(.plain).accessibilityLabel(L("Back to applications","К списку приложений"))
                                .accessibilityIdentifier("launcher.back")
                            Text(folder).font(.system(size:24,weight:.medium))
                                .lineLimit(1)
                        }.foregroundStyle(model.wallpaper != nil ? Color.white:Color.primary)
                            .shadow(color:model.wallpaper != nil ? .black.opacity(0.55):.clear,radius:2,y:1)
                    }else{
                        HStack(spacing:9){
                            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                            TextField(L("Search apps","Поиск приложений"),text:$model.query).textFieldStyle(.plain).focused($searchFocused)
                            if !model.query.isEmpty{Button{model.query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                            Menu{
                                Button(L("Settings…","Настройки…")){model.navigate?(.settings)}
                                Button(L("Refresh apps","Обновить список")){model.loadApps(force:true)}
                                Toggle(L("Show hidden","Показать скрытые"),isOn:$model.showHidden)
                            }label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).fixedSize()
                        }.padding(10).background(.regularMaterial,in:Capsule()).frame(maxWidth:380).padding(.top,16)
                    }
                    VStack(spacing:12){
                        if model.loadingApps && items.isEmpty{
                            ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity).frame(height:inFolder ? folderGridHeight:nil)
                        }else if items.isEmpty{
                            Text(L("No matching apps","Нет подходящих приложений")).foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity).frame(height:inFolder ? folderGridHeight:nil)
                        }else{
                            ScrollView{
                                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:cols),spacing:0){
                                    if free{
                                        ForEach(displayedCells){cell in
                                            Group{
                                                if let item=cell.item {
                                                    if let app=item.app{appTile(app,size:iconSize,height:cellHeight,inFolder:false,freeIndex:cell.index)}
                                                    else if let folder=item.folder{folderTile(folder,apps:item.members,size:iconSize,height:cellHeight,freeIndex:cell.index)}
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
                                    if !inFolder && model.launcherDismissBlank{model.dismiss?()}
                                })
                            }.accessibilityIdentifier("launcher.scroll").launcherFixtureRect("launcher.scroll",model:model).scrollPosition(id:Binding<String?>(
                                get:{model.launcherPaged ? nil:model.launcherAnchor},
                                set:{model.recordLauncherAnchor($0)}
                            ),anchor:.top)
                            .scrollDisabled(inFolder ? folderContentFits : model.launcherPaged && cellHeight*CGFloat(rows)<=contentHeight-100)
                            // .hidden is only a preference on macOS and still
                            // displays a legacy white track with a mouse.
                            // .never affects this grid alone, not scrolling or AX.
                            .scrollIndicators(.never,axes:.vertical)
                            .frame(height:inFolder ? folderGridHeight:nil)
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
        .clipShape(RoundedRectangle(cornerRadius:model.launcherFullscreen ? 0:24))
        .launcherFixtureRect("launcher.root",model:model).launcherFixtureSurface(model)
        .onAppear{searchFocused=model.selectedFolder==nil}
        .onChange(of:model.query){_,_ in model.resetLauncherPosition()}
        .onChange(of:model.selectedFolder){_,folder in model.resetLauncherPosition();searchFocused=folder==nil}
        .onChange(of:model.launcherPaged){_,_ in model.resetLauncherPosition()}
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
    private func leaveFolder(){
        model.selectedFolder=nil;model.resetLauncherPosition()
    }
    private func icon(_ app:AppEntry,size:CGFloat)->some View{
        let path=model.fixture ? model.icons.fixturePath(bundleID:app.bundleID):app.path
        return Image(nsImage:model.icons.icon(path:path,fixtureSymbol:model.icons.fixtureSymbol(bundleID:app.bundleID),pixelSize:Int(ceil(size*displayScale)))).resizable().scaledToFit().frame(width:size,height:size)
    }
    private func name(_ value:String,inFolder:Bool=false)->some View{
        Text(value).font(.system(size:13,weight:.medium)).lineLimit(2).multilineTextAlignment(.center)
            .foregroundStyle(!inFolder && model.wallpaper != nil ? Color.white:Color.primary)
            .shadow(color:!inFolder && model.wallpaper != nil ? .black.opacity(0.55):.clear,radius:2,y:1)
    }
    private func appTile(_ app:AppEntry,size:CGFloat,height:CGFloat,inFolder:Bool,freeIndex:Int?=nil)->some View{
        Button{model.open(app)}label:{
            VStack(spacing:6){
                icon(app,size:size)
                if !model.launcherHideNames{name(model.organizer.name(app),inFolder:inFolder)}
            }.frame(maxWidth:.infinity,minHeight:height).opacity(model.organizer.hidden.contains(app.id) ? 0.53:1)
        }.buttonStyle(.plain).accessibilityLabel(model.organizer.name(app)).accessibilityIdentifier("launcher.item.app:"+app.id).launcherFixtureRect("launcher.item.app:"+app.id,model:model)
        .contextMenu{
            Button(L("Open","Открыть")){model.open(app)}
            Button(model.organizer.favorites.contains(app.id) ? L("Remove favorite","Убрать из избранного"):L("Favorite","В избранное")){model.favorite(app)}
            Button(L("Assign folder…","Назначить папку…")){editFolder=true;editText=model.organizer.folders[app.id] ?? "";editApp=app}
            Button(L("Rename…","Переименовать…")){editFolder=false;editText=model.organizer.aliases[app.id] ?? "";editApp=app}
            Button(model.organizer.hidden.contains(app.id) ? L("Show again","Показать снова"):L("Hide from launcher","Скрыть в меню")){model.hideApp(app)}
            if !model.fixture{Button(L("Reveal in Finder","Показать в Finder")){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:app.path)])}}
        }.onDrag{NSItemProvider(object:(freeIndex != nil ? "app:"+app.id:app.id) as NSString)}
        .onDrop(of:[UTType.text],isTargeted:nil){providers in
            guard let provider=providers.first else{return false}
            _=provider.loadObject(ofClass:NSString.self){value,_ in
                guard let id=value as? String else{return}
                Task{@MainActor in if let freeIndex{model.moveFreeItem(id,to:freeIndex)}else{model.moveApp(id,before:app.id)}}
            };return true
        }
    }
    @ViewBuilder private func folderTile(_ folder:String,apps:[AppEntry],size:CGFloat,height:CGFloat,freeIndex:Int?=nil)->some View{
        let tile=Button{model.selectedFolder=folder;model.resetLauncherPosition()}label:{
            VStack(spacing:6){
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(size*0.22),spacing:size*0.065),count:3),spacing:size*0.065){
                    ForEach(Array(apps.prefix(9))){app in icon(app,size:size*0.22)}
                }.frame(width:size,height:size,alignment:.top).padding(.top,size*0.085)
                    .frame(width:size,height:size).background(.regularMaterial,in:RoundedRectangle(cornerRadius:size*0.23))
                if !model.launcherHideNames{name(folder)}
            }.frame(maxWidth:.infinity,minHeight:height)
        }.buttonStyle(.plain).accessibilityLabel(folder).accessibilityIdentifier("launcher.item.folder:"+folder).launcherFixtureRect("launcher.item.folder:"+folder,model:model)
        if let freeIndex {
            tile.onDrag{NSItemProvider(object:("folder:"+folder) as NSString)}
                .onDrop(of:[UTType.text],isTargeted:nil){providers in dropFree(providers,to:freeIndex)}
        }else{
            tile.onDrop(of:[UTType.text],isTargeted:nil){providers in
                guard let provider=providers.first else{return false}
                _=provider.loadObject(ofClass:NSString.self){value,_ in
                    guard let id=value as? String else{return}
                    Task{@MainActor in if let app=model.apps.first(where:{$0.id==id}){model.assign(app,folder:folder)}}
                };return true
            }
        }
    }
    private func emptyCell(_ index:Int,height:CGFloat)->some View{
        RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.16),style:StrokeStyle(lineWidth:1,dash:[4,5]))
            .padding(6).frame(maxWidth:.infinity,minHeight:height,maxHeight:height)
            .contentShape(Rectangle())
            .accessibilityLabel(L("Empty cell","Свободная ячейка")+" "+String(index+1))
            .accessibilityIdentifier("launcher.empty:"+String(index))
            .onDrop(of:[UTType.text],isTargeted:nil){providers in dropFree(providers,to:index)}
    }
    private func dropFree(_ providers:[NSItemProvider],to index:Int)->Bool{
        guard let provider=providers.first else{return false}
        _=provider.loadObject(ofClass:NSString.self){value,_ in
            guard let id=value as? String else{return}
            Task{@MainActor in model.moveFreeItem(id,to:index)}
        };return true
    }
}
