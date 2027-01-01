import AppKit
import SwiftUI
import AtlasPaneCore

enum PreferenceSection:String,CaseIterable,Hashable,Identifiable {
    case general,switcher,filters,layouts,snapping,launcher,apps,launcherBehavior
    var id:String{rawValue}
    var title:String {
        switch self{
        case .general:return L("General","Основные")
        case .switcher:return L("Appearance & controls","Оформление и управление")
        case .filters:return L("Filters & exclusions","Фильтры и исключения")
        case .layouts:return L("Layouts & presets","Раскладки и шаблоны")
        case .snapping:return L("Snapping & shortcuts","Привязка и сочетания")
        case .launcher:return L("Appearance","Оформление")
        case .apps:return L("Apps & folders","Приложения и папки")
        case .launcherBehavior:return L("Behavior & layout data","Поведение и макет")
        }
    }
    var symbol:String {
        switch self{
        case .general:return "gearshape"
        case .switcher:return "rectangle.on.rectangle"
        case .filters:return "line.3.horizontal.decrease.circle"
        case .layouts:return "rectangle.split.2x2"
        case .snapping:return "command"
        case .launcher:return "square.grid.3x3"
        case .apps:return "folder"
        case .launcherBehavior:return "slider.horizontal.3"
        }
    }
}

struct PreferencesSurface:View {
    @ObservedObject var model:AtlasModel
    @State private var layoutName=""
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:9){
                Label("AtlasPane",systemImage:"rectangle.inset.filled.on.rectangle").font(.title2.weight(.semibold))
                    .padding(.leading,16).padding(.top,30).padding(.bottom,5)
                ScrollView {
                    VStack(alignment:.leading,spacing:6){
                        nav(.general)
                        heading(L("Window switcher","Переключатель окон"))
                        nav(.switcher);nav(.filters)
                        heading(L("Window management","Управление окнами"))
                        nav(.layouts);nav(.snapping)
                        heading(L("App launcher","Меню приложений"))
                        nav(.launcher);nav(.apps);nav(.launcherBehavior)
                    }.padding(.horizontal,10)
                }
                Spacer(minLength:0)
                Text(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "AtlasPane")
                    .font(.caption).foregroundStyle(.secondary).padding(14)
            }.frame(width:235).background(.thinMaterial)
            Divider()
            VStack(alignment:.leading,spacing:0){
                Text(model.preferenceSection.title).font(.title2.weight(.semibold)).padding(.horizontal,25).padding(.top,26).padding(.bottom,12)
                Form {
                    switch model.preferenceSection{
                    case .general:generalSection
                    case .switcher:switcherSection
                    case .filters:filtersSection
                    case .layouts:layoutSection
                    case .snapping:snapSection
                    case .launcher:launcherSection
                    case .apps:appSection
                    case .launcherBehavior:behaviorSection
                    }
                }.formStyle(.grouped).frame(maxWidth:.infinity,maxHeight:.infinity)
                if !model.message.isEmpty{
                    Text(model.message).font(.caption).foregroundStyle(.secondary).padding(10).frame(maxWidth:.infinity,alignment:.leading)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }.frame(minWidth:660,minHeight:450).background(.regularMaterial)
        .onAppear{loadSection()}
        .onChange(of:model.preferenceSection){_,_ in model.message="";loadSection()}
    }
    private func heading(_ title:String)->some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading,10).padding(.top,7)
    }
    private func nav(_ section:PreferenceSection)->some View{
        Button{model.preferenceSection=section}label:{
            Label(section.title,systemImage:section.symbol).font(.system(size:12,weight:model.preferenceSection==section ? .semibold:.regular))
                .frame(maxWidth:.infinity,alignment:.leading).padding(9)
                .foregroundStyle(model.preferenceSection==section ? Color.accentColor:Color.primary)
                .background(model.preferenceSection==section ? Color.accentColor.opacity(0.13):Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func loadSection(){
        if model.preferenceSection == .general{model.refreshLoginItem();model.refreshPermissions()}
        if model.preferenceSection == .layouts{model.loadWindows()}
        if model.preferenceSection == .apps{model.loadApps()}
    }
    @ViewBuilder private var generalSection:some View{
        Section(L("Permissions","Разрешения")){
            permissionRow(model.windowAccessTitle,detail:model.windowAccessDetail,kind:.accessibility,granted:model.trusted,request:model.requestAX,settings:model.openAXSettings)
            permissionRow(L("Window management","Управление окнами"),detail:L("Uses the same access; only authorized apps can be controlled.","Использует тот же доступ; управление только разрешёнными приложениями."),kind:.accessibility,granted:model.trusted,request:model.requestAX,settings:model.openAXSettings)
            permissionRow(L("Screen recording (optional)","Запись экрана (необязательно)"),detail:model.screenAccessDetail,kind:.screenCapture,granted:model.screenGranted,request:model.requestScreen,settings:model.openScreenSettings)
            Toggle(L("Show window thumbnails","Показывать миниатюры окон"),isOn:$model.captureEnabled)
            if model.switcherShortcut == .command || model.launcherF4 {
                permissionRow(L("Input Monitoring (optional)","Мониторинг ввода (необязательно)"),detail:L("Optional for Command-Tab and standard F4 interception.","Для необязательного перехвата ⌘Tab и обычной клавиши F4."),kind:.inputMonitoring,granted:model.inputGranted,request:model.requestInput,settings:model.openInputSettings)
            }
            Button(L("Refresh permissions","Проверить разрешения")){model.checkPermissions()}
        }
        Section(L("Launch","Запуск")){
            Toggle(L("Launch at login","Запускать при входе в систему"),isOn:Binding(get:{model.loginEnabled},set:{model.setLoginItem($0)}))
            if model.loginNeedsApproval{
                Text(L("Approve AtlasPane in Login Items.","Подтверди запуск AtlasPane в объектах входа.")).foregroundStyle(.secondary)
                Button(L("Open Login Items","Открыть объекты входа")){model.openLoginItemSettings()}
            }
        }
        Section(L("Keyboard","Клавиатура")){
            Toggle(L("Global shortcuts","Глобальные сочетания"),isOn:$model.keysEnabled)
            if model.shortcutConflicts>0{Text(L("Unavailable registrations: ","Недоступные сочетания: ")+"\(model.shortcutConflicts)").foregroundStyle(.orange)}
        }
        Section(L("About","О программе")){
            Text(L("One app. Three independent interfaces. All processing stays on your Mac.","Одно приложение. Три независимых интерфейса. Все данные обрабатываются на твоём Mac."))
                .foregroundStyle(.secondary)
        }
    }
    private func permissionRow(_ title:String,detail:String,kind:PrivacyPermission,granted:Bool,request:@escaping()->Void,settings:@escaping()->Void)->some View {
        let allGranted=kind == .accessibility ? model.windowAccessScope == .allApplications:granted
        let partial=kind == .accessibility && model.windowAccessScope == .selectedApplications
        let status=kind == .accessibility ? model.windowAccessStatus:(granted ? L("Granted","Разрешено"):L("Not confirmed","Не подтверждено"))
        return VStack(alignment:.leading,spacing:4){
            HStack(alignment:.top,spacing:10){
                Image(systemName:allGranted ? "checkmark.circle.fill":(partial ? "exclamationmark.circle":"lock.shield"))
                    .foregroundStyle(allGranted ? Color.green:(partial ? Color.orange:Color.secondary))
                    .frame(width:18).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:3){
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }.fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:6)
                Text(status)
                    .font(.caption).foregroundStyle(allGranted ? Color.green:(partial ? Color.orange:Color.secondary))
            }
            HStack{
                Spacer(minLength:0)
                if model.canRequest(kind){
                    Button(L("Request","Запросить"),action:request)
                        .accessibilityLabel(L("Request: ","Запросить: ")+title)
                }
                Button(kind == .accessibility && model.usesGranularAX ? L("Choose apps in Settings","Выбрать приложения в настройках"):L("Settings","Настройки"),action:settings)
                    .accessibilityLabel(L("Open settings: ","Открыть настройки: ")+title)
            }
        }
    }
    @ViewBuilder private var switcherSection:some View{
        Section(L("Appearance","Оформление")){
            Picker(L("Style","Стиль"),selection:$model.switcherStyle){
                ForEach(SwitcherStyle.allCases,id:\.self){style in Text(style.label).tag(style)}
            }.pickerStyle(.segmented)
            Stepper(L("Thumbnail size","Размер миниатюр")+": \(model.switcherThumbnailPercent)%",
                    value:Binding(get:{model.switcherThumbnailPercent},set:{model.setSwitcherThumbnailPercent($0)}),
                    in:SwitcherThumbnailSize.range,step:SwitcherThumbnailSize.step)
                .disabled(model.switcherStyle != .thumbnails)
            Text(L("Change the entire thumbnail grid here or with − / + in the switcher. The size is saved automatically; ⌘⇧− / ⌘⇧+ also work while it is open.","Размер всего блока меняется здесь или кнопками − / + в переключателе. Размер сохраняется автоматически; при открытом переключателе работают ⌘⇧− / ⌘⇧+."))
                .font(.caption).foregroundStyle(.secondary)
            Toggle(L("Capture thumbnails while the switcher is visible","Создавать миниатюры при открытом переключателе"),isOn:$model.captureEnabled)
            Text(L("Thumbnails require optional screen recording permission.","Для миниатюр требуется отдельное разрешение записи экрана.")).font(.caption).foregroundStyle(.secondary)
            if model.captureEnabled && !model.screenGranted {
                if model.canRequest(.screenCapture){Button(L("Request screen recording","Запросить запись экрана")){model.requestScreen()}}
                Button(L("Open screen recording settings","Открыть настройки записи экрана")){model.openScreenSettings()}
                Text(model.screenAccessDetail).font(.caption).foregroundStyle(.secondary)
            }
        }
        Section(L("Controls","Управление")){
            Picker(L("Switcher shortcut","Сочетание переключателя"),selection:$model.switcherShortcut){
                ForEach(SwitcherShortcut.allCases,id:\.self){mode in Text(mode.label).tag(mode)}
            }
            if model.switcherShortcut == .command {
                Text(L("Command-Tab replaces the macOS switcher only while AtlasPane is running and authorized. Protected input or system restrictions may keep the macOS switcher active.","⌘Tab заменяет переключатель macOS только при запущенном AtlasPane с разрешениями. При защищённом вводе или ограничениях системы может работать системный переключатель.")).font(.caption).foregroundStyle(.secondary)
                if !model.commandTabReady {
                    Label(model.usesGranularAX && model.windowAccessScope != .allApplications ? L("AtlasPane leaves Command-Tab to macOS while access is limited. Choose Option-Tab.","При ограниченном доступе AtlasPane оставляет ⌘Tab системе. Выбери ⌥Tab."):L("Command-Tab unavailable. Check permissions or choose another shortcut.","⌘Tab недоступен. Проверь разрешения или выбери другое сочетание."),systemImage:"exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                    Button(L("Open permissions","Открыть разрешения")){model.preferenceSection = .general}
                }
            }
            Toggle(L("Focus when modifier is released","Переключать при отпускании клавиши"),isOn:$model.holdToSwitch)
            Text(L("Turn off focus on release to keep the switcher open and search windows by name.","Отключи переключение при отпускании клавиши, чтобы оставить панель открытой и искать окна по названию.")).foregroundStyle(.secondary)
            Text(L("Arrow keys select windows; Return activates; Escape closes.","Стрелки выбирают окно, Return активирует, Escape закрывает.")).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var filtersSection:some View{
        Section(L("Filter windows","Фильтрация окон")){
            Toggle(L("List minimized windows","Показывать свёрнутые окна"),isOn:$model.showMinimized).onChange(of:model.showMinimized){_,_ in model.saveSettings()}
            Toggle(L("List hidden windows","Показывать скрытые окна"),isOn:$model.showHiddenWindows)
            Toggle(L("List full-screen windows","Показывать полноэкранные окна"),isOn:$model.showFullscreenWindows)
            Picker(L("Order","Сортировка"),selection:$model.switcherOrder){
                Text(L("Recent","Недавние")).tag(SwitcherOrder.recent)
                Text(L("By application","По приложениям")).tag(SwitcherOrder.application)
            }
        }
        Section(L("Excluded applications","Исключённые приложения")){
            TextField(L("App names or bundle identifiers, separated by commas","Названия или bundle ID через запятую"),text:$model.excluded).onChange(of:model.excluded){_,_ in model.saveSettings()}
            Text(L("Matching is by exact application name or bundle identifier.","Сопоставление по точному названию приложения или bundle ID.")).font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var layoutSection:some View{
        Section(L("Target window","Целевое окно")){
            HStack{
                Picker(L("Window","Окно"),selection:$model.selected){
                    Text(L("Focused window","Активное окно")).tag(UUID?.none)
                    ForEach(model.windows){w in Text(w.appName+" — "+w.title).tag(UUID?.some(w.id))}
                }
                Button{model.loadWindows()}label:{Image(systemName:"arrow.clockwise")}.disabled(model.loadingWindows)
            }
            if model.windowAccessScope != .allApplications{
                Text(model.trusted ? L("Only authorized apps are shown.","Показаны только разрешённые приложения."):model.windowAccessShortDetail)
                    .font(.caption).foregroundStyle(.secondary)
                if model.canRequest(.accessibility){Button(L("Request Accessibility","Запросить управление окнами")){model.requestAX()}}
                Button(model.usesGranularAX ? L("Choose apps in Settings","Выбрать приложения в настройках"):L("Open Accessibility settings","Открыть настройки управления окнами")){model.openAXSettings()}
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:4),spacing:8){
                ForEach(Placement.grid){p in
                    Button{model.move(p)}label:{
                        VStack(spacing:4){
                            LayoutGlyph(fraction:p.fraction!).frame(width:44,height:28)
                            Text(p.text).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                            Text(p.shortcutLabel ?? "—").font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth:.infinity,minHeight:76).padding(5).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain).disabled(!model.trusted).help(p.shortcutHint)
                }
            }
            Text(L("— means no shortcut is assigned. Configured shortcuts work when global shortcuts are enabled and available.",
                   "— означает, что сочетание не назначено. Указанные сочетания работают при включённых глобальных сочетаниях и успешной регистрации."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack{
                ForEach([Placement.previousDisplay,.nextDisplay,.restore]){p in
                    Button{model.move(p)}label:{VStack(spacing:2){Text(p.text);Text(p.shortcutHint).font(.caption2.monospaced()).foregroundStyle(.secondary)}}
                        .disabled(!model.trusted)
                }
            }
        }
        Section(L("Resize around the center","Размер относительно центра")){
            HStack{
                ForEach([Placement.shrink,.enlarge]){p in
                    Button{model.move(p)}label:{
                        HStack{
                            Image(systemName:p.menuSymbol)
                            VStack(alignment:.leading,spacing:2){Text(p.text);Text(p.shortcutHint).font(.caption2.monospaced()).foregroundStyle(.secondary)}
                        }
                    }.disabled(!model.trusted)
                    Spacer(minLength:0)
                }
            }
            Text(L("Keeps the window center and aspect ratio, within the usable display and app size limits.",
                   "Центр и пропорции окна сохраняются в пределах рабочей области экрана и ограничений приложения."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        Section(L("Custom size & position","Свой размер и позиция")){
            HStack{
                field("X",value:$model.customX);field("Y",value:$model.customY)
                field("W",value:$model.customW);field("H",value:$model.customH)
                Button(L("Apply","Применить")){model.moveCustom()}.disabled(!FractionFrame(x:model.customX,y:model.customY,width:model.customW,height:model.customH).valid || !model.trusted)
            }
            Text(L("Fractions of the usable display; Y begins at top.","Доли рабочей области экрана, Y отсчитывается сверху.")).foregroundStyle(.secondary).font(.caption)
        }
        Section(L("Saved layouts","Сохранённые раскладки")){
            HStack{TextField(L("Layout name","Имя раскладки"),text:$layoutName);Button(L("Save current","Сохранить текущую")){model.saveLayout(layoutName);layoutName=""}.disabled(layoutName.trimmingCharacters(in:.whitespaces).isEmpty || !model.trusted)}
            ForEach(model.layouts){layout in
                HStack{Text(layout.name);Text("\(layout.slots.count)").foregroundStyle(.secondary);Spacer()
                    Button(L("Apply","Применить")){model.apply(layout)}.disabled(!model.trusted)
                    Button{model.layouts.removeAll{$0.id==layout.id}}label:{Image(systemName:"trash")}.buttonStyle(.borderless)
                }
            }
            Text(L("Only unique, existing windows and displays are matched.","Сопоставляются только однозначные открытые окна и экраны.")).font(.caption).foregroundStyle(.secondary)
        }
    }
    private func field(_ label:String,value:Binding<Double>)->some View{
        HStack{Text(label).font(.caption.bold());TextField(label,value:value,format:.number.precision(.fractionLength(2))).frame(width:48)}
    }
    @ViewBuilder private var snapSection:some View{
        Section(L("Snap areas","Области привязки")){
            Toggle(L("Snap windows by dragging title bars","Привязка окон за заголовок"),isOn:$model.dragEnabled)
            if model.usesGranularAX && model.windowAccessScope != .allApplications{
                Text(L("AtlasPane does not monitor global drags while access is limited; window layouts still work for authorized apps.","При ограниченном доступе AtlasPane не отслеживает глобальное перетаскивание; раскладки работают для разрешённых приложений."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack{Text(L("Gap between windows","Отступы между окнами"));Slider(value:$model.gap,in:0...40,step:1);Text("\(Int(model.gap)) pt").monospacedDigit()}
        }
        Section(L("Quick commands","Быстрые команды")){
            Toggle(L("Global shortcuts","Глобальные сочетания"),isOn:$model.keysEnabled)
            if !model.keysEnabled {
                Text(L("Keyboard commands are disabled; the placement buttons and menu still work.",
                       "Клавиатурные команды выключены; кнопки раскладок и меню продолжают работать."))
                    .font(.caption).foregroundStyle(.secondary)
            }else if model.shortcutConflicts>0{
                Text(L("Some shortcut registrations are unavailable: ","Число недоступных сочетаний: ")+String(model.shortcutConflicts))
                    .font(.caption).foregroundStyle(.orange)
            }
            ForEach(Placement.allCases.filter{$0.shortcutLabel != nil}){p in
                shortcut(p.text,p.shortcutHint)
            }
            shortcut(L("Open layout settings","Настройки раскладок"),"⌃⌥L")
            Text(L("Other placement commands have no assigned global shortcut. Use the menu or layout buttons.",
                   "Для остальных раскладок сочетания не назначены. Используйте меню или кнопки раскладок."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func shortcut(_ label:String,_ keys:String)->some View{
        HStack{Text(label);Spacer();Text(keys).font(.system(.body,design:.monospaced)).foregroundStyle(.secondary)}
    }
    @ViewBuilder private var launcherSection:some View {
        Section(L("Display","Режим отображения")){
            Toggle(L("Full screen","Полноэкранный режим"),isOn:$model.launcherFullscreen)
            Picker(L("Screen area","Область экрана"),selection:$model.launcherDisplayArea){
                Text(L("Keep Dock area clear","Оставлять место для Dock")).tag(LauncherDisplayArea.workArea)
                Text(L("Include Dock area","Включать область Dock")).tag(LauncherDisplayArea.includeDockArea)
            }.disabled(!model.launcherFullscreen)
            Text(L("The launcher covers the selected screen’s menu bar while open. System Dock settings are unchanged.","Меню приложений закрывает строку меню выбранного экрана только на время открытия. Системные настройки Dock не меняются.")).font(.caption).foregroundStyle(.secondary)
            Picker(L("Sort by","Сортировать по"),selection:$model.launcherOrdering){
                Text(L("Custom","Пользовательский")).tag(LauncherOrdering.custom)
                Text(L("Alphabetical","По алфавиту")).tag(LauncherOrdering.alphabetical)
                Text(L("Most used","По использованию")).tag(LauncherOrdering.usage)
            }
            Text(L("Dragging activates Custom automatically. Usage counts only successful opens from AtlasPane and stays on this Mac.","Перетаскивание автоматически включает пользовательский порядок. Учитываются успешные запуски из AtlasPane, только на этом Mac.")).font(.caption).foregroundStyle(.secondary)
            Picker(L("Folders","Папки"),selection:$model.launcherFolderPlacement){
                Text(L("Mixed with apps","Вместе с приложениями")).tag(LauncherFolderPlacement.mixed)
                Text(L("Folders first","Сначала папки")).tag(LauncherFolderPlacement.foldersFirst)
            }
            Toggle(L("Free placement","Свободное размещение"),isOn:$model.launcherFreePlacement)
                .disabled(model.launcherOrdering != .custom || model.launcherFolderPlacement == .foldersFirst)
            Text(L("Drop an app in the center of another icon to create or join a folder; drop at an edge to reorder. Free cells are available in mixed custom mode.","Перетащите приложение в центр значка, чтобы создать папку или добавить в неё. Перетащите к краю, чтобы изменить порядок. Свободные ячейки доступны в смешанном пользовательском режиме.")).font(.caption).foregroundStyle(.secondary)
            Toggle(L("Paged instead of scrolling","Постраничный просмотр вместо прокрутки"),isOn:$model.launcherPaged)
            Stepper(L("Columns","Столбцы")+": \(model.columns)",value:$model.columns,in:4...10)
            Stepper(L("Rows","Строки")+": \(model.launcherRows)",value:$model.launcherRows,in:3...8)
            HStack{Text(L("Grid width","Ширина сетки"));Slider(value:$model.launcherGridWidth,in:55...100,step:5);Text("\(Int(model.launcherGridWidth))%").monospacedDigit()}
            Toggle(L("Hide app names","Скрыть названия"),isOn:$model.launcherHideNames)
        }
        Section(L("Background","Фон")){
            Picker(L("Type","Тип"),selection:$model.launcherBackdrop){ForEach(LauncherBackdrop.allCases,id:\.self){v in Text(v.label).tag(v)}}.pickerStyle(.segmented)
            if model.launcherBackdrop == .wallpaper{Slider(value:$model.launcherBlur,in:0...24){Text(L("Wallpaper blur","Размытие обоев"))}}
            Text(L("Falls back to system material if the wallpaper is unavailable.","Если обои недоступны, используется системный материал.")).font(.caption).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var appSection:some View{
        Section(L("Application sources","Источники приложений")){
            Label(L("Applications (system and user)","Программы (системные и пользовательские)"),systemImage:"folder.fill")
            ForEach(model.launcherSources,id:\.self){path in
                HStack{Label(path,systemImage:"folder").lineLimit(1);Spacer();Button{model.removeLauncherSource(path)}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)}
            }
            Button{model.addLauncherSource()}label:{Label(L("Add folder…","Добавить папку…"),systemImage:"plus")}
                .disabled(model.launcherSources.count>=16)
        }
        Section(L("Hidden apps","Скрытые приложения")){
            Toggle(L("Include hidden apps in search","Показывать скрытые приложения в поиске"),isOn:$model.launcherSearchHidden)
            ForEach(model.apps.filter{model.organizer.hidden.contains($0.id)}){app in
                HStack{
                    Image(nsImage:model.icons.icon(path:model.fixture ? nil:app.path,fixtureSymbol:"app.fill")).resizable().scaledToFit().frame(width:24,height:24)
                    Text(model.organizer.name(app));Spacer()
                    Button(L("Show again","Показать снова")){model.hideApp(app)}
                }
            }
        }
    }
    @ViewBuilder private var behaviorSection:some View{
        Section(L("Launch and behavior","Запуск и поведение")){
            shortcut(L("Open launcher","Открыть меню приложений"),"⌃⌥Space")
            Toggle(L("Register F4 as a launcher shortcut","Использовать F4 для запуска меню"),isOn:$model.launcherF4)
            if model.launcherF4 {
                if !model.keysEnabled {
                    Label(L("Global shortcuts are disabled.","Глобальные сочетания выключены."),systemImage:"exclamationmark.circle").foregroundStyle(.orange).font(.caption)
                }else if model.launcherF4Ready{
                    Label(model.launcherF4UsesTap ? L("Standard F4 interception is active.","Перехват обычной клавиши F4 активен."):L("Standard F4 is registered.","Обычная клавиша F4 зарегистрирована."),systemImage:"checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                }else{
                    Label(L("F4 is unavailable; use ⌃⌥Space or check General → Permissions.","F4 недоступна: используйте ⌃⌥Пробел или проверьте «Основные → Разрешения»."),systemImage:"exclamationmark.circle").foregroundStyle(.orange).font(.caption)
                }
                Text(L("On a keyboard with media functions, press Fn+F4 (or use standard function-key mode). The Spotlight/media action is not a standard F4 event.","На клавиатуре с системными функциями нажимайте Fn+F4 (или используйте режим стандартных функциональных клавиш). Действие Spotlight не является обычной клавишей F4.")).font(.caption).foregroundStyle(.secondary)
            }
            Toggle(L("Open on screen with cursor","Показывать на экране с курсором"),isOn:$model.launcherOnCursorScreen)
            Picker(L("Return to first page","Вернуться на главную страницу"),selection:$model.launcherResumePolicy){
                Text(L("Always","Всегда")).tag(LauncherResumePolicy.alwaysFirst)
                Text(L("After 5 minutes","Через 5 минут")).tag(LauncherResumePolicy.afterFiveMinutes)
                Text(L("Never","Никогда")).tag(LauncherResumePolicy.remember)
            }
            Toggle(L("Close when blank area is clicked","Закрывать при нажатии на пустую область"),isOn:$model.launcherDismissBlank)
        }
        Section(L("Layout data","Данные макета")){
            HStack{Button(L("Import…","Импорт…")){model.importOrganizer()};Button(L("Export…","Экспорт…")){model.exportOrganizer()}}
            Button(L("Restore previous layout","Восстановить предыдущий макет")){model.restoreOrganizerBackup()}
            Text(L("AtlasPane JSON only. Import backs up the previous layout.","Только JSON AtlasPane. При импорте сохраняется предыдущий макет.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}
