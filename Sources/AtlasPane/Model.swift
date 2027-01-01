import AppKit
import CoreImage
import CoreGraphics
import ImageIO
import ServiceManagement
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
    @Published private(set) var thumbnailOutcome:ThumbnailOutcome?
    private var launcherProjection=LauncherProjectionCache()
    private var freeGridCache:(padding:Int,showHidden:Bool,cells:[LauncherGridCell])?
    @Published var apps:[AppEntry]=[]{didSet{launcherProjection.invalidate();freeGridCache=nil}}
    @Published var organizer=Organizer(){didSet{launcherProjection.invalidate();freeGridCache=nil;persist(organizer,key:"organizer")}}
    @Published var layouts:[SavedLayout]=[]{didSet{persist(layouts,key:"layouts")}}
    @Published var query=""
    @Published var selectedFolder:String?=nil
    @Published private(set) var showHidden=false
    // Hidden browsing is transient and always uses the same fullscreen surface.
    var launcherIsFullscreen:Bool{launcherFullscreen || showHidden}
    var launcherHiddenChanged:(()->Void)?
    @Published var trusted=false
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
    @Published var excluded=""
    @Published var captureEnabled=true{didSet{saveSettings();syncCapture()}}
    @Published var dragEnabled=false{didSet{saveSettings();if !fixture{drag.configure(enabled:dragEnabled)}}}
    @Published var keysEnabled=true{didSet{saveSettings();settingsChanged?()}}
    @Published var switcherShortcut:SwitcherShortcut = .option{didSet{saveSettings();if !refreshPermissions(){settingsChanged?()}}}
    @Published var holdToSwitch=true{didSet{saveSettings()}}
    @Published var gap:Double=8{didSet{saveSettings();drag.gap=gap}}
    @Published var switcherStyle:SwitcherStyle = .thumbnails{didSet{saveSettings();syncCapture()}}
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
    @Published var launcherF4=false{didSet{saveSettings();settingsChanged?()}}
    @Published var launcherSources:[String]=[]{didSet{persist(launcherSources,key:"launcherSources")}}
    @Published var launcherDismissBlank=true{didSet{saveSettings()}}
    @Published var columns=7{didSet{saveSettings()}}
    @Published var shortcutConflicts=0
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
        captureEnabled=store.object(forKey:"capture") as? Bool ?? true
        dragEnabled=store.bool(forKey:"drag")
        keysEnabled=store.object(forKey:"keys") as? Bool ?? true
        switcherShortcut=SwitcherShortcut.load(raw:store.string(forKey:"switcherShortcut"),legacyAlternative:store.bool(forKey:"alternateKeys"))
        holdToSwitch=store.object(forKey:"holdToSwitch") as? Bool ?? true
        gap=min(max(store.object(forKey:"gap") as? Double ?? 8,0),40)
        columns=min(max(store.object(forKey:"columns") as? Int ?? 7,4),10)
        excluded=store.string(forKey:"excluded") ?? ""
        switcherStyle=SwitcherStyle(rawValue:store.string(forKey:"switcherStyle") ?? "") ?? .thumbnails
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
        store.set(excluded,forKey:"excluded");store.set(compact,forKey:"compact");store.set(showMinimized,forKey:"showMinimized")
        store.set(showHiddenWindows,forKey:"showHiddenWindows");store.set(showFullscreenWindows,forKey:"showFullscreenWindows");store.set(switcherOrder.rawValue,forKey:"switcherOrder")
    }
    // Read the live process preflights, never persisted permission flags.
    // Event-driven, and return true only if keyboard registration was refreshed;
    // a screen-only change must not recreate unrelated global monitors.
    @discardableResult func refreshPermissions()->Bool {
        guard !fixture else{return false}
        let ax=WindowEngine.trusted, screen=CGPreflightScreenCaptureAccess()
        let input=switcherShortcut == .command ? CGPreflightListenEventAccess():false
        return applyPermissionPreflights(ax:ax,screen:screen,input:input)
    }
    @discardableResult private func applyPermissionPreflights(ax:Bool,screen:Bool,input:Bool)->Bool {
        let changed=ax != trusted || input != inputGranted
        let screenChanged=screen != screenGranted
        // Refresh an earlier permission message only while it is still the
        // message on screen; do not overwrite unrelated errors or user actions.
        let priorKind=(changed || screenChanged) ? permissionMessageKind:nil
        let priorDetail=priorKind.map{permissionDetail($0)}
        if ax != trusted {
            trusted=ax
            if !fixture{drag.configure(enabled:dragEnabled)}
        }
        if screenChanged {
            screenGranted=screen
            if !fixture {
                if !screen{capture.stop();thumbnails.removeAll()}
                else if visible,page == .windows{syncCapture()}
            }
        }
        if input != inputGranted{inputGranted=input}
        if changed{settingsChanged?()}
        if let priorKind,let priorDetail,message==priorDetail{
            let updated=permissionDetail(priorKind)
            if updated != message{message=updated}
        }
        return changed
    }
    func checkPermissions(){
        let changed=refreshPermissions()
        if !changed,switcherShortcut == .command,!commandTabReady {settingsChanged?()}
        if trusted,visible,(page == .windows || (page == .settings && preferenceSection == .layouts)){loadWindows()}
        if !fixture {
            let axMessage=trusted ? L("Accessibility verified. Individual apps may still deny access.","Универсальный доступ подтверждён. Отдельные приложения могут запрещать управление.") : missingWindowAccessMessage
            message=axMessage+" "+screenAccessDetail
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
    private var axPrivacyPane:String {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
            ? L("System & App Protection Override / Accessibility","Защита системы и приложений / Универсальный доступ")
            : L("Accessibility","Универсальный доступ")
    }
    var missingWindowAccessMessage:String {
        L("Global Accessibility for this process is not confirmed. Open Privacy & Security ("+axPrivacyPane+"), check the current AtlasPane app, and allow only the access you need. Per-app access may not enable all window features.","Общий универсальный доступ для текущего процесса не подтверждён. Проверьте текущий AtlasPane в разделе «Конфиденциальность и безопасность» ("+axPrivacyPane+"). Разрешайте только необходимый доступ: доступ к отдельным приложениям может не включать все функции окон.")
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
        permissionRequests.canRequest(kind,granted:permissionGranted(kind))
    }
    private func permissionDetail(_ kind:PrivacyPermission)->String {
        switch kind {
        case .accessibility:return trusted ? L("Accessibility verified. Individual apps may still deny access.","Универсальный доступ подтверждён. Отдельные приложения могут запрещать управление.") : missingWindowAccessMessage
        case .screenCapture:return screenAccessDetail
        case .inputMonitoring:return inputGranted
            ? L("Input Monitoring verified for this process.","Мониторинг ввода подтверждён для текущего процесса.")
            : L("Input Monitoring is optional for Command-Tab. Check the current installed app in Privacy & Security if already allowed.","Мониторинг ввода нужен только для необязательного ⌘Tab. Если доступ уже разрешён, проверьте текущую установленную программу в разделе «Конфиденциальность и безопасность».")
        }
    }
    private func routePermissionAction(_ kind:PrivacyPermission,_ intent:PermissionIntent)->PermissionRoute {
        var gate=permissionRequests
        let route=gate.route(kind,intent:intent,granted:permissionGranted(kind))
        if gate != permissionRequests{permissionRequests=gate}
        return route
    }
    private func showPermissionDetail(_ kind:PrivacyPermission){
        permissionMessageKind=kind
        message=permissionDetail(kind)
    }
    private func performPermissionAction(_ kind:PrivacyPermission,_ intent:PermissionIntent){
        guard !fixture,kind != .inputMonitoring || switcherShortcut == .command else{return}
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
        let saved=(trusted,screenGranted,inputGranted,permissionRequests)
        defer{trusted=saved.0;screenGranted=saved.1;inputGranted=saved.2;permissionRequests=saved.3}
        permissionRequests=PermissionRequestGate()
        applyPermissionPreflights(ax:false,screen:false,input:false)
        guard PrivacyPermission.allCases.allSatisfy({canRequest($0)}) else{return false}
        applyPermissionPreflights(ax:true,screen:true,input:true)
        guard trusted,screenGranted,inputGranted,
              PrivacyPermission.allCases.allSatisfy({!canRequest($0)}),
              routePermissionAction(.accessibility,.request) == .none,
              routePermissionAction(.accessibility,.settings) == .settings else{return false}
        applyPermissionPreflights(ax:false,screen:false,input:false)
        guard !trusted,!screenGranted,!inputGranted,
              routePermissionAction(.accessibility,.request) == .nativeRequest,
              routePermissionAction(.accessibility,.request) == .none,
              routePermissionAction(.accessibility,.settings) == .settings,
              !canRequest(.accessibility),canRequest(.screenCapture),canRequest(.inputMonitoring) else{return false}
        return true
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
    var filtered:[WindowEntry] {
        let deny=excluded.split(separator:",").map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        let visibility=SwitcherVisibility(minimized:showMinimized,hidden:showHiddenWindows,fullscreen:showFullscreenWindows)
        let result=windows.filter{w in
            visibility.includes(minimized:w.minimized,hidden:w.hidden,fullscreen:w.fullscreen) &&
            !deny.contains(where:{w.bundleID.caseInsensitiveCompare($0) == .orderedSame || w.appName.caseInsensitiveCompare($0) == .orderedSame}) &&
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
    func setHiddenLauncher(_ hidden:Bool){
        guard showHidden != hidden,visible,page == .launcher else{return}
        let wasFullscreen=launcherIsFullscreen
        selectedFolder=nil;query="";resetLauncherPosition()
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
        organizer=next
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
                newFolderName:L("New Folder","Новая папка"),slots:slots,mixedItems:mixed,sparseItems:sparse) else{return false}
        // Reconciliation happens only after a real accepted root edit; merely
        // selecting an automatic or folders-first view leaves saved gaps intact.
        organizer=next
        if launcherOrdering != .custom{launcherOrdering = .custom}
        return true
    }
    var folderNames:[String]{Array(Set(organizer.folders.values)).sorted()}
    func show(_ p:Page,hotkey:Bool=false,reverse:Bool=false){
        if p != .launcher && page == .launcher {
            if showHidden{showHidden=false;selectedFolder=nil;resetLauncherPosition()}
            launcherProjection.invalidate();freeGridCache=nil
            if visible {launcherLastClosed=Date()}
            wallpaperRevision+=1;wallpaper=nil
        }
        if p == .launcher && (!visible || page != .launcher) &&
            launcherResumePolicy.resets(lastClosed:launcherLastClosed,now:Date()) {
            selectedFolder=nil;resetLauncherPosition()
        }
        if p != .windows && page == .windows {capture.stop();thumbnails.removeAll()}
        visible=true
        generation+=1
        page=p;query="";message="";refreshPermissions()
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
        query="";message=""
        if fixture{return}
        switch page{
        case .windows,.layout:loadWindows()
        case .launcher:capture.stop();thumbnails.removeAll();loadApps()
        case .settings:capture.stop();thumbnails.removeAll()
        }
    }
    func closePanel(){
        launcherProjection.invalidate();freeGridCache=nil
        if visible && page == .launcher {launcherLastClosed=Date()}
        if showHidden{showHidden=false;selectedFolder=nil;resetLauncherPosition()}
        visible=false;generation+=1;capture.stop();wallpaperRevision+=1;wallpaper=nil
        if !fixture{thumbnails.removeAll();windows.removeAll();selected=nil;icons.clear()}
        query="";pendingSteps=0
    }
    func loadWindows(){
        guard !fixture,visible else{return}
        refreshPermissions();guard trusted else{windows=[];selected=nil;capture.stop();thumbnails.removeAll();return}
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
    func syncCapture(){
        if fixture {
#if ATLAS_SWITCH_QA
            guard qaCaptureTargetPID != nil else{return}
#else
            return
#endif
        }
        capture.stop()
        if !thumbnails.isEmpty{thumbnails.removeAll()}
        if thumbnailOutcome != nil{thumbnailOutcome=nil}
        guard visible,page == .windows,switcherStyle == .thumbnails,captureEnabled,screenGranted else{return}
        var entries=filtered
#if ATLAS_SWITCH_QA
        if fixture,let pid=qaCaptureTargetPID{
            entries=entries.filter{$0.app?.processIdentifier==pid && $0.bundleID=="com.zel0th.AtlasPane.QAFocusTarget"}
        }
#endif
        let token=generation
        capture.start(entries,deliver:{[weak self] id,image in
            guard let self,self.visible,self.generation==token,self.page == .windows else{return}
            self.thumbnails[id]=image
        },finish:{[weak self] outcome in
            guard let self,self.visible,self.generation==token,self.page == .windows else{return}
            self.thumbnailOutcome=outcome
            if outcome == .noPermission,!self.fixture{self.refreshPermissions()}
        })
    }
    func cycle(_ delta:Int){
        // Buffer the step before computing/filtering/sorting any old catalog.
        // The current generation's completed query applies each step exactly once.
        if loadingWindows {pendingSteps=SwitcherSelection.accumulate(pendingSteps,delta:delta);return}
        let a=filtered
        let current=a.firstIndex(where:{$0.id==selected}) ?? 0
        if let index=SwitcherSelection.index(start:current,steps:delta,count:a.count){selected=a[index].id}
    }
    func focusSelection(){
        guard !loadingWindows else{return}
        let a=filtered
        if let w=a.first(where:{$0.id==selected}) ?? a.first{focus(w)}
    }
    func focus(_ w:WindowEntry){
        if fixture{
#if ATLAS_SWITCH_QA
            qaFocus?(w)
#endif
            return
        }
        guard page != .windows || (!loadingWindows && windows.contains(where:{$0.id==w.id})) else{return}
        if engine.activate(w){dismissAfterActivation?()}else{message=L("Couldn't focus this window. Refresh or verify Accessibility.","Не удалось активировать окно. Обновите список или проверьте доступ.")}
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
    func moveCustom(){
        guard !fixture else{return}
        refreshPermissions()
        guard trusted else{message=missingWindowAccessMessage;return}
        guard let w=target() else{message=L("No accessible target window.","Нет доступного окна.");return}
        report(engine.custom(w,.init(x:customX,y:customY,width:customW,height:customH),gap:gap))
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
    func apply(_ layout:SavedLayout) {
        guard !fixture else{return}
        refreshPermissions();guard trusted else{message=missingWindowAccessMessage;return}
        let (moved,skipped)=engine.applyLayout(layout,entries:windows)
        message=L("Moved: \(moved). Skipped: \(skipped).","Размещено: \(moved). Пропущено: \(skipped).")
    }
    func open(_ app:AppEntry){
        guard !fixture,apps.contains(where:{$0.id==app.id}),app.path.hasSuffix(".app"),
              FileManager.default.fileExists(atPath:app.path) else{return}
        let config=NSWorkspace.OpenConfiguration();config.activates=true
        NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:app.path),configuration:config){[weak self] _,error in
            Task{@MainActor [weak self] in
                if let error{self?.message=error.localizedDescription}else{self?.recordLauncherUse(app);self?.dismissAfterActivation?()}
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
    func favorite(_ app:AppEntry){if organizer.favorites.contains(app.id){organizer.favorites.remove(app.id)}else{organizer.favorites.insert(app.id)}}
    func hideApp(_ app:AppEntry){if organizer.hidden.contains(app.id){organizer.hidden.remove(app.id)}else{organizer.hidden.insert(app.id)}}
    func assign(_ app:AppEntry,folder:String){let n=folder.trimmingCharacters(in:.whitespacesAndNewlines);if n.isEmpty{organizer.folders.removeValue(forKey:app.id)}else{organizer.folders[app.id]=String(n.prefix(60))}}
    func alias(_ app:AppEntry,name:String){let n=name.trimmingCharacters(in:.whitespacesAndNewlines);if n.isEmpty{organizer.aliases.removeValue(forKey:app.id)}else{organizer.aliases[app.id]=String(n.prefix(80))}}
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
