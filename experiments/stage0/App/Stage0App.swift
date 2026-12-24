import CoreText
import SwiftUI
import UserNotifications
import WebKit

@main struct Stage0App: App {
    @StateObject private var probe = Probe.shared
    @State private var fonts: FontProbe?
    init() { UNUserNotificationCenter.current().delegate = Probe.shared }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 24) {
                Text(probe.status).accessibilityIdentifier("status")
                if probe.authorized { Text("notifications allowed").accessibilityIdentifier("authorized") }
                Button("Capacity") { Task { await probe.capacity() } }
                Button("Deliver") { Task { await probe.deliver() } }
                Button("Collect") { Task { await probe.collect("background") } }
                Button("Fonts") { fonts = FontProbe(); fonts?.run() }
            }
            .task { if CommandLine.arguments.contains("-collectOnLaunch") { await probe.collect("terminated") } }
        }
    }
}

/// Compares native text widths with WebKit's for the weights the design uses.
final class FontProbe: NSObject, WKNavigationDelegate {
    let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    let samples: [(String, CGFloat)] = [("mnesa", 26), ("Reminders", 20), ("Drink water", 16), ("00:14:30", 51)]
    let weights = [300, 350, 400, 500, 550, 600]

    func run() { web.navigationDelegate = self; web.loadHTMLString("<body></body>", baseURL: nil) }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        let js = """
        (function(){const o={};for(const [t,s] of [["mnesa",26],["Reminders",20],["Drink water",16],["00:14:30",51]])for(const g of [300,350,400,500,550,600]){
        const e=document.createElement('span');e.textContent=t;e.style.cssText=`position:absolute;white-space:nowrap;font-family:-apple-system;font-size:${s}px;font-weight:${g}`;
        document.body.append(e);o[t+'@'+g]=e.getBoundingClientRect().width}return JSON.stringify(o)})()
        """
        web.evaluateJavaScript(js) { value, error in
            var native: [String: CGFloat] = [:]
            for (text, size) in self.samples {
                for weight in self.weights {
                    let base = UIFont.systemFont(ofSize: size)
                    let wght = 0x7767_6874
                    let d = base.fontDescriptor.addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: weight]])
                    native["\(text)@\(weight)"] = (text as NSString).size(withAttributes: [.font: UIFont(descriptor: d, size: size)]).width
                }
            }
            let webObj = (value as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? String(describing: error)
            let out: [String: Any] = ["webkit": webObj, "native": native]
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try! JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]).write(to: dir.appendingPathComponent("fonts.json"))
            Probe.shared.status = "fonts done"
        }
    }
}
