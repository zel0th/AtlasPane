import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AtlasPaneCore

private struct SearchBox:View {
    @Binding var text:String
    var placeholder:String
    var body:some View {
        HStack(spacing:8){
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(placeholder,text:$text).textFieldStyle(.plain)
            if !text.isEmpty{Button{ text="" }label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain).accessibilityLabel(L("Clear search","Очистить поиск"))}
        }.padding(10).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
    }
}

struct Dashboard:View {
    @ObservedObject var model:AtlasModel
    @State private var editApp:AppEntry?
    @State private var editFolder=false
    @State private var editText=""
    @State private var layoutName=""
    @State private var confirmClose:WindowEntry?
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            header
            Divider()
            Group {
                switch model.page{
                case .windows:windowPage
                case .layout:layoutPage
                case .launcher:launcherPage
                case .settings:settingsPage
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            Divider()
            footer
        }
        .frame(minWidth:660,minHeight:450)
        .background(.regularMaterial)
        .onChange(of:model.page){_,_ in model.pageChanged()}
        .onChange(of:model.query){_,_ in if !model.filtered.contains(where:{$0.id==model.selected}){model.selected=model.filtered.first?.id}}
        .sheet(item:$editApp){app in
            VStack(alignment:.leading,spacing:14){
                Text(editFolder ? L("Assign folder","Назначить папку"):L("Display name","Имя приложения")).font(.headline)
                TextField(editFolder ? L("Folder (empty to remove)","Папка (пусто — удалить)"):L("Name (empty to reset)","Имя (пусто — сброс)"),text:$editText)
                HStack{Spacer();Button(L("Cancel","Отмена")){editApp=nil}.keyboardShortcut(.cancelAction)
                    Button(L("Save","Сохранить")){if editFolder{model.assign(app,folder:editText)}else{model.alias(app,name:editText)};editApp=nil}.keyboardShortcut(.defaultAction)}
            }.padding(24).frame(width:370)
        }
        .alert(L("Close the selected window?","Закрыть выбранное окно?"),isPresented:Binding(get:{confirmClose != nil},set:{if !$0{confirmClose=nil}})){
            Button(L("Cancel","Отмена"),role:.cancel){confirmClose=nil}
            Button(L("Close window","Закрыть окно"),role:.destructive){if let w=confirmClose{_=model.engine.close(w);model.loadWindows()};confirmClose=nil}
        } message:{Text(L("The application may ask you to save changes.","Приложение может запросить сохранение изменений."))}
    }
    private var header:some View {
        HStack(spacing:16){
            HStack(spacing:8){
                ZStack{
                    RoundedRectangle(cornerRadius:12).fill(Color.accentColor.gradient).frame(width:38,height:38)
                    Image(systemName:"rectangle.inset.filled.on.rectangle").font(.system(size:19,weight:.medium)).foregroundStyle(.white)
                }
                VStack(alignment:.leading,spacing:2){Text("AtlasPane").font(.system(.title3,design:.rounded,weight:.semibold));Text(L("Your workspace","Рабочее пространство")).font(.caption).foregroundStyle(.secondary)}
            }
            Spacer()
            HStack(spacing:5){
                ForEach(Page.allCases){p in
                    Button{if let navigate=model.navigate {navigate(p)} else {model.page=p}}label:{
                        Label(p.name,systemImage:p.icon).font(.system(size:13,weight:.medium))
                            .padding(.horizontal,11).padding(.vertical,9)
                            .background(model.page==p ? Color.accentColor.opacity(0.16):Color.clear,in:RoundedRectangle(cornerRadius:10))
                            .foregroundStyle(model.page==p ? Color.accentColor:Color.primary)
                    }.buttonStyle(.plain)
                }
            }
            Button{model.dismiss?()}label:{Image(systemName:"xmark.circle.fill").font(.title3).foregroundStyle(.secondary)}
                .buttonStyle(.plain).accessibilityLabel(L("Dismiss","Закрыть панель"))
        }.padding(.horizontal,22).padding(.vertical,16)
    }
    private var footer:some View {
        HStack{
            Text(model.message.isEmpty ? L("Everything stays on this Mac","Все данные остаются на этом Mac"):model.message)
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            if model.windowAccessScope != .allApplications{Label(model.windowAccessStatus,systemImage:"lock.shield").foregroundStyle(.orange).font(.caption)}
            if model.page == .windows {Text(L("← →   Enter   Esc","← →   Enter   Esc")).font(.caption.monospaced()).foregroundStyle(.secondary)}
        }.padding(.horizontal,22).padding(.vertical,10)
    }
    private var accessibilityNotice:some View {
        VStack(alignment:.leading,spacing:10){
            Label(L("Allow window management","Разрешите управление окнами"),systemImage:"lock.shield").font(.headline)
            Text(model.windowAccessShortDetail+" "+L("The app launcher works without this permission.","Меню приложений работает без этого разрешения."))
                .foregroundStyle(.secondary)
            HStack{
                if model.canRequest(.accessibility){Button(L("Request access","Запросить доступ")){model.requestAX()}.buttonStyle(.borderedProminent)}
                Button(model.usesGranularAX ? L("Choose apps","Выбрать приложения"):L("Settings","Настройки")){model.openAXSettings()}.buttonStyle(.bordered)
                Button(L("Check access","Проверить доступ")){model.checkPermissions()}.buttonStyle(.bordered)
            }
        }.frame(maxWidth:440,alignment:.leading).padding(24).background(.thinMaterial,in:RoundedRectangle(cornerRadius:18))
    }
    private var windowPage:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                SearchBox(text:$model.query,placeholder:L("Find a window or application","Название окна или приложения")).frame(maxWidth:400)
                Spacer()
                Toggle(L("Compact","Компактно"),isOn:$model.compact).toggleStyle(.switch).onChange(of:model.compact){_,_ in model.saveSettings()}
                Button{model.loadWindows()}label:{Image(systemName:"arrow.clockwise")}.help(L("Refresh windows","Обновить окна")).disabled(model.loadingWindows)
            }
            if !model.trusted{Spacer();accessibilityNotice.frame(maxWidth:.infinity);Spacer()}
            else if model.filtered.isEmpty{
                Spacer()
                VStack(spacing:9){
                    if model.loadingWindows{ProgressView().controlSize(.small)}else{Image(systemName:"rectangle.on.rectangle.slash").font(.system(size:30)).foregroundStyle(.secondary)}
                    Text(model.loadingWindows ? L("Discovering windows…","Поиск окон…"):L("No matching windows","Нет подходящих окон")).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity)
                Spacer()
            }else{
                HStack{
                    Text(L("Open windows","Открытые окна")).font(.headline)
                    Text("\(model.filtered.count)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if model.captureEnabled && !model.screenGranted{
                        if model.canRequest(.screenCapture){Button(L("Allow thumbnails","Разрешить миниатюры")){model.requestScreen()}}
                        Button(L("Settings","Настройки")){model.openScreenSettings()}
                    }
                }
                ScrollViewReader{proxy in
                    ScrollView{
                        if model.compact{
                            LazyVStack(spacing:6){ForEach(model.filtered){w in windowRow(w)}}
                        }else{
                            // Fixed upper bound on column count; thumbnails are requested
                            // independently and only a small visible-window subset is retained.
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:190,maximum:300),spacing:12)],spacing:12){
                                ForEach(model.filtered){w in windowCard(w)}
                            }
                        }
                    }.onChange(of:model.selected){_,id in if let id{proxy.scrollTo(id,anchor:.center)}}
                }
            }
        }.padding(22)
    }
    private func windowIcon(_ w:WindowEntry)->some View{
        Image(nsImage:model.icons.icon(path:w.app?.bundleURL?.path,fixtureSymbol:w.appName=="Terminal" ? "terminal.fill":"app.fill"))
            .resizable().aspectRatio(contentMode:.fit).frame(width:26,height:26)
    }
    private func windowCard(_ w:WindowEntry)->some View {
        Button{model.selected=w.id;model.focus(w)}label:{
            VStack(alignment:.leading,spacing:8){
                ZStack{
                    RoundedRectangle(cornerRadius:10).fill(.quaternary)
                    if let thumb=model.thumbnails[w.id]{
                        Image(nsImage:thumb).resizable().scaledToFit().padding(5)
                    }else{
                        Image(nsImage:model.icons.icon(path:w.app?.bundleURL?.path,fixtureSymbol:"macwindow")).resizable().aspectRatio(contentMode:.fit).frame(width:46,height:46).foregroundStyle(.secondary)
                    }
                    VStack{HStack{Spacer();if w.minimized{badge("minus.circle")}else if w.hidden{badge("eye.slash")}else if w.fullscreen{badge("arrow.up.left.and.arrow.down.right")}};Spacer()}.padding(7)
                }.frame(height:108)
                HStack(spacing:8){
                    windowIcon(w)
                    VStack(alignment:.leading,spacing:2){
                        Text(w.title.isEmpty ? w.appName:w.title).font(.system(size:12,weight:.medium)).lineLimit(1)
                        Text(w.appName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    };Spacer(minLength:0)
                }
            }.padding(9).contentShape(Rectangle())
                .background(model.selected==w.id ? Color.accentColor.opacity(0.14):Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(model.selected==w.id ? Color.accentColor:Color.primary.opacity(0.07),lineWidth:model.selected==w.id ? 2:1))
        }.buttonStyle(.plain).id(w.id).contextMenu{windowActions(w)}
    }
    private func badge(_ icon:String)->some View{
        Image(systemName:icon).padding(6).background(.regularMaterial,in:Circle()).foregroundStyle(.secondary)
    }
    private func windowRow(_ w:WindowEntry)->some View{
        Button{model.selected=w.id;model.focus(w)}label:{
            HStack{windowIcon(w);VStack(alignment:.leading){Text(w.title.isEmpty ? w.appName:w.title).lineLimit(1);Text(w.appName).font(.caption).foregroundStyle(.secondary)};Spacer()
                if w.minimized{Image(systemName:"minus.circle").foregroundStyle(.secondary)}
                if w.hidden{Image(systemName:"eye.slash").foregroundStyle(.secondary)}
            }.padding(10).contentShape(Rectangle()).background(model.selected==w.id ? Color.accentColor.opacity(0.14):Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).id(w.id).contextMenu{windowActions(w)}
    }
    @ViewBuilder private func windowActions(_ w:WindowEntry)->some View{
        Button(L("Focus","Активировать")){model.focus(w)}
        Button(w.minimized ? L("Restore","Восстановить"):L("Minimize","Свернуть")){_=model.engine.minimize(w);model.loadWindows()}
        Button(L("Full screen","Полный экран")){_=model.engine.fullscreen(w);model.loadWindows()}
        Button(L("Hide app","Скрыть приложение")){model.engine.hide(w);model.loadWindows()}
        Menu(L("Arrange","Разместить")){ForEach(Placement.allCases){p in Button(p.text){model.selected=w.id;model.move(p)}}}
        Divider();Button(L("Close window…","Закрыть окно…"),role:.destructive){confirmClose=w}
    }
    private var layoutPage:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                if !model.trusted{accessibilityNotice}
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text(L("Window placement","Размещение окон")).font(.title2.weight(.semibold))
                        Text(L("Choose a target and arrange it on its display.","Выберите окно и разместите его на экране.")).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker(L("Window","Окно"),selection:$model.selected){
                        Text(L("Focused window","Активное окно")).tag(UUID?.none)
                        ForEach(model.windows){w in Text(w.appName+" — "+w.title).tag(UUID?.some(w.id))}
                    }.frame(maxWidth:290)
                    Button{model.loadWindows()}label:{Image(systemName:"arrow.clockwise")}
                }
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:5),spacing:8){
                    ForEach(Placement.grid){p in
                        Button{model.move(p)}label:{
                            VStack(spacing:6){LayoutGlyph(fraction:p.fraction!).frame(width:56,height:34);Text(p.text).font(.caption).lineLimit(2).multilineTextAlignment(.center)}
                            .frame(maxWidth:.infinity,minHeight:70).padding(5).background(.quaternary,in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain).disabled(!model.trusted)
                    }
                }
                HStack{
                    ForEach([Placement.previousDisplay,.nextDisplay,.restore]){p in Button(p.text){model.move(p)}}
                    Spacer()
                    Text(L("Gap","Отступ"));Slider(value:$model.gap,in:0...40,step:2).frame(width:116);Text("\(Int(model.gap)) pt").font(.caption.monospacedDigit())
                }
                GroupBox(L("Custom size and position","Свой размер и позиция")){
                    HStack{
                        numberField("X",value:$model.customX);numberField("Y",value:$model.customY)
                        numberField("W",value:$model.customW);numberField("H",value:$model.customH)
                        Button(L("Apply","Применить")){model.moveCustom()}.disabled(!FractionFrame(x:model.customX,y:model.customY,width:model.customW,height:model.customH).valid || !model.trusted)
                    }.padding(5)
                    Text(L("Fractions of the usable display, from 0 to 1; Y starts at top.","Доли рабочей области экрана от 0 до 1; Y отсчитывается сверху.")).font(.caption).foregroundStyle(.secondary)
                }
                GroupBox(L("Saved workspaces","Сохранённые раскладки")){
                    VStack(alignment:.leading,spacing:8){
                        HStack{TextField(L("Layout name","Имя раскладки"),text:$layoutName);Button(L("Save current","Сохранить текущую")){model.saveLayout(layoutName);layoutName=""}.disabled(layoutName.trimmingCharacters(in:.whitespaces).isEmpty || !model.trusted)}
                        ForEach(model.layouts){layout in
                            HStack{Text(layout.name);Text("\(layout.slots.count)").foregroundStyle(.secondary).font(.caption);Spacer()
                                Button(L("Apply","Применить")){model.apply(layout)}.disabled(!model.trusted)
                                Button{model.layouts.removeAll{$0.id==layout.id}}label:{Image(systemName:"trash")}.buttonStyle(.borderless).help(L("Remove saved preset","Удалить сохранённую раскладку"))
                            }
                        }
                        Text(L("Matches unique existing windows by app and title; skips ambiguous or missing windows and displays.","Сопоставляет уникальные открытые окна по приложению и заголовку; пропускает неоднозначные и отсутствующие окна и экраны.")).font(.caption).foregroundStyle(.secondary)
                    }.padding(5)
                }
            }.padding(22)
        }
    }
    private func numberField(_ label:String,value:Binding<Double>)->some View{
        HStack{Text(label).font(.caption.bold());TextField(label,value:value,format:.number.precision(.fractionLength(2))).frame(width:54)}
    }
    private var launcherPage:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                SearchBox(text:$model.query,placeholder:L("Find installed apps","Найти приложения")).frame(maxWidth:400)
                Spacer()
                Button{model.loadApps(force:true)}label:{Image(systemName:"arrow.clockwise")}.disabled(model.loadingApps)
                Button(model.showHidden ? L("Back to applications","К списку приложений"):L("Show hidden","Показать скрытые")){model.setHiddenLauncher(!model.showHidden)}
            }
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:8){
                    folderChip(nil,label:L("All apps","Все приложения"))
                    ForEach(model.folderNames,id:\.self){folder in folderChip(folder,label:folder)}
                }
            }
            if model.loadingApps && model.apps.isEmpty{Spacer();ProgressView().frame(maxWidth:.infinity);Spacer()}
            else if model.appEntries.isEmpty{Spacer();Text(L("No matching apps","Нет подходящих приложений")).foregroundStyle(.secondary).frame(maxWidth:.infinity);Spacer()}
            else{
                ScrollView{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:model.columns),spacing:14){
                        ForEach(model.appEntries){app in appTile(app)}
                    }.padding(.vertical,5)
                }
            }
            HStack{
                Text("\(model.appEntries.count) "+L("apps","приложений")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Stepper(L("Columns","Столбцы")+": \(model.columns)",value:$model.columns,in:4...10).font(.caption).fixedSize()
            }
        }.padding(22)
    }
    private func folderChip(_ folder:String?,label:String)->some View{
        Button{model.selectedFolder=folder}label:{Label(label,systemImage:folder==nil ? "square.grid.2x2":"folder").font(.system(size:12,weight:.medium)).padding(.horizontal,11).padding(.vertical,7)
            .background(model.selectedFolder==folder ? Color.accentColor.opacity(0.16):Color.primary.opacity(0.045),in:Capsule())}.buttonStyle(.plain)
            .onDrop(of:[UTType.text],isTargeted:nil){providers in
                guard let folder,let p=providers.first else{return false}
                _=p.loadObject(ofClass:NSString.self){value,_ in
                    guard let id=value as? String else{return}
                    Task{@MainActor in if let a=model.apps.first(where:{$0.id==id}){model.assign(a,folder:folder)}}
                };return true
            }
    }
    private func appTile(_ app:AppEntry)->some View{
        let symbol: String = {
            if app.bundleID.contains("Terminal"){return "terminal.fill"}
            if app.bundleID.contains("Safari"){return "safari"}
            if app.bundleID.contains("Notes"){return "note.text"}
            if app.bundleID.contains("Calendar") || app.bundleID.contains("iCal"){return "calendar"}
            if app.bundleID.contains("mail"){return "envelope.fill"}
            if app.bundleID.contains("Photos"){return "photo"}
            return "app.fill"
        }()
        return Button{model.open(app)}label:{
            VStack(spacing:7){
                ZStack(alignment:.topTrailing){
                    Image(nsImage:model.icons.icon(path:model.fixture ? nil:app.path,fixtureSymbol:symbol)).resizable().aspectRatio(contentMode:.fit).frame(width:56,height:56)
                    if model.organizer.favorites.contains(app.id){Image(systemName:"star.circle.fill").foregroundStyle(.yellow).background(.regularMaterial,in:Circle())}
                }
                Text(model.organizer.name(app)).font(.system(size:12,weight:.medium)).lineLimit(2).multilineTextAlignment(.center).frame(maxWidth:.infinity,minHeight:30,alignment:.top)
            }.padding(7).frame(maxWidth:.infinity).opacity(model.organizer.hidden.contains(app.id) ? 0.45:1)
        }.buttonStyle(.plain).contextMenu{
            Button(L("Open","Открыть")){model.open(app)}
            Button(model.organizer.favorites.contains(app.id) ? L("Remove favorite","Убрать из избранного"):L("Favorite","В избранное")){model.favorite(app)}
            Button(L("Assign folder…","Назначить папку…")){editFolder=true;editText=model.organizer.folders[app.id] ?? "";editApp=app}
            Button(L("Rename…","Переименовать…")){editFolder=false;editText=model.organizer.aliases[app.id] ?? "";editApp=app}
            Button(model.organizer.hidden.contains(app.id) ? L("Show again","Показать снова"):L("Hide from launcher","Скрыть в лаунчере")){model.hideApp(app)}
            if !model.fixture{Button(L("Reveal in Finder","Показать в Finder")){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:app.path)])}}
        }.onDrag{NSItemProvider(object:app.id as NSString)}
            .onDrop(of:[UTType.text],isTargeted:nil){providers in
                guard let p=providers.first else{return false}
                _=p.loadObject(ofClass:NSString.self){value,_ in
                    guard let id=value as? String else{return}
                    Task{@MainActor in model.moveApp(id,before:app.id)}
                };return true
            }
    }
    private var settingsPage:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                Text(L("Preferences","Настройки")).font(.title2.weight(.semibold))
                GroupBox(L("Permissions","Разрешения")){
                    VStack(alignment:.leading,spacing:9){
                        HStack{
                            Label(model.windowAccessTitle+" — "+model.windowAccessStatus,systemImage:model.windowAccessScope == .allApplications ? "checkmark.seal.fill":"lock.shield").foregroundStyle(model.windowAccessScope == .allApplications ? Color.green:(model.windowAccessScope == .selectedApplications ? Color.orange:Color.primary))
                            Spacer()
                            if model.canRequest(.accessibility){Button(L("Request","Запросить")){model.requestAX()}}
                            Button(L("Settings","Настройки")){model.openAXSettings()}
                        }
                        Toggle(L("Capture window thumbnails only while panel is visible","Миниатюры только при открытой панели"),isOn:$model.captureEnabled)
                        HStack{
                            Label(L("Screen Recording — optional","Запись экрана — необязательно"),systemImage:model.screenGranted ? "checkmark.seal.fill":"lock.shield").foregroundStyle(model.screenGranted ? Color.green:Color.primary)
                            Spacer()
                            if model.canRequest(.screenCapture){Button(L("Request","Запросить")){model.requestScreen()}}
                            Button(L("Settings","Настройки")){model.openScreenSettings()}
                        }
                        Button(L("Refresh permissions","Проверить разрешения")){model.checkPermissions()}
                    }.padding(6)
                }
                GroupBox(L("Keyboard and snapping","Клавиатура и привязка")){
                    VStack(alignment:.leading,spacing:8){
                        Toggle(L("Enable global shortcuts","Включить глобальные сочетания"),isOn:$model.keysEnabled)
                        Picker(L("Switcher shortcut","Сочетание переключателя"),selection:$model.switcherShortcut){ForEach(SwitcherShortcut.allCases,id:\.self){mode in Text(mode.label).tag(mode)}}
                        Toggle(L("Switch on modifier release","Переключать при отпускании клавиши"),isOn:$model.holdToSwitch)
                        Toggle(L("Drag titlebar near display edges to snap (experimental)","Привязка за заголовок у края экрана (экспериментально)"),isOn:$model.dragEnabled)
                        if model.shortcutConflicts>0{Text(L("Unavailable shortcut registrations: ","Недоступных сочетаний: ")+"\(model.shortcutConflicts)").foregroundStyle(.orange).font(.caption)}
                        Text("⌃⌥Space — "+L("Apps","Приложения")+"   ⌃⌥L — "+L("Arrange","Раскладка")+"\n⌃⌥← → ↑ ↓ — "+L("Halves","Половины")+"   ⌃⌥Return — "+L("Maximize","Развернуть")+"\n⌃⌥Delete — "+L("Restore","Восстановить")+"   ⌘⌃⌥← → — "+L("Displays","Экраны")).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }.padding(6)
                }
                GroupBox(L("Window switcher","Переключатель окон")){
                    VStack(alignment:.leading,spacing:9){
                        Picker(L("Style","Оформление"),selection:$model.switcherStyle){
                            ForEach(SwitcherStyle.allCases,id:\.self){style in Text(style.label).tag(style)}
                        }.pickerStyle(.segmented)
                    }.padding(6)
                }
                GroupBox(L("App launcher","Меню приложений")){
                    VStack(alignment:.leading,spacing:9){
                        Toggle(L("Full screen","Полноэкранный режим"),isOn:$model.launcherFullscreen)
                        Toggle(L("Page by page instead of scrolling","Постраничный просмотр вместо прокрутки"),isOn:$model.launcherPaged)
                        Stepper(L("Columns","Столбцы")+": \(model.columns)",value:$model.columns,in:4...10)
                        Stepper(L("Rows","Строки")+": \(model.launcherRows)",value:$model.launcherRows,in:3...8)
                        Toggle(L("Hide app names","Скрыть названия приложений"),isOn:$model.launcherHideNames)
                        Toggle(L("Find hidden apps in search","Показывать скрытые приложения в поиске"),isOn:$model.launcherSearchHidden)
                        Toggle(L("Close when blank area is clicked","Закрывать при нажатии на пустую область"),isOn:$model.launcherDismissBlank)
                    }.padding(6)
                }
                GroupBox(L("Switcher filters","Фильтры переключателя")){
                    VStack(alignment:.leading,spacing:8){
                        Toggle(L("List minimized and hidden windows","Показывать свёрнутые и скрытые окна"),isOn:$model.showMinimized).onChange(of:model.showMinimized){_,_ in model.saveSettings()}
                        ForEach(model.windowExclusions){rule in
                            let app=rule.resolve(in:model.apps)
                            HStack{
                                Image(nsImage:model.icons.icon(path:model.fixture ? nil:app?.path,fixtureSymbol:"app.fill",pixelSize:64))
                                    .resizable().scaledToFit().frame(width:24,height:24).accessibilityHidden(true)
                                Text(app?.name ?? rule.token);Spacer()
                                Button{model.removeWindowExclusion(rule)}label:{Image(systemName:"minus.circle.fill")}
                                    .buttonStyle(.borderless).accessibilityLabel(L("Remove exclusion","Удалить исключение"))
                            }
                        }
                        Button(action:model.chooseWindowExclusions){
                            Label(L("Add application…","Добавить приложение…"),systemImage:"plus.circle")
                        }
                    }.padding(6)
                }
            }.padding(22)
        }
    }
}
struct LayoutGlyph:View {
    let fraction:FractionFrame
    var body:some View{
        GeometryReader{g in
            ZStack(alignment:.topLeading){
                RoundedRectangle(cornerRadius:5).strokeBorder(.secondary.opacity(0.65))
                RoundedRectangle(cornerRadius:3).fill(Color.accentColor.opacity(0.68))
                    .frame(width:max(1,g.size.width*fraction.width-4),height:max(1,g.size.height*fraction.height-4))
                    .offset(x:g.size.width*fraction.x+2,y:g.size.height*fraction.y+2)
            }
        }.accessibilityHidden(true)
    }
}
