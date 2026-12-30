import UIKit
import WebKit

/// JS ↔ 原生 bridge（通道名与契约 §2.5 一致，不可改名）：
/// - `wolSave`：{ name, dataUrl } 解码 data URL 写临时目录，弹系统分享面板；
/// - `wolLog`：字符串打到 Console，供真机排障。
final class SaveBridge: NSObject, WKScriptMessageHandler {

    private weak var presenter: UIViewController?

    init(presenter: UIViewController) {
        self.presenter = presenter
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        switch message.name {
        case "wolLog":
            if let text = message.body as? String {
                print("[wolLog] \(text)")
            }
        case "wolSave":
            guard let dict = message.body as? [String: Any],
                  let name = dict["name"] as? String,
                  let dataUrl = dict["dataUrl"] as? String else {
                print("[wolSave] 载荷格式不符，已忽略")
                return
            }
            handleSave(name: name, dataUrl: dataUrl)
        default:
            break
        }
    }

    private func handleSave(name: String, dataUrl: String) {
        guard let comma = dataUrl.firstIndex(of: ",") else {
            print("[wolSave] dataUrl 缺少逗号分隔段")
            return
        }
        let base64 = String(dataUrl[dataUrl.index(after: comma)...])
        guard let data = Data(base64Encoded: base64, options: []) else {
            print("[wolSave] base64 解码失败")
            return
        }

        let safeName = name.components(separatedBy: "/").last ?? "save.json"
        let fileURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(safeName)
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("[wolSave] 写临时文件失败: \(error)")
            return
        }

        let activity = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
        activity.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: fileURL)
        }
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter?.view
        }
        presenter?.present(activity, animated: true)
    }
}
