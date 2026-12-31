import UIKit
import WebKit
import CoreLocation

/// Full-screen WKWebView wrapper for the SmartCarEV web app (login-only on iOS).
/// Mirrors the Android WebView wrapper: loads app.smartcarev.com, native geolocation
/// bridge (phone GPS first), external links open outside, pull-to-refresh, offline page,
/// and an `AppBridge` JS object matching the web app's existing hooks.
final class WebViewController: UIViewController {

    // The web app. `platform=ios` lets the site hide signup/payment links (Apple 3.1.1).
    private let homeURL = URL(string: "https://app.smartcarev.com/m/?platform=ios")!
    private let appHost = "app.smartcarev.com"

    private var webView: WKWebView!
    private let progress = UIProgressView(progressViewStyle: .bar)
    private let refresh = UIRefreshControl()

    // Native geolocation bridge state
    private let locationManager = CLLocationManager()
    private var pendingCurrent: [Int] = []       // one-shot getCurrentPosition ids
    private var watchers = Set<Int>()            // watchPosition ids
    private var lastLocation: CLLocation?

    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    // MARK: - Lifecycle

    override func loadView() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .default()

        let ucc = WKUserContentController()
        ucc.add(ScriptMessageProxy(self), name: "scev")
        ucc.addUserScript(WKUserScript(source: bridgeScript(),
                                       injectionTime: .atDocumentStart,
                                       forMainFrameOnly: false))
        config.userContentController = ucc

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.913, green: 0.937, blue: 0.964, alpha: 1) // #E9EFF6
        self.view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // progress bar pinned to top safe area
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.progressTintColor = UIColor(red: 0.043, green: 0.239, blue: 0.569, alpha: 1) // #0B3D91
        progress.trackTintColor = .clear
        view.addSubview(progress)
        NSLayoutConstraint.activate([
            progress.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progress.heightAnchor.constraint(equalToConstant: 2.5)
        ])
        webView.addObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress), options: .new, context: nil)

        // pull-to-refresh
        refresh.addTarget(self, action: #selector(reloadPage), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        // location
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }

        load(homeURL)
    }

    deinit {
        webView?.removeObserver(self, forKeyPath: #keyPath(WKWebView.estimatedProgress))
    }

    // MARK: - Loading

    private func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    @objc private func reloadPage() {
        if webView.url != nil { webView.reload() } else { load(homeURL) }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if keyPath == #keyPath(WKWebView.estimatedProgress) {
            let p = Float(webView.estimatedProgress)
            progress.setProgress(p, animated: true)
            progress.isHidden = p >= 1.0
            if p >= 1.0 { progress.setProgress(0, animated: false) }
        }
    }

    private func showOffline() {
        let retry = homeURL.absoluteString
        let html = """
        <!doctype html><html dir="rtl" lang="he"><head><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"></head>
        <body style="background:#05070D;color:#fff;font-family:-apple-system,system-ui,sans-serif;display:flex;flex-direction:column;align-items:center;justify-content:center;height:100vh;margin:0;text-align:center;padding:0 24px">
          <div style="font-size:20px;font-weight:700">אין חיבור לאינטרנט</div>
          <div style="color:#C9CED6;margin-top:8px">בדקו את החיבור ונסו שוב</div>
          <button onclick="location.href='\(retry)'" style="margin-top:22px;background:#0A84FF;color:#fff;border:none;border-radius:12px;padding:12px 26px;font-size:16px">נסה שוב</button>
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: homeURL)
    }

    // MARK: - JS bridge script

    private func bridgeScript() -> String {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
        guard let url = Bundle.main.url(forResource: "Bridge", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else {
            return "window.SCEV_PLATFORM='ios';"
        }
        return js.replacingOccurrences(of: "__APP_VERSION__", with: version)
    }
}

// MARK: - WKNavigationDelegate

extension WebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()

        // Non-web schemes → hand to the OS (phone, mail, maps, waze, app store…)
        let externalSchemes: Set<String> = ["tel", "mailto", "sms", "facetime", "waze", "geo", "maps", "itms-apps", "itms-appss"]
        if externalSchemes.contains(scheme) {
            openExternal(url); decisionHandler(.cancel); return
        }

        if scheme == "http" || scheme == "https" {
            // Our own app host stays inside the web view…
            if host == appHost || host.hasSuffix("." + appHost) {
                decisionHandler(.allow); return
            }
            // …everything else (Waze/Google-Maps web, external sites) opens outside.
            openExternal(url); decisionHandler(.cancel); return
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refresh.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        refresh.endRefreshing()
        if (error as NSError).code != NSURLErrorCancelled { showOffline() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        refresh.endRefreshing()
        if (error as NSError).code != NSURLErrorCancelled { showOffline() }
    }

    private func openExternal(_ url: URL) {
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }
}

// MARK: - WKUIDelegate (target=_blank + JS dialogs)

extension WebViewController: WKUIDelegate {

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // Links with target=_blank: keep same-host inside, send the rest to the OS.
        if let url = navigationAction.request.url {
            let host = (url.host ?? "").lowercased()
            if host == appHost || host.hasSuffix("." + appHost) {
                webView.load(navigationAction.request)
            } else {
                openExternal(url)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "אישור", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "ביטול", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "אישור", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }
}

// MARK: - JS → native messages

extension WebViewController: WKScriptMessageHandler {

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "scev", let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "geoCurrent":
            if let id = body["id"] as? Int { startLocation(id: id, watch: false) }
        case "geoWatch":
            if let id = body["id"] as? Int { startLocation(id: id, watch: true) }
        case "geoClear":
            if let id = body["id"] as? Int { watchers.remove(id); maybeStopLocation() }
        case "locPerm":
            requestLocationPermission()
        default:
            break
        }
    }

    private func requestLocationPermission() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            evalJS("window.onLocPerm&&window.onLocPerm(true)")
        default:
            evalJS("window.onLocPerm&&window.onLocPerm(false)")
        }
    }
}

// MARK: - CoreLocation (native geolocation bridge)

extension WebViewController: CLLocationManagerDelegate {

    private func startLocation(id: Int, watch: Bool) {
        if watch { watchers.insert(id) } else { pendingCurrent.append(id) }
        let status = locationManager.authorizationStatus
        if status == .denied || status == .restricted {
            failLocation(id: id, code: 1, msg: "Location permission denied")
            if watch { watchers.remove(id) } else { pendingCurrent.removeAll { $0 == id } }
            return
        }
        if status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
        // Serve a fresh cached fix immediately when we have one.
        if let loc = lastLocation, Date().timeIntervalSince(loc.timestamp) < 15 {
            pushLocation(id: id, loc)
            if !watch { pendingCurrent.removeAll { $0 == id } }
        }
        locationManager.startUpdatingLocation()
    }

    private func maybeStopLocation() {
        if watchers.isEmpty && pendingCurrent.isEmpty {
            locationManager.stopUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        lastLocation = loc
        let oneShots = pendingCurrent; pendingCurrent.removeAll()
        for id in oneShots { pushLocation(id: id, loc) }
        for id in watchers { pushLocation(id: id, loc) }
        maybeStopLocation()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let oneShots = pendingCurrent; pendingCurrent.removeAll()
        for id in oneShots { failLocation(id: id, code: 2, msg: error.localizedDescription) }
        maybeStopLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            evalJS("window.onLocPerm&&window.onLocPerm(true)")
            if !pendingCurrent.isEmpty || !watchers.isEmpty { locationManager.startUpdatingLocation() }
        case .denied, .restricted:
            evalJS("window.onLocPerm&&window.onLocPerm(false)")
            let ids = pendingCurrent + Array(watchers)
            pendingCurrent.removeAll(); watchers.removeAll()
            for id in ids { failLocation(id: id, code: 1, msg: "Location permission denied") }
        default:
            break
        }
    }

    private func pushLocation(id: Int, _ loc: CLLocation) {
        let c = loc.coordinate
        let pos: [String: Any] = [
            "coords": [
                "latitude": c.latitude,
                "longitude": c.longitude,
                "accuracy": loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : 50,
                "altitude": loc.altitude,
                "altitudeAccuracy": loc.verticalAccuracy >= 0 ? loc.verticalAccuracy as Any : NSNull(),
                "heading": loc.course >= 0 ? loc.course as Any : NSNull(),
                "speed": loc.speed >= 0 ? loc.speed as Any : NSNull()
            ],
            "timestamp": Int(loc.timestamp.timeIntervalSince1970 * 1000)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: pos),
              let json = String(data: data, encoding: .utf8) else { return }
        let escaped = json.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        evalJS("window.__scevGeo&&window.__scevGeo.push(\(id),'\(escaped)')")
    }

    private func failLocation(id: Int, code: Int, msg: String) {
        let safe = msg.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        evalJS("window.__scevGeo&&window.__scevGeo.fail(\(id),\(code),'\(safe)')")
    }

    private func evalJS(_ js: String) {
        DispatchQueue.main.async { self.webView.evaluateJavaScript(js, completionHandler: nil) }
    }
}

/// Weak proxy so the user-content-controller doesn't retain the view controller.
private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}
