import AppKit
import CoreImage
import CoreGraphics
import ImageIO
import ServiceManagement
import UniformTypeIdentifiers
import SwiftUI
import AtlasPaneCore

enum Page:String,CaseIterable,Identifiable {case windows,layout,launcher,settings;var id:String{rawValue}}
func L(_ en:String,_ ru:String)->String { Locale.preferredLanguages.first?.hasPrefix("ru")==true ? ru:en }
extension Page {
    var name:String {switch self {case .windows:return L("Windows","Окна");case .layout:return L("Arrange","Раскладка");case .launcher:return L("Apps","Приложения");case .settings:return L("Settings","Настройки")}}
    var icon:String {switch self{case .windows:return "rectangle.on.rectangle";case .layout:return "rectangle.split.2x2";case .launcher:return "square.grid.3x3";case .settings:return "gearshape"}}
}
extension Placement {
    var text:String {
        switch self{
        case .left:return L("Left half","Левая половина")
        case .right:return L("Right half","Правая половина")
        case .top:return L("Top half","Верхняя половина")
        case .bottom:return L("Bottom half","Нижняя половина")
        case .upperLeft:return L("Top left","Верхний левый")
        case .upperRight:return L("Top right","Верхний правый")
        case .lowerLeft:return L("Bottom left","Нижний левый")
        case .lowerRight:return L("Bottom right","Нижний правый")
        case .leftThird:return L("Left third","Левая треть")
        case .middleThird:return L("Middle third","Средняя треть")
        case .rightThird:return L("Right third","Правая треть")
        case .leftTwoThirds:return L("Left two thirds","Левые две трети")
        case .rightTwoThirds:return L("Right two thirds","Правые две трети")
        case .center:return L("Center","По центру")
        case .maximize:return L("Maximize","Развернуть")
        case .nextDisplay:return L("Next display","Следующий экран")
        case .previousDisplay:return L("Previous display","Предыдущий экран")
        case .restore:return L("Restore size","Восстановить размер")
        case .shrink:return L("Shrink around center","Уменьшить к центру")
        case .enlarge:return L("Enlarge around center","Увеличить от центра")
        }
    }
}

@MainActor final class AtlasModel:ObservableObject {
    let fixture:Bool
    private let store:UserDefaults
    let engine:WindowEngine
    let capture=ThumbnailCapture(), icons=IconCache()
    lazy var drag=DragSnap(engine:engine)
    @Published var preferenceSection:PreferenceSection = .general
    @Published var page:Page = .windows
    @Published var windows:[WindowEntry]=[]
    @Published var selected:UUID?
    @Published var thumbnails:[UUID:NSImage]=[:]
    @Published private(set) var staleThumbnailIDs:Set<UUID>=[]
    @Published private(set) var thumbnailOutcome:ThumbnailOutcome?
    private var launcherProjection=LauncherProjectionCache()
    private var freeGridCache:(padding:Int,showHidden:Bool,cells:[LauncherGridCell])?
    @Published var apps:[AppEntry]=[]{didSet{launcherProjection.invalidate();freeGridCache=nil}}
    @Published var organizer=Organizer(){didSet{launcherProjection.invalidate();freeGridCache=nil;persist(organizer,key:"organizer")}}
    @Published var layouts:[SavedLayout]=[]{didSet{persist(layouts,key:"layouts")}}
    @Published private(set) var windowPresets:[WindowLayoutPreset]=[]{didSet{persist(windowPresets,key:"windowPresets")}}
    @Published private(set) var layoutFavorites=LayoutFavoriteBook(){didSet{persist(layoutFavorites,key:"layoutFavorites")}}
    @Published private(set) var applyingSavedLayout=false
    var layoutFavoriteTargets:Set<LayoutFavorite>{
        Set(windowPresets.map{LayoutFavorite(.preset,id:$0.id)} + layouts.map{LayoutFavorite(.workspace,id:$0.id)})
    }
    func isLayoutFavorite(_ item:LayoutFavorite)->Bool{layoutFavorites.items.contains(item)}
    var layoutFavoriteCount:Int{let valid=layoutFavoriteTargets;return layoutFavorites.items.filter{valid.contains($0)}.count}
    func toggleLayoutFavorite(_ item:LayoutFavorite){
        var book=layoutFavorites
        if book.toggle(item,valid:layoutFavoriteTargets){layoutFavorites=book}
    }
    func removeWindowPreset(_ id:UUID){windowPresets.removeAll{$0.id==id};pruneLayoutFavorites()}
    func removeSavedLayout(_ id:UUID){layouts.removeAll{$0.id==id};pruneLayoutFavorites()}
    private func pruneLayoutFavorites(){var book=layoutFavorites;book.retain(layoutFavoriteTargets);if book != layoutFavorites{layoutFavorites=book}}
    var customFrame:FractionFrame{.init(x:customX,y:customY,width:customW,height:customH)}
    var customPreview:FractionFrame{LayoutEditorGeometry.normalized(customFrame)}
    func setCustomFrame(_ frame:FractionFrame){
        guard frame.valid else{return}
        customX=frame.x;customY=frame.y;customW=frame.width;customH=frame.height
    }
    @discardableResult func saveWindowPreset(_ name:String)->Bool{
        guard windowPresets.count<40,let preset=WindowLayoutPreset(name:name,fraction:customPreview) else{return false}
        windowPresets.append(preset);return true
    }
    func loadWindowPreset(_ id:UUID){
        if let preset=windowPresets.first(where:{$0.id==id}){setCustomFrame(preset.fraction)}
    }

    @Published var query=""
    @Published private(set) var switcherSearchActive=false
    @Published private(set) var switcherNavigationRevision:UInt64=0
    var switcherSearchBegan:(()->Void)?
    // Set on panel layout/render events only, not while closed or by polling.
    var switcherGridWidth:CGFloat=0
    @Published var selectedFolder:String?=nil
    @Published private(set) var showHidden=false
    // Hidden browsing is transient and always uses the same fullscreen surface.
    var launcherIsFullscreen:Bool{launcherFullscreen || showHidden}
    var launcherHiddenChanged:(()->Void)?
    @Published private(set) var windowAccessScope:WindowAccessScope = .unconfirmed
    // The setter exists only for synthetic native fixtures. Real state comes
    // exclusively from the live AX preflight, never the persisted layout.
    var trusted:Bool {
        get{windowAccessScope.permitsWindowActions}
        set{if fixture{windowAccessScope=newValue ? .allApplications:.unconfirmed}}
    }
    @Published private(set) var commandInterceptionGranted=false
    @Published var screenGranted=false
    @Published var inputGranted=false
    @Published var commandTabReady=false
    @Published private(set) var permissionRequests=PermissionRequestGate()
    @Published var loadingWindows=false
    @Published var loadingApps=false
    @Published var message=""
    @Published var compact=false
    @Published var showMinimized=true
    @Published var showHiddenWindows=true{didSet{saveSettings()}}
    @Published var showFullscreenWindows=true{didSet{saveSettings()}}
    @Published var switcherOrder:SwitcherOrder = .recent{didSet{saveSettings()}}
    @Published private(set) var loginEnabled=false
    @Published private(set) var loginNeedsApproval=false
    @Published private(set) var windowExclusions:[WindowExclusion]=[]
    // Legacy-key compatibility and synthetic migration fixture only. UI
    // always uses structured exclusions, including names with commas.
    var excluded:String {
        get{windowExclusions.map(\.token).joined(separator:",")}
        set{windowExclusions=WindowExclusion.legacy(newValue);saveWindowExclusions()}
    }
    // Only the disposable synthetic settings renderer records these frames.
    var qaPreferenceRects:[String:CGRect]=[:]
    @Published var captureEnabled=true{didSet{saveSettings();syncCapture()}}
    @Published var dragEnabled=false{didSet{saveSettings();if !fixture{drag.configure(enabled:dragEnabled)}}}
    @Published var keysEnabled=true{didSet{saveSettings();if !refreshPermissions(){settingsChanged?()}}}
    @Published var switcherShortcut:SwitcherShortcut = .option{didSet{saveSettings();if !refreshPermissions(){settingsChanged?()}}}
    @Published var holdToSwitch=true{didSet{saveSettings()}}
    @Published var gap:Double=8{didSet{saveSettings();drag.gap=gap}}
    @Published var switcherStyle:SwitcherStyle = .thumbnails{didSet{saveSettings();syncCapture()}}
    @Published private(set) var switcherThumbnailPercent=SwitcherThumbnailSize.standard
    var switcherThumbnailSizeChanged:(()->Void)?
    func setSwitcherThumbnailPercent(_ value:Int){
        let next=SwitcherThumbnailSize.normalized(value)
        guard next != switcherThumbnailPercent else{return}
        switcherThumbnailPercent=next
        // Only this preference changes; do not register hotkeys, invalidate
        // thumbnail capture, save unrelated preferences or touch user data.
        if !fixture{SwitcherThumbnailSize.save(next,to:store)}
        switcherThumbnailSizeChanged?()
    }
    func adjustSwitcherThumbnailSize(larger:Bool){
        setSwitcherThumbnailPercent(SwitcherThumbnailSize.adjusted(switcherThumbnailPercent,larger:larger))
    }
    @Published var launcherFullscreen=true{didSet{saveSettings()}}
    // Transient screen geometry only, not a user preference. The wallpaper
    // covers the notch area while launcher controls stay within safe bounds.
    @Published var launcherTopInset:CGFloat=0
    @Published var launcherFreePlacement=false{didSet{saveSettings();freeGridCache=nil}}
    @Published var launcherOrdering:LauncherOrdering = .custom{didSet{saveSettings();freeGridCache=nil}}
    @Published var launcherFolderPlacement:LauncherFolderPlacement = .mixed{didSet{saveSettings();freeGridCache=nil}}
    private var launcherUsage:[String:Int]=[:]
    @Published var launcherDisplayArea:LauncherDisplayArea = .workArea{didSet{saveSettings()}}
    @Published var launcherPaged=false{didSet{saveSettings()}}
    @Published var launcherResumePolicy:LauncherResumePolicy = .afterFiveMinutes{didSet{saveSettings()}}
    @Published var launcherPage=0
    private(set) var launcherAnchor:String?
#if ATLAS_LAUNCHER_QA
    // Actual rendered geometry, diagnostic-only; deliberately not published.
    var qaLauncherRects:[String:CGRect]=[:]
    var qaLauncherPointerDrop:[String:Any]=[:]
    var qaLauncherActivationID:String?
    var qaLiveWallpaperBlur=false
    func qaSetWallpaper(_ image:CGImage){
        guard fixture else{return}
        wallpaper=NSImage(cgImage:image,size:NSSize(width:CGFloat(image.width),height:CGFloat(image.height)))
    }
#endif

    private var launcherLastClosed:Date?
    func resetLauncherPosition(){
        let resetAnchor=launcherAnchor != nil
        if resetAnchor && launcherPage==0{objectWillChange.send()}
        launcherAnchor=nil
        if launcherPage != 0{launcherPage=0}
    }
    func recordLauncherAnchor(_ anchor:String?){
        // A removed/hidden scroll view can send nil during teardown; do not
        // lose the last visible item. Explicit query/folder/reset paths clear it.
        guard visible,page == .launcher,!launcherPaged,let anchor,launcherAnchor != anchor else{return}
        launcherAnchor=anchor
    }
    @Published var launcherRows=5{didSet{saveSettings()}}
    @Published var launcherHideNames=false{didSet{saveSettings()}}
    @Published var launcherSearchHidden=true{didSet{saveSettings()}}
    @Published var launcherBackdrop:LauncherBackdrop = .wallpaper{didSet{saveSettings()}}
    @Published var launcherBlur:Double=10{didSet{saveSettings()}}
    @Published private(set) var wallpaper:NSImage?
    @Published var launcherGridWidth:Double=100{didSet{saveSettings()}}
    @Published var launcherOnCursorScreen=true{didSet{saveSettings()}}
    @Published var launcherF4=false{didSet{saveSettings();if !refreshPermissions(){settingsChanged?()}}}
    // Runtime registration state only: never persist these as a grant.
    @Published var launcherF4Ready=false
    @Published var launcherShortcutReady=false
    @Published var launcherF4UsesTap=false
    @Published var launcherSources:[String]=[]{didSet{persist(launcherSources,key:"launcherSources")}}
    @Published var launcherDismissBlank=true{didSet{saveSettings()}}
    @Published var columns=7{didSet{saveSettings()}}
    @Published var shortcutConflicts=0
    @Published private(set) var shortcutProfile=ShortcutProfile()
    @Published private(set) var recordingShortcut:ShortcutAction?
    @Published private(set) var shortcutEditMessage=""
    @Published private(set) var shortcutEditAction:ShortcutAction?
    @Published var registeredShortcutActions=Set<ShortcutAction>()
    @Published var switcherRouteRegistered=false
    func shortcutLabel(_ action:ShortcutAction)->String?{shortcutProfile.binding(action)?.label}
    func shortcutLabel(_ placement:Placement)->String?{ShortcutAction(rawValue:placement.rawValue).flatMap{shortcutLabel($0)}}
    func shortcutHint(_ placement:Placement)->String{
        guard let action=ShortcutAction(rawValue:placement.rawValue),let label=shortcutLabel(action) else{return L("No shortcut assigned","Сочетание не назначено")}
        return label+(!fixture && keysEnabled && !registeredShortcutActions.contains(action) ? L(" · unavailable"," · недоступно"):"")
    }
    func shortcutValidationMessage(_ error:ShortcutValidation)->String{
        switch error{
        case .invalid:return L("Choose a supported key with Command, Control or Option.","Выбери поддерживаемую клавишу с Command, Control или Option.")
        case .reserved:return L("This shortcut is reserved by macOS or the switcher.","Сочетание зарезервировано системой или переключателем окон.")
        case .duplicate(let action):return L("Already assigned to: ","Уже назначено: ")+action.title
        }
    }
    func beginShortcutRecording(_ action:ShortcutAction){
        shortcutEditMessage="";shortcutEditAction=action;recordingShortcut=action
        // Suspend this app's own global registrations while recording one
        // chord in the focused native control. Never install a recorder tap.
        settingsChanged?()
    }
    func cancelShortcutRecording(){
        guard recordingShortcut != nil else{return}
        recordingShortcut=nil;shortcutEditMessage="";shortcutEditAction=nil;settingsChanged?()
    }
    func recordShortcut(_ chord:ShortcutChord){
        guard let action=recordingShortcut else{return}
        applyShortcut(chord,to:action)
    }
    func clearShortcut(_ action:ShortcutAction){applyShortcut(nil,to:action)}
    func restoreShortcutDefault(_ action:ShortcutAction){applyShortcut(action.defaults,to:action)}
    private func applyShortcut(_ chord:ShortcutChord?,to action:ShortcutAction){
        shortcutEditAction=action
        var candidate=shortcutProfile
        if let error=candidate.set(chord,for:action){shortcutEditMessage=shortcutValidationMessage(error);return}
        let old=shortcutProfile
        shortcutProfile=candidate;recordingShortcut=nil;shortcutEditMessage=""
        settingsChanged?()
        if !fixture,keysEnabled,chord != nil,!registeredShortcutActions.contains(action){
            // Carbon rejected it (for instance another application owns it).
            // Keep the user's earlier binding instead of silently losing it.
            shortcutProfile=old;settingsChanged?()
            shortcutEditMessage=L("macOS could not register that shortcut. The previous assignment was kept.","macOS не зарегистрировала сочетание. Предыдущее назначение сохранено.")
            return
        }
        persist(shortcutProfile,key:"shortcutProfile.v1")
    }
    func resetCustomShortcuts(){
        recordingShortcut=nil;shortcutEditMessage="";shortcutEditAction=nil;shortcutProfile=ShortcutProfile()
        persist(shortcutProfile,key:"shortcutProfile.v1");settingsChanged?()
    }
    @Published var customX:Double=0.1
    @Published var customY:Double=0.1
    @Published var customW:Double=0.8
    @Published var customH:Double=0.8
    var navigate:((Page)->Void)?
    var settingsChanged:(()->Void)?
    // One bounded, event-triggered recheck after explicit permission actions.
    var permissionRefreshRequested:(()->Void)?
    var dismiss:(()->Void)?
    var dismissAfterActivation:(()->Void)?
    var windowReady:(()->Void)?
#if ATLAS_SWITCH_QA
    var qaFocus:((WindowEntry)->Void)?
    var qaCaptureTargetPID:pid_t?
#endif
#if ATLAS_MODE_QA
    var qaModeCleanup=false
    func qaModeInstallThumbnails(){
        guard fixture,qaModeCleanup else{return}
        thumbnails=Dictionary(uniqueKeysWithValues:windows.enumerated().map{ i,w in (w.id,Self.examplePreview(index:i,title:w.title)) })
    }
    func qaReleaseModeContent(){
        guard fixture,qaModeCleanup else{return}
        releaseTransientPanelContent()
    }
#endif
    private var visible=false
    private var generation=0
    private var pendingSteps=0
    private var desiredStartOffset=0
    private var lastCatalog=Date.distantPast
    private var windowQueryInFlight=false
    private var catalogInFlight=false
    private var catalogRevision=0
    private var wallpaperRevision=0
    private var observer:NSObjectProtocol?
    private var permissionMessageKind:PrivacyPermission?
    private var lastTargetRequest:(bundleID:String,time:TimeInterval)?
    init(fixture:Bool=false){
        self.fixture=fixture
        self.engine=WindowEngine(observeWorkspace:!fixture)
        store=fixture ? UserDefaults(suiteName:"AtlasPane.QAFixture")! : .standard
        if fixture {
            self.trusted=true;self.screenGranted=true
            self.apps=[
                .init(path:"fixture:finder",name:"Finder",bundleID:"com.apple.finder"),
                .init(path:"fixture:safari",name:"Safari",bundleID:"com.apple.Safari"),
                .init(path:"fixture:terminal",name:"Terminal",bundleID:"com.apple.Terminal"),
                .init(path:"fixture:notes",name:L("Notes","Заметки"),bundleID:"com.apple.Notes"),
                .init(path:"fixture:calendar",name:L("Calendar","Календарь"),bundleID:"com.apple.iCal"),
                .init(path:"fixture:mail",name:L("Mail","Почта"),bundleID:"com.apple.mail"),
                .init(path:"fixture:maps",name:L("Maps","Карты"),bundleID:"com.apple.Maps"),
                .init(path:"fixture:photos",name:L("Photos","Фото"),bundleID:"com.apple.Photos"),
                .init(path:"fixture:studio",name:"Folio",bundleID:"demo.folio"),
                .init(path:"fixture:music",name:L("Music","Музыка"),bundleID:"com.apple.Music"),
                .init(path:"fixture:settings",name:L("System Settings","Системные настройки"),bundleID:"com.apple.SystemSettings"),
                .init(path:"fixture:preview",name:L("Preview","Просмотр"),bundleID:"com.apple.Preview")]
            self.windows=[
                .init(app:nil,element:nil,appName:"Safari",bundleID:"com.apple.Safari",title:L("Design guidelines","Рекомендации по дизайну"),frame:.init(x:0,y:0,width:900,height:600)),
                .init(app:nil,element:nil,appName:"Folio",bundleID:"demo.folio",title:L("Reading library","Библиотека"),frame:.init(x:0,y:0,width:800,height:600)),
                .init(app:nil,element:nil,appName:"Terminal",bundleID:"com.apple.Terminal",title:"~/Projects",frame:.init(x:0,y:0,width:640,height:480)),
                .init(app:nil,element:nil,appName:"Finder",bundleID:"com.apple.finder",title:L("Documents","Документы"),frame:nil,minimized:true)]
            self.organizer.folders=["fixture:calendar":L("Office","Офис"),"fixture:notes":L("Office","Офис"),"fixture:mail":L("Office","Офис"),"fixture:photos":L("Media","Медиа"),"fixture:music":L("Media","Медиа"),"fixture:maps":L("Media","Медиа")]
            self.selected=windows.first?.id
            for (i,w) in windows.enumerated() { thumbnails[w.id]=Self.examplePreview(index:i,title:w.title) }
            return
        }
        if let d=store.data(forKey:"organizer"),let o=try? JSONDecoder().decode(Organizer.self,from:d){organizer=o}
        if let d=store.data(forKey:"layouts"),let a=try? JSONDecoder().decode([SavedLayout].self,from:d){layouts=Array(a.prefix(40))}
        if let d=store.data(forKey:"windowPresets"),let a=try? JSONDecoder().decode([WindowLayoutPreset].self,from:d){
            var seen=Set<UUID>();windowPresets=Array(a.filter{$0.valid && seen.insert($0.id).inserted}.prefix(40))
        }
        if let d=store.data(forKey:"layoutFavorites"),let book=try? JSONDecoder().decode(LayoutFavoriteBook.self,from:d){
            var cleaned=book;cleaned.retain(layoutFavoriteTargets);layoutFavorites=cleaned
        }

        captureEnabled=store.object(forKey:"capture") as? Bool ?? true
        dragEnabled=store.bool(forKey:"drag")
        keysEnabled=store.object(forKey:"keys") as? Bool ?? true
        switcherShortcut=SwitcherShortcut.load(raw:store.string(forKey:"switcherShortcut"),legacyAlternative:store.bool(forKey:"alternateKeys"))
        shortcutProfile=ShortcutProfile.load(store.data(forKey:"shortcutProfile.v1"))
        holdToSwitch=store.object(forKey:"holdToSwitch") as? Bool ?? true
        gap=min(max(store.object(forKey:"gap") as? Double ?? 8,0),40)
        columns=min(max(store.object(forKey:"columns") as? Int ?? 7,4),10)
        if let data=store.data(forKey:"windowExclusions"),let saved=try? JSONDecoder().decode([WindowExclusion].self,from:data){
            windowExclusions=WindowExclusion.normalize(saved)
        }else{
            windowExclusions=WindowExclusion.legacy(store.string(forKey:"excluded") ?? "")
        }
        switcherStyle=SwitcherStyle(rawValue:store.string(forKey:"switcherStyle") ?? "") ?? .thumbnails
        switcherThumbnailPercent=SwitcherThumbnailSize.load(from:store)
        launcherFullscreen=store.object(forKey:"launcherFullscreen") as? Bool ?? true
        launcherFreePlacement=store.bool(forKey:"launcherFreePlacement")
        launcherOrdering=LauncherOrdering(rawValue:store.string(forKey:"launcherOrdering") ?? "") ?? .custom
        launcherFolderPlacement=LauncherFolderPlacement(rawValue:store.string(forKey:"launcherFolderPlacement") ?? "") ?? .mixed
        if let counts=store.dictionary(forKey:"launcherUsage") as? [String:Int],counts.count<=1200 {
            launcherUsage=counts.filter{!$0.key.isEmpty && $0.key.utf8.count<=4096 && (0...1_000_000).contains($0.value)}
        }
        launcherDisplayArea=LauncherDisplayArea(rawValue:store.string(forKey:"launcherDisplayArea") ?? "") ?? .workArea
        launcherPaged=store.bool(forKey:"launcherPaged")
        launcherResumePolicy=LauncherResumePolicy.load(from:store)
        launcherRows=min(max(store.object(forKey:"launcherRows") as? Int ?? 5,3),8)
        launcherHideNames=store.bool(forKey:"launcherHideNames")
        launcherSearchHidden=store.object(forKey:"launcherSearchHidden") as? Bool ?? true
        launcherBackdrop=LauncherBackdrop(rawValue:store.string(forKey:"launcherBackdrop") ?? "") ?? .wallpaper
        launcherBlur=min(max(store.object(forKey:"launcherBlur") as? Double ?? 10,0),24)
        launcherGridWidth=min(max(store.object(forKey:"launcherGridWidth") as? Double ?? 100,55),100)
        launcherOnCursorScreen=store.object(forKey:"launcherOnCursorScreen") as? Bool ?? true
        launcherF4=store.bool(forKey:"launcherF4")
        if let data=store.data(forKey:"launcherSources"),let paths=try? JSONDecoder().decode([String].self,from:data){
            launcherSources=Array(paths.filter{$0.hasPrefix("/")}.prefix(16))
        }
        launcherDismissBlank=store.object(forKey:"launcherDismissBlank") as? Bool ?? true
        compact=store.bool(forKey:"compact")
        showMinimized=store.object(forKey:"showMinimized") as? Bool ?? true
        showHiddenWindows=store.object(forKey:"showHiddenWindows") as? Bool ?? showMinimized
        showFullscreenWindows=store.object(forKey:"showFullscreenWindows") as? Bool ?? true
        switcherOrder=SwitcherOrder(rawValue:store.string(forKey:"switcherOrder") ?? "") ?? .recent
        drag.gap=gap
        refreshPermissions()
        observer=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main){[weak self] _ in
            Task{@MainActor [weak self] in self?.lastCatalog = .distantPast}
        }
    }
    deinit{if let observer{NSWorkspace.shared.notificationCenter.removeObserver(observer)}}
    private func persist<T:Encodable>(_ obj:T,key:String){guard !fixture,let data=try? JSONEncoder().encode(obj) else{return};store.set(data,forKey:key)}
    func saveSettings(){
        guard !fixture else{return}
        store.set(captureEnabled,forKey:"capture");store.set(dragEnabled,forKey:"drag")
        store.set(keysEnabled,forKey:"keys");store.set(switcherShortcut.rawValue,forKey:"switcherShortcut")
        store.set(holdToSwitch,forKey:"holdToSwitch");store.set(gap,forKey:"gap");store.set(columns,forKey:"columns")
        store.set(switcherStyle.rawValue,forKey:"switcherStyle")
        store.set(launcherFullscreen,forKey:"launcherFullscreen");store.set(launcherPaged,forKey:"launcherPaged")
        store.set(launcherFreePlacement,forKey:"launcherFreePlacement")
        store.set(launcherOrdering.rawValue,forKey:"launcherOrdering");store.set(launcherDisplayArea.rawValue,forKey:"launcherDisplayArea")
        store.set(launcherFolderPlacement.rawValue,forKey:"launcherFolderPlacement")
        launcherResumePolicy.save(to:store)
        store.set(launcherRows,forKey:"launcherRows");store.set(launcherHideNames,forKey:"launcherHideNames")
        store.set(launcherBackdrop.rawValue,forKey:"launcherBackdrop");store.set(launcherBlur,forKey:"launcherBlur")
        store.set(launcherGridWidth,forKey:"launcherGridWidth");store.set(launcherOnCursorScreen,forKey:"launcherOnCursorScreen");store.set(launcherF4,forKey:"launcherF4")
        store.set(launcherSearchHidden,forKey:"launcherSearchHidden");store.set(launcherDismissBlank,forKey:"launcherDismissBlank")
        // Migrate once. Do not JSON-encode the list on every unrelated
        // slider or preference edit; add/remove saves it independently.
        if store.data(forKey:"windowExclusions")==nil{saveWindowExclusions()}
        store.set(compact,forKey:"compact");store.set(showMinimized,forKey:"showMinimized")
        store.set(showHiddenWindows,forKey:"showHiddenWindows");store.set(showFullscreenWindows,forKey:"showFullscreenWindows");store.set(switcherOrder.rawValue,forKey:"switcherOrder")
    }
    // Read the live process preflights, never persisted permission flags.
    // Event-driven, and return true only if keyboard registration was refreshed;
    // a screen-only change must not recreate unrelated global monitors.
    @discardableResult func refreshPermissions()->Bool {
        guard !fixture else{return false}
        let ax=PlatformWindowAccess.scope(), screen=CGPreflightScreenCaptureAccess()
        let wantsCommand=switcherShortcut == .command
        let input=(wantsCommand || (keysEnabled && launcherF4)) ? CGPreflightListenEventAccess():false
        let command=wantsCommand && ax.permitsGlobalEventMonitor &&
            (!PlatformWindowAccess.isGranular || CGPreflightPostEventAccess())
        return applyPermissionPreflights(ax:ax,screen:screen,input:input,command:command)
    }
    @discardableResult private func applyPermissionPreflights(ax:WindowAccessScope,screen:Bool,input:Bool,command:Bool)->Bool {
        let scopeChanged=ax != windowAccessScope
        let changed=scopeChanged || input != inputGranted || command != commandInterceptionGranted
        let screenChanged=screen != screenGranted
        // Refresh an earlier permission message only while it is still the
        // message on screen; do not overwrite unrelated errors or user actions.
        let priorKind=(changed || screenChanged) ? permissionMessageKind:nil
        let priorDetail=priorKind.map{permissionDetail($0)}
        if scopeChanged {
            windowAccessScope=ax
            if !fixture{
                // A different scope can invalidate in-flight window results,
                // selected windows, and thumbnails; never retain them on a
                // permission downgrade or when target scope is uncertain.
                if ax != .allApplications{invalidateWindowAccessCatalog()}
                drag.configure(enabled:dragEnabled)
            }
        }
        if screenChanged {
            screenGranted=screen
            if !fixture {
                if !screen{capture.stop();capture.clearCached();clearPreviewDisplay()}
                else if visible,page == .windows{syncCapture()}
            }
        }
        if input != inputGranted{inputGranted=input}
        if command != commandInterceptionGranted{commandInterceptionGranted=command}
        if changed{settingsChanged?()}
        if let priorKind,let priorDetail,message==priorDetail{
            let updated=permissionDetail(priorKind)
            if updated != message{message=updated}
        }
        return changed
    }
    private func invalidateWindowAccessCatalog(){
        generation+=1
        capture.stop();capture.clearCached()
        clearPreviewDisplay()
        if !windows.isEmpty{windows.removeAll()}
        if selected != nil{selected=nil}
    }
    // A change from one allowed target to another may leave the same
    // selected-app scope. Explicit permission refresh and return from
    // Settings must still invalidate/requery the visible window catalog.
    func reloadWindowsAfterPermissionReturn(){
        guard !fixture,visible,(page == .windows || (page == .settings && preferenceSection == .layouts)) else{return}
        if windowAccessScope != .allApplications{invalidateWindowAccessCatalog()}
        loadWindows()
    }
    func checkPermissions(){
        let changed=refreshPermissions()
        if !changed,inputGranted,
           (switcherShortcut == .command && !commandTabReady && commandInterceptionGranted) ||
           (keysEnabled && launcherF4 && !launcherF4UsesTap && PlatformWindowAccess.permitsConsumingTap()) {
            settingsChanged?()
        }
        reloadWindowsAfterPermissionReturn()
        if !fixture {
            permissionMessageKind = .accessibility
            message=windowAccessDetail
        }
    }
    private func openPrivacy(_ anchor:String,_ pane:String){
        guard !fixture else{return}
        let route=URL(string:"x-apple.systempreferences:com.apple.preference.security?"+anchor)
        let workspace=NSWorkspace.shared
        if let route,workspace.open(route) { return }
        if let settings=workspace.urlForApplication(withBundleIdentifier:"com.apple.systempreferences"){
            _=workspace.open(settings)
        }
        message=L("Open System Settings → Privacy & Security → "+pane+".","Откройте Системные настройки → Конфиденциальность и безопасность → "+pane+".")
    }
    var usesGranularAX:Bool{PlatformWindowAccess.isGranular}
    private var axPrivacyPane:String {
        usesGranularAX
            ? L("System & App Protection Override","Обход защиты системы и приложений")
            : L("Accessibility","Универсальный доступ")
    }
    var windowAccessTitle:String{
        usesGranularAX ? L("Access to applications","Доступ к приложениям"):L("Accessibility","Универсальный доступ")
    }
    var windowAccessStatus:String {
        switch windowAccessScope{
        case .allApplications:return usesGranularAX ? L("All apps","Все приложения"):L("Granted","Разрешено")
        case .selectedApplications:return L("Selected apps","Выбранные приложения")
        case .scopeUnverified:return L("Scope unverified","Область не подтверждена")
        case .unconfirmed:return L("Not confirmed","Не подтверждено")
        }
    }
    var windowAccessShortDetail:String{
        if windowAccessScope == .scopeUnverified{
            return L("Access scope cannot be verified. The launcher still works.","Область доступа не подтверждена. Меню приложений работает.")
        }
        if usesGranularAX{
            return L("Choose apps in System Settings (ⓘ next to AtlasPane). A listed app isn't necessarily authorized.","Выберите приложения в Системных настройках (ⓘ рядом с AtlasPane). Запись в списке ещё не означает разрешение.")
        }
        return L("Allow the installed AtlasPane app in Accessibility settings.","Разрешите установленный AtlasPane в настройках универсального доступа.")
    }
    var windowAccessDetail:String{
        switch windowAccessScope{
        case .allApplications:
            return L("All-app window access verified. Individual windows can still refuse an action.","Доступ к окнам всех приложений подтверждён. Отдельные окна всё ещё могут ограничивать действия.")
        case .selectedApplications:
            return L("Only currently authorized apps are listed and controlled. Choose apps using ⓘ beside AtlasPane in \"System & App Protection Override\". The system can decline individual requests.","Список и управление ограничены разрешёнными сейчас приложениями. Выберите нужные через ⓘ рядом с AtlasPane в «Обход защиты системы и приложений». Система может отклонять отдельные запросы.")
        case .scopeUnverified:
            return L("macOS reports some access, but AtlasPane could not verify its scope. Window control is off until the scope can be checked.","macOS сообщает о доступе, но AtlasPane не смог подтвердить его область. Управление окнами недоступно до проверки.")
        case .unconfirmed:return missingWindowAccessMessage
        }
    }
    var missingWindowAccessMessage:String{
        if usesGranularAX{
            return L("In Privacy & Security → System & App Protection Override, click ⓘ next to AtlasPane, choose the apps whose windows you want to manage, and confirm their access. For automatic listing, choose At Any Time only for those apps if desired; Ask First does not authorize a silent scan; use the explicit request for the named app in the window switcher. If AtlasPane is missing, add the installed app from Applications. If access isn't confirmed after an update, quit AtlasPane and verify its current entry. No bypass of system protections is required for selected apps.","В разделе «Конфиденциальность и безопасность» → «Обход защиты системы и приложений» нажмите ⓘ рядом с AtlasPane, выберите приложения для управления окнами и подтвердите разрешения. Для автоматического списка окон при желании выберите «В любое время» только у нужных приложений; режим «Сначала спрашивать» не даёт права на тихий поиск; используйте явный запрос для указанного приложения в переключателе окон. Если AtlasPane отсутствует, добавьте установленную программу из «Программ». Если после обновления доступ не подтверждён, закройте AtlasPane и проверьте запись текущей версии. Для выбранных приложений не требуется обход защиты системы.")
        }
        return L("Accessibility for the current AtlasPane process isn't confirmed. Check the installed app in Privacy & Security → Accessibility; quit and reopen after granting if required.","Универсальный доступ для текущего AtlasPane не подтверждён. Проверьте установленную программу в «Конфиденциальность и безопасность» → «Универсальный доступ», при необходимости закройте и откройте после разрешения.")
    }
    var screenAccessDetail:String {
        screenGranted ? L("Current AtlasPane process is authorized; images are only temporary previews.","Текущий процесс AtlasPane авторизован; изображения только для временных миниатюр.") :
        L("Access isn't confirmed for this process. If already allowed, verify the current installed app in System Settings and relaunch AtlasPane if requested. Updates may require allowing the current version again.","Доступ для текущего процесса не подтверждён. Если он уже разрешён, проверьте текущую установленную программу в Системных настройках и перезапустите AtlasPane, если потребуется. После обновления может понадобиться разрешить текущую версию.")
    }
    private func permissionGranted(_ kind:PrivacyPermission)->Bool {
        switch kind {
        case .accessibility:return trusted
        case .screenCapture:return screenGranted
        case .inputMonitoring:return inputGranted
        }
    }
    func canRequest(_ kind:PrivacyPermission)->Bool {
        permissionRequests.canRequest(kind,granted:permissionGranted(kind),granularAX:usesGranularAX)
    }
    private func permissionDetail(_ kind:PrivacyPermission)->String {
        switch kind {
        case .accessibility:return windowAccessDetail
        case .screenCapture:return screenAccessDetail
        case .inputMonitoring:return inputGranted
            ? L("Input Monitoring verified for this process.","Мониторинг ввода подтверждён для текущего процесса.")
            : L("Input Monitoring is optional for Command-Tab and standard F4 interception. Check the current installed app in Privacy & Security if already allowed.","Мониторинг ввода нужен для необязательного перехвата ⌘Tab и обычной клавиши F4. Если доступ уже разрешён, проверьте текущую установленную программу в разделе «Конфиденциальность и безопасность».")
        }
    }
    private func routePermissionAction(_ kind:PrivacyPermission,_ intent:PermissionIntent,granularAX:Bool?=nil)->PermissionRoute {
        var gate=permissionRequests
        let route=gate.route(kind,intent:intent,granted:permissionGranted(kind),granularAX:granularAX ?? usesGranularAX)
        if gate != permissionRequests{permissionRequests=gate}
        return route
    }
    private func showPermissionDetail(_ kind:PrivacyPermission){
        permissionMessageKind=kind
        message=permissionDetail(kind)
    }
    private func performPermissionAction(_ kind:PrivacyPermission,_ intent:PermissionIntent){
        guard !fixture,kind != .inputMonitoring || switcherShortcut == .command || (keysEnabled && launcherF4) else{return}
        refreshPermissions()
        switch routePermissionAction(kind,intent) {
        case .nativeRequest:
            // System dialogs can complete asynchronously. This branch never
            // also launches Settings, even if the immediate check is false.
            switch kind {
            case .accessibility:WindowEngine.requestAccessibility()
            case .screenCapture:
                if !captureEnabled{captureEnabled=true}
                _ = CGRequestScreenCaptureAccess()
            case .inputMonitoring:_ = CGRequestListenEventAccess()
            }
            refreshPermissions()
            showPermissionDetail(kind)
            permissionRefreshRequested?()
        case .settings:
            // No prompt API or change to thumbnail preferences in this branch.
            showPermissionDetail(kind)
            switch kind {
            case .accessibility:openPrivacy("Privacy_Accessibility",axPrivacyPane)
            case .screenCapture:openPrivacy("Privacy_ScreenCapture",L("Screen & System Audio Recording","Запись экрана и системного звука"))
            case .inputMonitoring:openPrivacy("Privacy_ListenEvent",L("Input Monitoring","Мониторинг ввода"))
            }
            permissionRefreshRequested?()
        case .none:
            showPermissionDetail(kind)
        }
    }
    // Disposable native fixture only: exercise the exact model status reducer
    // and request routing used by the real UI. No system probes/prompts/settings.
    func verifyFixturePermissionState()->Bool {
        guard fixture else{return false}
        let saved=(windowAccessScope,screenGranted,inputGranted,commandInterceptionGranted,permissionRequests)
        defer{windowAccessScope=saved.0;screenGranted=saved.1;inputGranted=saved.2;commandInterceptionGranted=saved.3;permissionRequests=saved.4}
        permissionRequests=PermissionRequestGate()
        applyPermissionPreflights(ax:.unconfirmed,screen:false,input:false,command:false)
        guard PrivacyPermission.allCases.allSatisfy({permissionRequests.canRequest($0,granted:false)}) else{return false}
        applyPermissionPreflights(ax:.allApplications,screen:true,input:true,command:true)
        guard trusted,windowAccessScope == .allApplications,screenGranted,inputGranted,commandInterceptionGranted,
              PrivacyPermission.allCases.allSatisfy({!canRequest($0)}),
              routePermissionAction(.accessibility,.request,granularAX:false) == .none,
              routePermissionAction(.accessibility,.settings,granularAX:false) == .settings else{return false}
        applyPermissionPreflights(ax:.selectedApplications,screen:true,input:true,command:false)
        guard trusted,windowAccessScope == .selectedApplications,!commandInterceptionGranted,screenGranted,
              windowAccessStatus==L("Selected apps","Выбранные приложения"),
              routePermissionAction(.accessibility,.request,granularAX:true) == .none,
              routePermissionAction(.accessibility,.settings,granularAX:true) == .settings else{return false}
        applyPermissionPreflights(ax:.scopeUnverified,screen:true,input:true,command:false)
        guard !trusted,screenGranted,inputGranted,windowAccessStatus==L("Scope unverified","Область не подтверждена"),
              routePermissionAction(.accessibility,.request,granularAX:true) == .none else{return false}
        applyPermissionPreflights(ax:.unconfirmed,screen:false,input:false,command:false)
        guard !trusted,!screenGranted,!inputGranted,
              routePermissionAction(.accessibility,.request,granularAX:true) == .none,
              routePermissionAction(.accessibility,.settings,granularAX:true) == .settings,
              routePermissionAction(.accessibility,.request,granularAX:false) == .nativeRequest,
              routePermissionAction(.accessibility,.request,granularAX:false) == .none,
              routePermissionAction(.accessibility,.settings,granularAX:false) == .settings,
              !canRequest(.accessibility),canRequest(.screenCapture),canRequest(.inputMonitoring) else{return false}
        return true
    }
    var permissionTarget:WindowAccessTarget?{
        guard !fixture,usesGranularAX else{return nil}
        return engine.permissionTarget()
    }
    func requestTargetAX(_ target:WindowAccessTarget){
        guard !fixture,usesGranularAX else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if let last=lastTargetRequest,last.bundleID==target.bundleID,now-last.time<1{return}
        lastTargetRequest=(target.bundleID,now)
        guard engine.requestTarget(target) else{
            message=windowAccessShortDetail
            return
        }
        // Public target-specific prompt only; no simultaneous Settings
        // launch and no presumed grant from the asynchronous request.
        checkPermissions()
        permissionRefreshRequested?()
    }
    func requestAX(){performPermissionAction(.accessibility,.request)}
    func requestScreen(){performPermissionAction(.screenCapture,.request)}
    func requestInput(){performPermissionAction(.inputMonitoring,.request)}
    func openAXSettings(){performPermissionAction(.accessibility,.settings)}
    func openScreenSettings(){performPermissionAction(.screenCapture,.settings)}
    func openInputSettings(){performPermissionAction(.inputMonitoring,.settings)}
    func enablePreviews(){
        guard !fixture else{return}
        if switcherStyle != .thumbnails{switcherStyle = .thumbnails}
        if !captureEnabled{captureEnabled=true}
        if !screenGranted,canRequest(.screenCapture){requestScreen()}
        else if !screenGranted{message=screenAccessDetail}
    }
    func refreshLoginItem(){
        guard !fixture else{return}
        let status=SMAppService.mainApp.status
        loginNeedsApproval=status == .requiresApproval
        loginEnabled=status == .enabled || loginNeedsApproval
    }
    func setLoginItem(_ enabled:Bool){
        guard !fixture else{return}
        do {
            if enabled {try SMAppService.mainApp.register()}
            else {try SMAppService.mainApp.unregister()}
            message=""
        } catch {message=error.localizedDescription}
        refreshLoginItem()
    }
    func openLoginItemSettings(){if !fixture{SMAppService.openSystemSettingsLoginItems()}}
    private func saveWindowExclusions(){
        guard !fixture else{return}
        persist(windowExclusions,key:"windowExclusions")
        store.set(excluded,forKey:"excluded")
    }
    func addWindowExclusion(_ app:AppEntry){
        let updated=WindowExclusion.adding(app,to:windowExclusions)
        if updated != windowExclusions{windowExclusions=updated;saveWindowExclusions()}
    }
    func removeWindowExclusion(_ rule:WindowExclusion){
        let updated=WindowExclusion.removing(rule,from:windowExclusions)
        if updated != windowExclusions{windowExclusions=updated;saveWindowExclusions()}
    }
    func chooseWindowExclusions(){
        guard !fixture else{return}
        let picker=NSOpenPanel()
        picker.canChooseFiles=true;picker.canChooseDirectories=false
        picker.allowsMultipleSelection=true;picker.treatsFilePackagesAsDirectories=false
        picker.allowedContentTypes=[.applicationBundle]
        picker.directoryURL=URL(fileURLWithPath:"/Applications",isDirectory:true)
        picker.prompt=L("Add","Добавить")
        picker.message=L("Choose installed applications to hide from the window switcher.","Выберите установленные приложения, которые нужно скрыть из переключателя окон.")
        guard picker.runModal() == .OK else{return}
        // Resolve only the app bundles explicitly chosen in the native panel.
        var updated=windowExclusions
        for url in picker.urls {
            if let app=AppCatalog.entry(at:url){updated=WindowExclusion.adding(app,to:updated)}
        }
        if updated != windowExclusions{windowExclusions=updated;saveWindowExclusions()}
        loadApps()
    }
    var filtered:[WindowEntry] {
        let deny=windowExclusions
        let visibility=SwitcherVisibility(minimized:showMinimized,hidden:showHiddenWindows,fullscreen:showFullscreenWindows)
        let result=windows.filter{w in
            visibility.includes(minimized:w.minimized,hidden:w.hidden,fullscreen:w.fullscreen) &&
            !deny.contains(where:{$0.matches(bundleID:w.bundleID,name:w.appName)}) &&
            Search.matches(query,fields:[w.title,w.appName,w.bundleID])
        }
        guard switcherOrder == .application else{return result}
        return result.enumerated().sorted{a,b in
            let cmp=a.element.appName.localizedStandardCompare(b.element.appName)
            return cmp == .orderedSame ? a.offset<b.offset:cmp == .orderedAscending
        }.map(\.element)
    }
    var appEntries:[AppEntry]{
        let source=showHidden ? apps.filter{organizer.hidden.contains($0.id)}:apps
        return organizer.entries(source,query:query,folder:showHidden ? nil:selectedFolder,showHidden:showHidden)
    }
    var launchItems:[LauncherItem] {
        guard visible,page == .launcher else{
            return LauncherProjectionCache.project(apps:apps,organizer:organizer,query:query,folder:selectedFolder,showHidden:showHidden,searchHidden:launcherSearchHidden,
                ordering:launcherOrdering,folderPlacement:launcherFolderPlacement,usage:launcherUsage)
        }
        return launcherProjection.items(apps:apps,organizer:organizer,query:query,folder:selectedFolder,showHidden:showHidden,searchHidden:launcherSearchHidden,
            ordering:launcherOrdering,folderPlacement:launcherFolderPlacement,usage:launcherUsage)
    }
    var launcherCanEdit:Bool{visible && page == .launcher && !showHidden && query.isEmpty}
    // Transient organizer controls. Selection/focus are not persisted.
    @Published private(set) var launcherFocusedID:String?
    @Published private(set) var launcherEditing=false
    @Published private(set) var launcherSelectedIDs:Set<String>=[]
    @Published private var launcherUndo:LauncherUndoRecord?
    var launcherTextEntryActive=false
    var launcherCanSelect:Bool{visible && page == .launcher && (query.isEmpty || showHidden)}
    var launcherCanUndo:Bool{launcherUndo?.matches(organizer,ordering:launcherOrdering)==true}
    func resetLauncherSelection(endEditing:Bool=false){
        if launcherFocusedID != nil{launcherFocusedID=nil}
        if !launcherSelectedIDs.isEmpty{launcherSelectedIDs=[]}
        if endEditing && launcherEditing{launcherEditing=false}
    }
    func toggleLauncherEditing(){
        if launcherEditing{resetLauncherSelection(endEditing:true);return}
        guard launcherCanSelect else{return}
        launcherEditing=true;launcherSelectedIDs=[]
    }
    func toggleLauncherSelection(_ id:String){
        guard launcherEditing,launcherCanSelect,launchItems.contains(where:{$0.id==id && $0.app != nil}) else{return}
        launcherFocusedID=id
        if launcherSelectedIDs.contains(id){launcherSelectedIDs.remove(id)}else{launcherSelectedIDs.insert(id)}
    }
    func moveLauncherFocus(_ direction:LauncherNavigation.Direction){
        guard visible,page == .launcher else{return}
        let cells:[String?]=freePlacementActive ? freeGridCells.map{$0.item?.id}:launchItems.map{Optional($0.id)}
        let current=launcherFocusedID ?? (!launcherPaged ? launcherAnchor:nil)
        guard let next=LauncherNavigation.target(cells:cells,focused:current,page:launcherPage,
            columns:columns,rows:launcherRows,paged:launcherPaged,direction:direction) else{return}
        if launcherPaged && launcherPage != next.page{launcherPage=next.page}
        launcherFocusedID=next.id
    }
    @discardableResult func activateLauncherFocus()->Bool{
        guard visible,page == .launcher else{return false}
        let cells:[String?]=freePlacementActive ? freeGridCells.map{$0.item?.id}:launchItems.map{Optional($0.id)}
        let capacity=min(10,max(4,columns))*min(8,max(3,launcherRows))
        let displayed=launcherPaged ? Array(cells.dropFirst(max(0,launcherPage)*capacity).prefix(capacity)):cells
        let id=launcherFocusedID.flatMap{displayed.contains($0) ? $0:nil} ?? displayed.compactMap{$0}.first
        guard let id,let item=launchItems.first(where:{$0.id==id}) else{return false}
        if launcherEditing{
            if item.app != nil{toggleLauncherSelection(id)}
            return true
        }
        if let app=item.app{open(app)}
        else if let folder=item.folder{selectedFolder=folder;resetLauncherPosition();resetLauncherSelection()}
        return true
    }
    func groupLauncherSelection(){
        let selectedApps=launchItems.filter{launcherSelectedIDs.contains($0.id)}.compactMap(\.app)
        guard let first=selectedApps.first,selectedApps.count>=2 else{return}
        let names=selectedApps.dropFirst().map{LauncherFolderCategory.suggestedName(first,$0,russian:L("en","ru")=="ru")}
        let shared=names.first.flatMap{$0}.flatMap{name in names.allSatisfy{$0==name} ? name:nil}
        performLauncherBulk(.group(shared ?? L("New Folder","Новая папка")))
    }
    func performLauncherBulk(_ operation:LauncherBulkEdit.Operation){
        guard launcherEditing,launcherCanSelect else{return}
        let paths=launchItems.filter{launcherSelectedIDs.contains($0.id)}.compactMap{$0.app?.id}
        guard paths.count==launcherSelectedIDs.count,
              let next=LauncherBulkEdit.apply(operation,paths:paths,apps:apps,organizer:organizer,freePlacement:launcherFreePlacement) else{
            message=L("The selection could not be changed.","Не удалось изменить выбранные приложения.");return
        }
        let custom:Bool
        switch operation{case .hide,.reveal:custom=false;default:custom=true}
        commitLauncherOrganizer(next,custom:custom)
        resetLauncherSelection()
        if let folder=selectedFolder,!organizer.folders.values.contains(folder){selectedFolder=nil;resetLauncherPosition()}
        message=L("Changes saved. Undo is available.","Изменения сохранены. Доступна отмена.")
    }
    private func commitLauncherOrganizer(_ next:Organizer,custom:Bool=false){
        guard next != organizer else{return}
        let targetOrdering:LauncherOrdering=custom ? .custom:launcherOrdering
        if visible && page == .launcher{
            launcherUndo=LauncherUndoRecord(before:organizer,after:next,beforeOrdering:launcherOrdering,afterOrdering:targetOrdering)
        }else{launcherUndo=nil}
        organizer=next
        if targetOrdering != launcherOrdering{launcherOrdering=targetOrdering}
    }
    func undoLauncherEdit(){
        guard visible,page == .launcher,let undo=launcherUndo,undo.matches(organizer,ordering:launcherOrdering) else{return}
        launcherUndo=nil;organizer=undo.before
        if launcherOrdering != undo.beforeOrdering{launcherOrdering=undo.beforeOrdering}
        if let folder=selectedFolder,!organizer.folders.values.contains(folder){selectedFolder=nil}
        resetLauncherSelection();resetLauncherPosition()
        message=L("Last organizer change undone.","Последнее изменение отменено.")
    }
    func setHiddenLauncher(_ hidden:Bool){
        guard showHidden != hidden,visible,page == .launcher else{return}
        let wasFullscreen=launcherIsFullscreen
        selectedFolder=nil;query="";resetLauncherPosition();resetLauncherSelection(endEditing:true)
        showHidden=hidden;freeGridCache=nil
        if launcherIsFullscreen != wasFullscreen{launcherHiddenChanged?()}
    }
    var freePlacementActive:Bool{
        launcherFreePlacement && launcherOrdering == .custom && launcherFolderPlacement == .mixed &&
        !showHidden && selectedFolder==nil && query.isEmpty
    }
    var freeGridCells:[LauncherGridCell]{
        guard freePlacementActive else{return []}
        let padding=min(10,max(4,columns))*(launcherPaged ? min(8,max(3,launcherRows)):1)
        if let cached=freeGridCache,cached.padding==padding,cached.showHidden==showHidden{return cached.cells}
        let cells=LauncherFreeGrid.cells(items:launchItems,saved:organizer.freeSlots ?? [:],padding:padding)
        if visible && page == .launcher{freeGridCache=(padding,showHidden,cells)}
        return cells
    }
    @discardableResult func moveFreeItem(_ id:String,to index:Int)->Bool{
        guard launcherCanEdit,freePlacementActive,
              let slots=LauncherFreeGrid.move(id,to:index,cells:freeGridCells) else{return false}
        // Update the dense fallback as well, so turning off free placement
        // does not undo the manual arrangement. Preserve unshown root IDs.
        var next=organizer,seen=Set<String>()
        let ordered=slots.sorted{$0.value<$1.value}.map(\.key)
        next.rootOrder=Array((ordered+(next.rootOrder ?? [])).filter{seen.insert($0).inserted}.prefix(1200))
        guard let reconciled=LauncherFreeGrid.preservingInactive(active:slots,saved:organizer.freeSlots ?? [:]) else{return false}
        next.freeSlots=reconciled
        commitLauncherOrganizer(next)
        return true
    }
    @discardableResult func dropLauncherItem(_ source:String,on target:String,zone:LauncherDropZone,freeIndex:Int?=nil)->Bool{
        guard launcherCanEdit,source != target else{return false}
        let items=launchItems
        guard let a=items.first(where:{$0.id==source}),let b=items.first(where:{$0.id==target}) else{return false}
        let creatingOrJoining=selectedFolder==nil && zone == .center && a.app != nil && (b.app != nil || b.folder != nil)
        if freePlacementActive,!creatingOrJoining,let freeIndex{return moveFreeItem(source,to:freeIndex)}
        var mixed:[LauncherItem]? = nil,sparse:[LauncherItem]? = nil,slots:[String:Int]? = nil
        if selectedFolder==nil {
            mixed=launcherFolderPlacement == .mixed ? items:LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,
                showHidden:false,searchHidden:false,ordering:launcherOrdering,folderPlacement:.mixed,usage:launcherUsage)
            if launcherFreePlacement || organizer.freeSlots != nil {
                slots=organizer.freeSlots ?? [:]
                // Existing positions belong to the custom mixed grid, not the
                // currently displayed alphabetical/usage/folders-first list.
                sparse=organizer.freeSlots == nil ? mixed:LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,
                    showHidden:false,searchHidden:false,ordering:.custom,folderPlacement:.mixed)
            }
        }
        guard let next=LauncherLayoutEdit.drop(source:source,target:target,zone:zone,items:items,organizer:organizer,
                inFolder:selectedFolder != nil,folderPlacement:launcherFolderPlacement,
                newFolderName:a.app.flatMap{first in b.app.flatMap{second in
                    LauncherFolderCategory.suggestedName(first,second,russian:L("en","ru")=="ru")
                }} ?? L("New Folder","Новая папка"),slots:slots,mixedItems:mixed,sparseItems:sparse) else{return false}
        // Reconciliation happens only after a real accepted root edit; merely
        // selecting an automatic or folders-first view leaves saved gaps intact.
        commitLauncherOrganizer(next,custom:true)
        return true
    }
    @discardableResult func renameLauncherFolder(_ old:String,to proposed:String)->Bool{
        guard launcherCanEdit,
              let next=LauncherLayoutEdit.renameFolder(old,to:proposed,organizer:organizer),
              let name=LauncherLayoutEdit.normalizedFolderName(proposed) else{return false}
        commitLauncherOrganizer(next)
        if selectedFolder==old{selectedFolder=name}
        return true
    }
    @discardableResult func moveLauncherMemberOut(_ source:String)->Bool{
        guard launcherCanEdit,let folder=selectedFolder,
              launchItems.contains(where:{$0.id==source && $0.app != nil}) else{return false}
        let mixed=LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,
            showHidden:false,searchHidden:false,ordering:launcherOrdering,folderPlacement:.mixed,usage:launcherUsage)
        var before=organizer
        if launcherFreePlacement && before.freeSlots==nil{before.freeSlots=[:]}
        let sparse=before.freeSlots.map{_ in
            organizer.freeSlots==nil ? mixed:LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,
                showHidden:false,searchHidden:false,ordering:.custom,folderPlacement:.mixed)
        }
        guard let next=LauncherLayoutEdit.moveOut(source,folder:folder,organizer:before,
                  mixedItems:mixed,sparseItems:sparse) else{return false}
        commitLauncherOrganizer(next,custom:true)
        selectedFolder=nil;query="";resetLauncherPosition()
        return true
    }
    var folderNames:[String]{Array(Set(organizer.folders.values)).sorted()}
    func show(_ p:Page,hotkey:Bool=false,reverse:Bool=false){
        if p != .launcher && page == .launcher {
            resetLauncherSelection(endEditing:true);launcherTextEntryActive=false
            if showHidden{showHidden=false;selectedFolder=nil;resetLauncherPosition()}
            launcherProjection.invalidate();freeGridCache=nil
            if visible {launcherLastClosed=Date()}
            wallpaperRevision+=1;wallpaper=nil
        }
        if p == .launcher && (!visible || page != .launcher) &&
            launcherResumePolicy.resets(lastClosed:launcherLastClosed,now:Date()) {
            selectedFolder=nil;resetLauncherPosition()
        }
        if p != .windows && page == .windows {capture.stop();clearPreviewDisplay()}
        visible=true
        icons.setLauncherIconWork(p == .launcher)
        generation+=1
        page=p;query="";switcherSearchActive=false;message="";refreshPermissions()
        if fixture{
#if ATLAS_SWITCH_QA
            if qaFocus != nil,p == .windows,hotkey,let index=SwitcherSelection.index(start:0,steps:reverse ? -1:1,count:filtered.count){
                selected=filtered[index].id
            }
            if qaCaptureTargetPID != nil,p == .windows{syncCapture()}
#endif
            return
        }
        desiredStartOffset=0;pendingSteps=0
        switch p{
        case .windows:
            // A settings/layout catalog can be stale relative to this invocation.
            // Do not show or activate it while the new generation is enumerated.
            windows.removeAll();selected=nil
            desiredStartOffset=hotkey ? (reverse ? -1:1):0;loadWindows()
        case .layout: loadWindows()
        case .launcher: loadApps()
        case .settings: break
        }
    }
    func pageChanged(){
        icons.setLauncherIconWork(visible && page == .launcher)
        query="";message=""
        if fixture{return}
        switch page{
        case .windows,.layout:loadWindows()
        case .launcher:capture.stop();clearPreviewDisplay();loadApps()
        case .settings:capture.stop();clearPreviewDisplay()
        }
    }
    func closePanel(){
        resetLauncherSelection(endEditing:true);launcherTextEntryActive=false
        launcherProjection.invalidate();freeGridCache=nil
        if visible && page == .launcher {launcherLastClosed=Date()}
        if showHidden{showHidden=false;selectedFolder=nil;resetLauncherPosition()}
        visible=false;icons.setLauncherIconWork(false);generation+=1;capture.stop();wallpaperRevision+=1;wallpaper=nil
#if ATLAS_MODE_QA
        if !fixture || qaModeCleanup{releaseTransientPanelContent()}
#else
        if !fixture{releaseTransientPanelContent()}
#endif
        query="";switcherSearchActive=false;pendingSteps=0
    }
    private func releaseTransientPanelContent(){
        clearPreviewDisplay();windows.removeAll();selected=nil;icons.clear()
    }
    func loadWindows(){
        guard !fixture,visible else{return}
        refreshPermissions();guard trusted else{windows=[];selected=nil;capture.stop();capture.clearCached();clearPreviewDisplay();return}
        if windowQueryInFlight{return}
        windowQueryInFlight=true;loadingWindows=true
        let token=generation
        engine.list{[weak self] rows in
            guard let self else{return}
            self.windowQueryInFlight=false;self.loadingWindows=false
            guard self.visible,self.generation==token else{if self.visible && (self.page == .windows || self.page == .layout || (self.page == .settings && self.preferenceSection == .layouts)){self.loadWindows()};return}
            self.windows=rows
            let a=self.filtered
            if self.page == .settings && self.preferenceSection == .layouts {self.selected=nil}
            else if let index=SwitcherSelection.index(start:self.desiredStartOffset,steps:self.pendingSteps,count:a.count){self.selected=a[index].id}
            else{self.selected=nil}
            self.pendingSteps=0;self.desiredStartOffset=0
            self.syncCapture();self.windowReady?()
        }
    }
    func loadApps(force:Bool=false){
        guard !fixture,!catalogInFlight else{return}
        if !force,!apps.isEmpty,Date().timeIntervalSince(lastCatalog)<10{return}
        catalogInFlight=true;loadingApps=true
        let paths=launcherSources,revision=catalogRevision
        DispatchQueue.global(qos:.userInitiated).async{
            let list=AppCatalog.scan(extraRoots:paths)
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.catalogInFlight=false;self.loadingApps=false
                guard self.catalogRevision==revision else{self.loadApps(force:true);return}
                self.apps=list;self.lastCatalog=Date()
            }
        }
    }
    func loadWallpaper(url:URL?,targetSize:CGSize){
        wallpaperRevision+=1;wallpaper=nil
        guard launcherBackdrop == .wallpaper else{return}
        if fixture{
            wallpaper=NSImage(size:NSSize(width:1280,height:800),flipped:false){rect in
                NSGradient(starting:.systemIndigo,ending:.systemTeal)?.draw(in:rect,angle:38)
                return true
            };return
        }
        guard let url,url.isFileURL else{return}
        let rev=wallpaperRevision,blur=launcherBlur
        DispatchQueue.global(qos:.utility).async{
            let options=[kCGImageSourceShouldCache:false] as CFDictionary
            guard let source=CGImageSourceCreateWithURL(url as CFURL,options),
                  let cg=CGImageSourceCreateThumbnailAtIndex(source,0,
                  [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                   kCGImageSourceThumbnailMaxPixelSize:2560,kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else{return}
            let prepared=LauncherWallpaperRenderer.prepare(cg,blur:blur,targetSize:targetSize)
            DispatchQueue.main.async{[weak self] in
                guard let self,self.visible,self.page == .launcher,self.wallpaperRevision==rev else{return}
                self.wallpaper=NSImage(cgImage:prepared,size:NSSize(width:CGFloat(prepared.width),height:CGFloat(prepared.height)))
            }
        }
    }
    func addLauncherSource(){
        guard !fixture,launcherSources.count<16 else{return}
        let picker=NSOpenPanel();picker.canChooseDirectories=true;picker.canChooseFiles=false;picker.allowsMultipleSelection=false
        picker.begin{[weak self] result in
            guard result == .OK,let url=picker.url else{return}
            Task{@MainActor [weak self] in
                guard let self else{return}
                let path=url.resolvingSymlinksInPath().standardizedFileURL.path
                guard !self.launcherSources.contains(path),self.launcherSources.count<16 else{return}
                self.launcherSources.append(path);self.catalogRevision+=1;self.lastCatalog = .distantPast;self.loadApps(force:true)
            }
        }
    }
    func removeLauncherSource(_ path:String){
        guard !fixture else{return}
        launcherSources.removeAll{$0==path};catalogRevision+=1;lastCatalog = .distantPast;loadApps(force:true)
    }
    func exportOrganizer(){
        guard !fixture else{return}
        let panel=NSSavePanel();panel.nameFieldStringValue="AtlasPane-Layout.json"
        let snapshot=organizer
        panel.begin{[weak self] result in
            guard result == .OK,let url=panel.url else{return}
            do{
                let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
                try encoder.encode(snapshot).write(to:url,options:.atomic)
                Task{@MainActor [weak self] in self?.message=L("Layout exported.","Макет экспортирован.")}
            }catch{Task{@MainActor [weak self] in self?.message=error.localizedDescription}}
        }
    }
    func importOrganizer(){
        guard !fixture else{return}
        let picker=NSOpenPanel();picker.canChooseDirectories=false;picker.canChooseFiles=true;picker.allowsMultipleSelection=false
        picker.begin{[weak self] result in
            guard result == .OK,let url=picker.url else{return}
            Task{@MainActor [weak self] in
                guard let self else{return}
                do{
                    let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
                    let bytes=try handle.read(upToCount:1_048_577) ?? Data()
                    guard bytes.count<=1_048_576,let layout=try? JSONDecoder().decode(Organizer.self,from:bytes),layout.validForImport else{
                        self.message=L("Invalid or oversized AtlasPane layout.","Некорректный или слишком большой макет AtlasPane.");return
                    }
                    self.persist(self.organizer,key:"organizerBackup")
                    self.organizer=layout;self.message=L("Layout imported. Previous layout backed up.","Макет импортирован. Предыдущий макет сохранён.")
                }catch{self.message=error.localizedDescription}
            }
        }
    }
    func restoreOrganizerBackup(){
        guard !fixture,let d=store.data(forKey:"organizerBackup"),let old=try? JSONDecoder().decode(Organizer.self,from:d),old.validForImport else{
            message=L("No previous layout backup.","Нет резервной копии макета.");return
        }
        persist(organizer,key:"organizerBackup");organizer=old;message=L("Previous layout restored.","Предыдущий макет восстановлен.")
    }
    private func clearPreviewDisplay(){
        if !thumbnails.isEmpty{thumbnails.removeAll()}
        if !staleThumbnailIDs.isEmpty{staleThumbnailIDs.removeAll()}
    }
    func syncCapture(){
        if fixture {
#if ATLAS_SWITCH_QA
            guard qaCaptureTargetPID != nil else{return}
#else
            return
#endif
        }
        capture.stop()
        clearPreviewDisplay()
        if thumbnailOutcome != nil{thumbnailOutcome=nil}
        if !captureEnabled || !screenGranted || switcherStyle != .thumbnails{capture.clearCached()}
        guard visible,page == .windows,switcherStyle == .thumbnails,captureEnabled,screenGranted else{return}
        var entries=filtered
        // Prioritize the selected exact window without additional capture
        // requests or increasing the bounded resident image count.
        if let selected,let index=entries.firstIndex(where:{$0.id==selected}),index>0{
            let first=entries.remove(at:index);entries.insert(first,at:0)
        }
#if ATLAS_SWITCH_QA
        if fixture,let pid=qaCaptureTargetPID{
            entries=entries.filter{$0.app?.processIdentifier==pid && $0.bundleID=="com.zel0th.AtlasPane.QAFocusTarget"}
        }
#endif
        let token=generation
        capture.start(entries,deliver:{[weak self] id,image,expiresAt in
            guard let self,self.visible,self.generation==token,self.page == .windows else{return}
            if let expiresAt{
                let remaining=expiresAt-ProcessInfo.processInfo.systemUptime
                guard remaining>0 else{return}
                self.staleThumbnailIDs.insert(id)
                // The displayed stale image also disappears at its original
                // deadline, even when the panel stays open. Do not retain it
                // or clear an image belonging to a later generation.
                DispatchQueue.main.asyncAfter(deadline:.now()+remaining){[weak self,weak image] in
                    guard let self,let image,self.generation==token,self.thumbnails[id]===image else{return}
                    self.thumbnails.removeValue(forKey:id);self.staleThumbnailIDs.remove(id)
                }
            }
            self.thumbnails[id]=image
        },finish:{[weak self] outcome in
            guard let self,self.visible,self.generation==token,self.page == .windows else{return}
            self.thumbnailOutcome=outcome
            if outcome == .noPermission,!self.fixture{self.refreshPermissions()}
        })
    }
    func beginSwitcherSearch(){
        guard page == .windows,!switcherSearchActive else{return}
        // The controller disarms release before the query/focus changes.
        switcherSearchBegan?();switcherSearchActive=true
    }
    func setSwitcherQuery(_ value:String){
        guard page == .windows else{return}
        beginSwitcherSearch()
        let bounded=String(value.prefix(512))
        guard query != bounded else{return}
        // A later search edit also cancels an Enter buffered during loading.
        switcherSearchBegan?()
        query=bounded
        if loadingWindows{desiredStartOffset=0;pendingSteps=0}
        let rows=filtered
        if !rows.contains(where:{$0.id==selected}){selected=rows.first?.id}
    }
    func leaveSwitcherSearch(){switcherSearchActive=false}
    func moveSwitcherSelection(_ direction:SwitcherArrow){
        guard page == .windows,!loadingWindows else{return}
        let rows=filtered
        let columns=SwitcherGrid.columns(count:rows.count,width:switcherGridWidth,style:switcherStyle,thumbnailPercent:switcherThumbnailPercent)
        if let index=SwitcherSpatialNavigation.index(current:rows.firstIndex(where:{$0.id==selected}),direction:direction,count:rows.count,columns:columns){
            selected=rows[index].id;switcherNavigationRevision &+= 1
        }
    }
    func cycle(_ delta:Int){
        // Buffer the step before computing/filtering/sorting any old catalog.
        // The current generation's completed query applies each step exactly once.
        if loadingWindows {pendingSteps=SwitcherSelection.accumulate(pendingSteps,delta:delta);return}
        let a=filtered
        let current=a.firstIndex(where:{$0.id==selected}) ?? 0
        if let index=SwitcherSelection.index(start:current,steps:delta,count:a.count){selected=a[index].id;switcherNavigationRevision &+= 1}
    }
    func focusSelection(){
        guard !loadingWindows else{return}
        let a=filtered
        if let w=a.first(where:{$0.id==selected}){focus(w)}
    }
    func focus(_ w:WindowEntry){
        if fixture{
#if ATLAS_SWITCH_QA
            qaFocus?(w)
#endif
            return
        }
        guard page != .windows || (!loadingWindows && windows.contains(where:{$0.id==w.id})) else{return}
        if engine.activate(w){if page == .windows{dismissAfterActivation?()}}else{message=L("Couldn't focus this window. Refresh or verify Accessibility.","Не удалось активировать окно. Обновите список или проверьте доступ.")}
    }
    func target()->WindowEntry? {
        // An explicitly selected window which disappeared must not fall back
        // to an unrelated focused window.
        if let selected{return windows.first(where:{$0.id==selected})}
        return engine.focused()
    }
    @discardableResult func move(_ placement:Placement,fromHotkey:Bool=false)->Bool{
        guard !fixture else{return false}
        refreshPermissions()
        guard trusted else{message=missingWindowAccessMessage;return false}
        guard let w=(fromHotkey ? engine.focused():target()) else{
            message=L("No accessible target window. Focus an allowed app's window and try again.","Нет доступного окна. Активируйте окно разрешённого приложения и повторите.");return false
        }
        return report(engine.place(w,placement,gap:gap))
    }
    func moveCustom(){_ = applyCustomFraction(customFrame,fromMenu:false)}
    @discardableResult func applyCustomPreview()->Bool{applyCustomFraction(customPreview,fromMenu:false)}
    @discardableResult func applyWindowPreset(_ id:UUID,fromMenu:Bool)->Bool{
        guard let preset=windowPresets.first(where:{$0.id==id}) else{return false}
        return applyCustomFraction(preset.fraction,fromMenu:fromMenu)
    }
    private func applyCustomFraction(_ fraction:FractionFrame,fromMenu:Bool)->Bool{
        guard !fixture,fraction.valid else{return false}
        refreshPermissions()
        guard trusted else{message=missingWindowAccessMessage;return false}
        guard let w=(fromMenu ? engine.focused():target()) else{message=L("No accessible target window.","Нет доступного окна.");return false}
        return report(engine.custom(w,fraction,gap:gap))
    }
    @discardableResult func report(_ ok:Bool)->Bool{
        message=ok ? L("Window updated.","Окно изменено.") : L("Window could not reach this position. Check app-specific access, full screen or size constraints.","Не удалось разместить окно. Проверьте доступ к этому приложению, полноэкранный режим и ограничения размеров.")
        return ok
    }
    func saveLayout(_ name:String){
        guard !fixture,layouts.count<40,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        let layout=engine.saveLayout(name:name,windows:windows)
        guard !layout.slots.isEmpty else {message=L("No eligible windows to save.","Нет подходящих окон для сохранения.");return}
        layouts.append(layout);message=L("Layout saved.","Раскладка сохранена.")
    }
    func apply(_ layout:SavedLayout) { applySavedLayout(layout.id) }
    // A menu can be used while the settings catalog is closed/empty. Query
    // once on explicit apply, re-check permission and the saved record, then
    // delegate the same exact window/display matching to WindowEngine.
    func applySavedLayout(_ id:UUID,completion:((Bool)->Void)?=nil){
        guard !fixture else{completion?(false);return}
        guard !applyingSavedLayout else{message=L("A layout is already being applied.","Раскладка уже применяется.");completion?(false);return}
        refreshPermissions();guard trusted else{message=missingWindowAccessMessage;completion?(false);return}
        guard let saved=layouts.first(where:{$0.id==id}) else{completion?(false);return}
        applyingSavedLayout=true
        engine.list{[weak self] entries in
            guard let self else{return}
            self.applyingSavedLayout=false
            self.refreshPermissions()
            guard self.trusted,self.layouts.contains(saved) else{
                self.message=self.trusted ? L("Saved layout is no longer available.","Сохранённая раскладка больше недоступна."):self.missingWindowAccessMessage
                completion?(false);return
            }
            let (moved,skipped)=self.engine.applyLayout(saved,entries:entries)
            self.message=L("Moved: \(moved). Skipped: \(skipped).","Размещено: \(moved). Пропущено: \(skipped).")
            completion?(moved>0 && skipped==0)
        }
    }
    func open(_ app:AppEntry){
#if ATLAS_LAUNCHER_QA
        if fixture{qaLauncherActivationID=app.id}
#endif
        guard !fixture,apps.contains(where:{$0.id==app.id}),app.path.hasSuffix(".app"),
              FileManager.default.fileExists(atPath:app.path) else{return}
        let config=NSWorkspace.OpenConfiguration();config.activates=true
        let openingGeneration=generation
        NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:app.path),configuration:config){[weak self] _,error in
            Task{@MainActor [weak self] in
                guard let self else{return}
                let stillOpening=self.visible && self.page == .launcher && self.generation==openingGeneration
                if let error{if stillOpening{self.message=error.localizedDescription}}
                else{self.recordLauncherUse(app);if stillOpening{self.dismissAfterActivation?()}}
            }
        }
    }
    private func recordLauncherUse(_ app:AppEntry){
        guard let counts=LauncherUsageCounter.record(app.id,counts:launcherUsage,valid:Set(apps.map(\.id))) else{return}
        launcherUsage=counts;launcherProjection.invalidate()
        if !fixture{store.set(counts,forKey:"launcherUsage")}
    }
    func moveApp(_ source:String,before target:String){
        _=dropLauncherItem("app:"+source,on:"app:"+target,zone:.before)
    }
    func favorite(_ app:AppEntry){var next=organizer;if next.favorites.contains(app.id){next.favorites.remove(app.id)}else{next.favorites.insert(app.id)};commitLauncherOrganizer(next)}
    func hideApp(_ app:AppEntry){var next=organizer;if next.hidden.contains(app.id){next.hidden.remove(app.id)}else{next.hidden.insert(app.id)};commitLauncherOrganizer(next)}
    func assign(_ app:AppEntry,folder:String){
        let trimmed=folder.trimmingCharacters(in:.whitespacesAndNewlines)
        let destination=trimmed.isEmpty ? nil:LauncherLayoutEdit.normalizedFolderName(String(trimmed.prefix(60)))
        guard trimmed.isEmpty || destination != nil else{return}
        var before=organizer
        if launcherFreePlacement && before.freeSlots==nil{before.freeSlots=[:]}
        let mixed=LauncherProjectionCache.project(apps:apps,organizer:organizer,query:"",folder:nil,
            showHidden:false,searchHidden:false,ordering:.custom,folderPlacement:.mixed)
        let sparse=before.freeSlots.map{_ in mixed}
        guard let next=LauncherLayoutEdit.assignMembership(app.id,to:destination,organizer:before,
                                                           mixedItems:mixed,sparseItems:sparse) else{return}
        commitLauncherOrganizer(next)
        if let selectedFolder,!organizer.folders.values.contains(selectedFolder){self.selectedFolder=nil;query="";resetLauncherPosition()}
    }
    func alias(_ app:AppEntry,name:String){let n=name.trimmingCharacters(in:.whitespacesAndNewlines);var next=organizer;if n.isEmpty{next.aliases.removeValue(forKey:app.id)}else{next.aliases[app.id]=String(n.prefix(80))};commitLauncherOrganizer(next)}
    private static func examplePreview(index:Int,title:String)->NSImage {
        let size=NSSize(width:320,height:200)
        return NSImage(size:size,flipped:false){rect in
            let colors:[NSColor]=[.systemBlue,.systemIndigo,.systemTeal,.systemOrange]
            NSColor.windowBackgroundColor.setFill();NSBezierPath(rect: rect).fill()
            colors[index%colors.count].withAlphaComponent(0.16).setFill()
            NSBezierPath(rect: NSRect(x:0,y:174,width:320,height:26)).fill()
            for x in [10.0,22,34]{NSColor.secondaryLabelColor.withAlphaComponent(0.35).setFill();NSBezierPath(ovalIn:NSRect(x:x,y:184,width:6,height:6)).fill()}
            (title as NSString).draw(at:NSPoint(x:20,y:136),withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.semibold),.foregroundColor:NSColor.labelColor])
            for i in 0..<5 {
                NSColor.secondaryLabelColor.withAlphaComponent(0.16).setFill()
                NSBezierPath(roundedRect:NSRect(x:20,y:111-Double(i)*18,width:220-Double(i%3)*25,height:7),xRadius:3,yRadius:3).fill()
            }
            return true
        }
    }
}

// One bounded decode + blur per launcher opening, not a live 5K effect.
enum LauncherWallpaperRenderer {
    static func prepare(_ image:CGImage,blur:Double,targetSize:CGSize)->CGImage {
        guard blur>0,targetSize.width>0,targetSize.height>0 else{return image}
        let scale=max(targetSize.width/CGFloat(image.width),targetSize.height/CGFloat(image.height))
        guard scale>0 else{return image}
        let input=CIImage(cgImage:image)
        let output=input.clampedToExtent().applyingGaussianBlur(sigma:blur/Double(scale)).cropped(to:input.extent)
        let context=CIContext(options:[.cacheIntermediates:false])
        return context.createCGImage(output,from:input.extent) ?? image
    }
}
