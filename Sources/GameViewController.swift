import UIKit
import WebKit
import UniformTypeIdentifiers

/// 全屏 WebView 容器：启动本机 HTTP 服务 → 注入脚本与 bridge → 加载入口页。
/// 同时实现 WKUIDelegate（alert/confirm/prompt/文件选择）与 WKNavigationDelegate（导航白名单）。
final class GameViewController: UIViewController {

    private var webView: WKWebView?
    private var server: LocalHTTPServer?
    private var bridge: SaveBridge?
    private var pickerCompletion: (([URL]?) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        setupWebView()
        startServer()
    }

    // MARK: - 服务

    private func startServer() {
        let rootURL = Bundle.main.resourceURL?.appendingPathComponent("www")
            ?? URL(fileURLWithPath: "")
        let server = LocalHTTPServer(rootURL: rootURL)
        do {
            // 端口要等 NWListener 进入 .ready 才有值，拿到后再加载入口页
            try server.start { [weak self] port in
                self?.loadGame(port: port)
            }
        } catch {
            print("[shell] HTTP 服务启动失败: \(error)")
            return
        }
        self.server = server
    }

    // MARK: - WebView

    private func setupWebView() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .default()

        let contentController = WKUserContentController()

        let devid = Keychain.devid()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "1.0.0"
        let bootScript = """
        window.__wolIOSShell = true;
        window.WZKIOS = { platform: 'ios', devid: '\(devid)', version: '\(version)' };
        window.ZWKS = { devid: function () { return window.WZKIOS.devid; } };
        """
        let script = WKUserScript(source: bootScript,
                                  injectionTime: .atDocumentStart,
                                  forMainFrameOnly: true)
        contentController.addUserScript(script)

        let bridge = SaveBridge(presenter: self)
        contentController.add(bridge, name: "wolSave")
        contentController.add(bridge, name: "wolLog")
        self.bridge = bridge
        configuration.userContentController = contentController

        let webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.uiDelegate = self
        webView.navigationDelegate = self
        view.addSubview(webView)
        self.webView = webView
    }

    private func loadGame(port: UInt16) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/client/standalone.html") else {
            print("[shell] 入口 URL 拼装失败")
            return
        }
        webView?.load(URLRequest(url: url))
    }

    // MARK: - 系统行为

    override var prefersStatusBarHidden: Bool {
        true
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        .portrait
    }
}

// MARK: - WKUIDelegate：JS 对话框与文件选择

extension GameViewController: WKUIDelegate {

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler()
        })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
            completionHandler(false)
        })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler(true)
        })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.text = defaultText
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in
            completionHandler(nil)
        })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }

    // WKOpenPanelParameters 只在 iOS 18.4+ 的 SDK 里可用；低于该版本的设备由 WebKit
    // 自带的文件选择器处理 <input type=file>，不需要我们接管。
    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView,
                 runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping ([URL]?) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.delegate = self
        pickerCompletion = completionHandler
        present(picker, animated: true)
    }
}

// MARK: - UIDocumentPickerDelegate：文件选择回调

extension GameViewController: UIDocumentPickerDelegate {

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        pickerCompletion?(urls)
        pickerCompletion = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        pickerCompletion?(nil)
        pickerCompletion = nil
    }
}

// MARK: - WKNavigationDelegate：导航白名单

extension GameViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        // 本机 HTTP 与 about: 放行
        if url.host == "127.0.0.1" || url.scheme == "about" {
            decisionHandler(.allow)
            return
        }
        // 其它 http(s) 外链交给 Safari，壳内拦截避免白屏
        if url.scheme == "http" || url.scheme == "https" {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }
}
