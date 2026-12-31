import MnesaCore
import SwiftUI
import WebKit
import XCTest
@testable import Mnesa

/// Draws the unchanged prototype and the app in the same window, with the same data and time, and saves both.
@MainActor
final class ParityTests: XCTestCase {
    struct Scene {
        var name: String
        /// Run in the prototype. Nil for screens it does not have.
        var web: String?
        var allSizes = false
        var typeSize = DynamicTypeSize.large
        var isLight = false
        var setUp: (AppModel) -> Void
    }

    static let long = "A very long reminder title that needs to truncate somewhere on it"
    static let longMessage = "Look away from your screen, let your shoulders drop, breathe slowly for a while and only then go back to what you were doing before this arrived."

    func editor(_ model: AppModel, _ index: Int?, _ change: (inout ReminderDraft) -> Void = { _ in }) {
        model.openEditor(index.map { model.reminders[$0].id })
        if index == nil {
            // The prototype starts at 30 minutes.
            model.draft.intervalCount = 30
            model.draft.intervalUnit = .minutes
        }
        change(&model.draft)
    }

    var scenes: [Scene] {
        let scroll = "document.querySelector('.main').scrollTop=9999;", sheetEnd = "$('sheet').scrollTop=9999;"
        let event: (String, String, AlertStyle, HistoryEvent.State) -> HistoryEvent = {
            HistoryEvent(reminderID: UUID(), title: $0, message: $1, alert: $2, date: Samples.now, state: $3)
        }
        return [
            Scene(name: "home", web: "", allSizes: true) { _ in },
            Scene(name: "home-end", web: scroll, allSizes: true) { _ in },
            Scene(name: "filter-active", web: "filter='Active';render()") { $0.filter = .active },
            Scene(name: "filter-paused", web: "filter='Paused';render()") { $0.filter = .paused },
            Scene(name: "filter-ended-empty", web: "filter='Ended';render()") { $0.filter = .ended },
            Scene(name: "sort-name", web: "sortMode=1;render()") { $0.sort = .name },
            Scene(name: "all-quiet", web: "items.forEach(r=>r.paused=true);render()") { m in for i in m.reminders.indices { m.reminders[i].isPaused = true } },
            Scene(name: "empty", web: "items=[];render()", allSizes: true) { $0.reminders = [] },
            Scene(name: "ended", web: "items.forEach(r=>{r.dur=1;r.end=Date.now()-1000});render()") { m in for i in m.reminders.indices { m.reminders[i].endsAt = Samples.now.addingTimeInterval(-1) } },
            Scene(name: "one", web: "items=items.slice(0,1);render()") { $0.reminders = [$0.reminders[0]] },
            Scene(name: "long", web: "items[0].title='\(Self.long)';items[0].next=Date.now()+3*86400000;items[1].paused=items[2].paused=true;items[1].end+=3*86400000;render()") { m in
                m.reminders[0].title = Self.long
                m.reminders[0].nextDue = Samples.now.addingTimeInterval(3 * 86_400)
                m.reminders[1].isPaused = true; m.reminders[2].isPaused = true
                m.reminders[1].endsAt! += 3 * 86_400
            },
            Scene(name: "new", web: "edit()", allSizes: true) { [self] in editor($0, nil) },
            Scene(name: "new-duration", web: "edit();draft.dur=8;paintDuration();" + sheetEnd, allSizes: true) { [self] in editor($0, nil) { $0.hasDuration = true } },
            Scene(name: "edit", web: "edit(3)", allSizes: true) { [self] in editor($0, 2) },
            Scene(name: "edit-end", web: "edit(3);" + sheetEnd) { [self] in editor($0, 2) },
            Scene(name: "edit-long", web: "edit(3);$('title').value='\(Self.long)';$('message').value='\(Self.longMessage)'") { [self] in
                editor($0, 2) { $0.title = Self.long; $0.message = Self.longMessage }
            },
            Scene(name: "edit-paused", web: "edit(4);$('num').value=2;hint()") { [self] in editor($0, 3) { $0.intervalCount = 2 } },
            Scene(name: "style-alert", web: "edit();draft.alert='Alert';paintAlerts()") { [self] in editor($0, nil) { $0.alert = .alert } },
            Scene(name: "style-silent", web: "edit();draft.alert='Silent';paintAlerts()") { [self] in editor($0, nil) { $0.alert = .silent } },
            Scene(name: "error", web: "edit();saveReminder();" + sheetEnd) { [self] in editor($0, nil); $0.editorError = ReminderDraft.Problem.missingTitle.message },
            Scene(name: "preview", web: "edit();testAlert()", allSizes: true) { [self] in editor($0, nil); $0.alerts.add(InAppAlert(previewing: $0.draft)) },
            Scene(name: "banner", web: "notify(items[0])") { $0.alerts.add(InAppAlert($0.reminders[0])) },
            Scene(name: "banner-alert-long", web: "notify({...items[1],title:'\(Self.long)',message:'\(Self.longMessage)'})") { m in
                m.reminders[1].title = Self.long; m.reminders[1].message = Self.longMessage
                m.alerts.add(InAppAlert(m.reminders[1]))
                m.reminders[1].title = "Stand & stretch"
            },
            Scene(name: "delete", web: "edit(3);confirmDelete()", allSizes: true) { $0.sheet = .delete($0.reminders[2].id) },
            Scene(name: "settings", web: "for(let i=0;i<4;i++)historyLog.push({});settings()", allSizes: true) { m in
                m.notificationsAllowed = true
                m.history = (0..<4).map { _ in event("", "", .banner, .observed) }
                m.sheet = .settings
            },
            Scene(name: "history", web: "historyLog=[{...items[0],at:Date.now(),test:true},{...items[1],at:Date.now()},{...items[3],at:Date.now()}];showHistory()") { m in
                m.history = [event("Drink water", "Take a moment to hydrate.", .banner, .preview),
                             event("Stand & stretch", "Get up and move around for a minute.", .alert, .observed),
                             event("Read a chapter", "Pick up where you left off.", .silent, .observed)]
                m.sheet = .history
            },
            Scene(name: "history-empty", web: "showHistory()") { $0.sheet = .history },
            Scene(name: "clock-24", web: "twentyFour=true;render()") { $0.uses24Hour = true },
            // Screens the prototype does not have.
            Scene(name: "settings-denied") { $0.sheet = .settings },
            Scene(name: "settings-limited") { m in
                m.notificationsAllowed = true
                m.coverage[m.reminders[0].id] = .limited(through: Samples.now.addingTimeInterval(86_400))
                m.sheet = .settings
            },
            Scene(name: "edit-limited") { [self] m in
                m.coverage[m.reminders[2].id] = .limited(through: Samples.now.addingTimeInterval(86_400))
                editor(m, 2)
            },
            Scene(name: "choice") { m in
                var paused = Samples.all[0]
                paused.interval = Span(7, .minutes)
                paused.nextDue = Samples.now.addingTimeInterval(180)
                guard case .needsChoice(let choice) = SchedulePlanner().plan(paused, now: Samples.now, slotsUsedByOthers: 3) else { return XCTFail("no choice") }
                m.sheet = .choice(.toggle(paused.id), choice)
            },
            Scene(name: "schedule-failed") { [self] in editor($0, 2); $0.editorError = EngineError.couldNotSchedule.message },
            Scene(name: "down-time-end", allSizes: true) { [self] in editor($0, nil) { $0.hasQuiet = true; $0.hasDuration = true; $0.durationCount = 36; $0.intervalCount = 1; $0.intervalUnit = .hours } },
            Scene(name: "down-time-edit-end") { [self] in editor($0, 1) { $0.hasQuiet = true } },
            Scene(name: "large-down-time-end", typeSize: .accessibility3) { [self] in editor($0, 1) { $0.hasQuiet = true } },
            Scene(name: "start") { $0.openEditor(nil) },
            Scene(name: "minutes") { $0.openEditor(nil); $0.draft.intervalCount = 5; $0.draft.intervalUnit = .minutes },
            Scene(name: "extended") { m in
                var long = Samples.all[0]
                long.interval = Span(7, .minutes)
                long.quiet = QuietHours(start: 1380, end: 420)
                guard case .needsChoice(let choice) = SchedulePlanner().plan(long, now: Samples.now, slotsUsedByOthers: 3) else { return XCTFail("no choice") }
                m.sheet = .choice(.toggle(long.id), choice)
            },
            Scene(name: "clear-history") { $0.sheet = .clearHistory },
            Scene(name: "light-home", isLight: true) { $0.reminders[2].isPaused = true },
            Scene(name: "light-empty", isLight: true) { $0.reminders = [] },
            Scene(name: "light-new", isLight: true) { $0.openEditor(nil) },
            Scene(name: "light-edit-end", isLight: true) { [self] in editor($0, 1) { $0.hasQuiet = true }; $0.editorError = ReminderDraft.Problem.missingTitle.message },
            Scene(name: "light-settings", isLight: true) { $0.appearance = .light; $0.sheet = .settings },
            Scene(name: "light-history", isLight: true) { m in
                m.history = [event("Drink water", "Take a moment to hydrate.", .banner, .preview), event("Read a chapter", "Pick up where you left off.", .silent, .observed)]
                m.sheet = .history
            },
            Scene(name: "light-clear-history", isLight: true) { $0.sheet = .clearHistory },
            Scene(name: "light-banner", isLight: true) { $0.alerts.add(InAppAlert($0.reminders[0])) },
            Scene(name: "large-home", typeSize: .accessibility3) { _ in },
            Scene(name: "large-home-end", typeSize: .accessibility3) { _ in },
            Scene(name: "large-editor", typeSize: .accessibility3) { [self] in editor($0, 2) },
            Scene(name: "large-editor-end", typeSize: .accessibility3) { [self] in editor($0, 2) },
            Scene(name: "large-settings", typeSize: .accessibility3) { $0.sheet = .settings },
            Scene(name: "large-banner", typeSize: .accessibility3) { $0.alerts.add(InAppAlert($0.reminders[0])) },
        ]
    }

    /// One browser view, loaded afresh for every screen. Starting a new one each time is slow on the build machines.
    private var browser: UIViewController?
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let output = root.appending(path: "ios/build/parity")

    func testCompare393() async throws { try await capture(CGSize(width: 393, height: 852)) }
    func testCompare375() async throws { try await capture(CGSize(width: 375, height: 667)) }
    func testCompare430() async throws { try await capture(CGSize(width: 430, height: 932)) }

    private func capture(_ size: CGSize) async throws {
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        UIView.setAnimationsEnabled(false)
        let folder = Self.output.appending(path: "\(Int(size.width))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let window = UIWindow(windowScene: windowScene)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .dark
        window.isHidden = false
        // The browser engine draws nothing useful the first time.
        _ = try await prototype(size, in: window, "")
        try await Task.sleep(for: .seconds(3))
        var boxes: [String: Any] = [:]
        for scene in scenes where scene.allSizes || size.width == 393 {
            if let script = scene.web {
                let web = try await prototype(size, in: window, script)
                boxes[scene.name] = try await web.evaluateJavaScript(Self.measure)
                try await save(window, folder.appending(path: "\(scene.name)-web.png"))
            }
            try await native(size, in: window, scene)
            try await save(window, folder.appending(path: "\(scene.name)-app.png"))
            print("captured \(Int(size.width)) \(scene.name)", Date())
        }
        try JSONSerialization.data(withJSONObject: boxes, options: .sortedKeys).write(to: folder.appending(path: "boxes.json"))
        window.isHidden = true
    }

    private func save(_ window: UIWindow, _ url: URL) async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: url)
    }

    // MARK: Prototype

    private static let measure = """
    (()=>{const o=[];for(const e of document.querySelectorAll('.phone *')){const r=e.getBoundingClientRect();if(!r.width||e.closest('svg')&&e.tagName!=='svg')continue;
    o.push([(e.id?'#'+e.id:'')+(e.className.baseVal??e.className?'.'+(e.className.baseVal??e.className):e.tagName),+r.x.toFixed(2),+r.y.toFixed(2),+r.width.toFixed(2),+r.height.toFixed(2)])}return o})()
    """

    private func prototype(_ size: CGSize, in window: UIWindow, _ script: String) async throws -> WKWebView {
        let controller = browser ?? Self.makeBrowser(size)
        browser = controller
        let web = try XCTUnwrap(controller.view.subviews.first as? WKWebView)
        window.rootViewController = controller
        // Tells the page that is leaving apart from the one that is loading.
        _ = try? await web.evaluateJavaScript("window.leaving=1;0")
        web.loadFileURL(Self.root.appending(path: "Mnesa-Prototype.html"), allowingReadAccessTo: Self.root)
        let ready = "!window.leaving&&typeof showHistory==='function'&&!!document.querySelector('.card')?.offsetWidth"
        var isReady = false
        let deadline = Date().addingTimeInterval(60)
        while !isReady, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
            isReady = (try? await web.evaluateJavaScript(ready)) as? Bool == true
        }
        XCTAssertTrue(isReady, "The prototype did not load")
        // Wait until the change has really been drawn.
        let mark = ";window.drawn=0;requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(()=>{window.drawn=1})));0"
        _ = try await web.evaluateJavaScript(script + mark)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(50))
            if (try? await web.evaluateJavaScript("window.drawn")) as? Int == 1 { break }
        }
        try await Task.sleep(for: .milliseconds(500))
        return web
    }

    private static func makeBrowser(_ size: CGSize) -> UIViewController {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let now = Samples.now.timeIntervalSince1970 * 1000
        // Nothing saved from the last screen, a frozen clock, finished animations, and nothing else changed.
        let freeze = """
        localStorage.clear();
        const RealDate=Date;Date=class extends RealDate{constructor(...a){a.length?super(...a):super(\(now))}static now(){return \(now)}};
        document.addEventListener('DOMContentLoaded',()=>{const s=document.createElement('style');s.textContent='*{animation:none!important;transition:none!important}';document.head.append(s)});
        """
        configuration.userContentController.addUserScript(WKUserScript(source: freeze, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        web.scrollView.contentInsetAdjustmentBehavior = .never
        let controller = UIViewController()
        controller.view.addSubview(web)
        return controller
    }

    // MARK: App

    private func native(_ size: CGSize, in window: UIWindow, _ scene: Scene) async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let engine = ReminderEngine(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), gateway: NoNotifications())
        let model = AppModel(engine: engine, defaults: defaults, clock: { Samples.now })
        model.reminders = Samples.all
        scene.setUp(model)
        model.updateList()
        // The prototype's mock status bar is 51 points tall.
        let view = RootView(insets: EdgeInsets(top: 51, leading: 0, bottom: 34, trailing: 0))
            .environment(model)
            .environment(\.dynamicTypeSize, scene.typeSize)
        window.overrideUserInterfaceStyle = scene.isLight ? .light : .dark
        let controller = UIHostingController(rootView: view)
        controller.safeAreaRegions = []
        window.rootViewController = controller
        try await Task.sleep(for: .milliseconds(600))
        if scene.name.hasSuffix("-end") || ["new-duration", "error"].contains(scene.name) {
            let scrolls = Self.scrollViews(controller.view)
            if let scroll = scene.name.contains("home") ? scrolls.first : scrolls.last {
                scroll.contentOffset.y = max(0, scroll.contentSize.height - scroll.bounds.height)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func scrollViews(_ view: UIView) -> [UIScrollView] {
        view.subviews.flatMap { ($0 is UITextView ? [] : [$0 as? UIScrollView].compactMap { $0 }) + scrollViews($0) }
    }
}
