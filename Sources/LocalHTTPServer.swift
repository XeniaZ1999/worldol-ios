import Foundation
import Network

/// 本机 127.0.0.1 HTTP 静态服务：
/// - 监听 127.0.0.1 + 系统分配端口，启动后取真实端口再拼 URL；
/// - 支持 GET / HEAD、Range(206)、百分号解码、拒绝 `..` 目录穿越；
/// - 每条连接只服务一次（Connection: close）。
final class LocalHTTPServer {

    private let rootURL: URL
    private var listener: NWListener?
    private(set) var port: UInt16?

    init(rootURL: URL) {
        self.rootURL = rootURL
    }

    /// 启动监听。端口由系统分配，必须在 `.ready` 之后才拿得到，所以用回调把端口交给调用方。
    func start(onReady: @escaping (UInt16) -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let readyPort = listener.port?.rawValue {
                    self?.port = readyPort
                    onReady(readyPort)
                }
            case .failed(let error):
                print("[server] 监听失败: \(error)")
            case .cancelled:
                print("[server] 监听已取消")
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: .main)
    }

    // MARK: - 连接处理

    private func handle(_ connection: NWConnection) {
        var buffer = Data()

        func receiveNext() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, _, error in
                guard let self = self else {
                    connection.cancel()
                    return
                }
                if let data = data {
                    buffer.append(data)
                }
                if error != nil {
                    connection.cancel()
                    return
                }
                if let separator = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    self.serve(connection, headerData: buffer[..<separator.lowerBound])
                } else {
                    receiveNext()
                }
            }
        }
        receiveNext()
    }

    private func serve(_ connection: NWConnection, headerData: Data) {
        guard let header = String(data: headerData, encoding: .utf8) else {
            respond404(connection)
            return
        }
        let lines = header.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            respond404(connection)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            respond404(connection)
            return
        }
        let httpMethod = String(parts[0])
        let rawPath = String(parts[1])

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.range(of: "range:", options: .caseInsensitive) != nil {
                rangeHeader = line
                    .split(separator: ":", maxSplits: 1)
                    .last?
                    .trimmingCharacters(in: .whitespaces)
            }
        }

        // 去掉查询串并做百分号解码
        var decoded = rawPath
        if let query = decoded.firstIndex(of: "?") {
            decoded = String(decoded[..<query])
        }
        guard let path = decoded.removingPercentEncoding else {
            respond404(connection)
            return
        }

        // 目录穿越防护：任意一段为 `..` 即拒绝
        let components = path.split(separator: "/").map(String.init)
        guard !components.contains("..") else {
            respond404(connection)
            return
        }

        let relative = components.joined(separator: "/")
        let fileURL = rootURL.appendingPathComponent(relative).standardizedFileURL
        let rootStandardized = rootURL.standardizedFileURL
        guard fileURL.path.hasPrefix(rootStandardized.path) else {
            respond404(connection)
            return
        }

        // 目录请求兜底 index.html
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            let indexURL = fileURL.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: indexURL.path) {
                serveFile(connection, fileURL: indexURL, method: httpMethod, rangeHeader: rangeHeader)
                return
            }
            respond404(connection)
            return
        }

        guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
            respond404(connection)
            return
        }
        serveFile(connection, fileURL: fileURL, method: httpMethod, rangeHeader: rangeHeader)
    }

    // MARK: - 文件响应

    private func serveFile(_ connection: NWConnection,
                           fileURL: URL,
                           method: String,
                           rangeHeader: String?) {
        guard let body = try? Data(contentsOf: fileURL) else {
            respond404(connection)
            return
        }
        let total = body.count
        let path = fileURL.path

        var start = 0
        var end = max(total - 1, 0)
        var status = 200

        if let rangeHeader = rangeHeader {
            let spec = rangeHeader.replacingOccurrences(of: "bytes=", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespaces)
            let pair = spec.split(separator: "-")
            if pair.count == 2 {
                let left = String(pair[0])
                let right = String(pair[1])
                if left.isEmpty {
                    // 后缀范围：bytes=-N
                    let suffix = Int(right) ?? 0
                    start = max(0, total - suffix)
                    end = total - 1
                } else {
                    start = Int(left) ?? 0
                    end = right.isEmpty ? total - 1 : (Int(right) ?? total - 1)
                }
            }
            end = min(end, total - 1)
            if start > end {
                respondRangeNotSatisfiable(connection, total: total)
                return
            }
            status = 206
        }

        let bodySlice = total == 0 ? Data() : body[start...end]
        let headers: [String: String] = [
            "Content-Type": mime(for: path),
            "Content-Length": String(bodySlice.count),
            "Accept-Ranges": "bytes",
            "Cache-Control": cacheControl(for: path),
            "Connection": "close"
        ]
        var extraHeaders = headers
        if status == 206 {
            extraHeaders["Content-Range"] = "bytes \(start)-\(end)/\(total)"
        }

        let headOnly = method.caseInsensitiveCompare("HEAD") == .orderedSame
        send(connection, status: status, reason: reason(for: status), headers: extraHeaders,
             body: Data(bodySlice), headOnly: headOnly)
    }

    private func respond404(_ connection: NWConnection) {
        let body = Data("Not Found".utf8)
        let headers: [String: String] = [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": String(body.count),
            "Accept-Ranges": "bytes",
            "Connection": "close"
        ]
        send(connection, status: 404, reason: "Not Found", headers: headers, body: body, headOnly: false)
    }

    private func respondRangeNotSatisfiable(_ connection: NWConnection, total: Int) {
        let body = Data("Range Not Satisfiable".utf8)
        let headers: [String: String] = [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": String(body.count),
            "Content-Range": "bytes */\(total)",
            "Connection": "close"
        ]
        send(connection, status: 416, reason: "Range Not Satisfiable", headers: headers,
             body: body, headOnly: false)
    }

    // MARK: - 发送

    private func send(_ connection: NWConnection,
                      status: Int,
                      reason: String,
                      headers: [String: String],
                      body: Data,
                      headOnly: Bool) {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        for (key, value) in headers {
            head += "\(key): \(value)\r\n"
        }
        head += "\r\n"
        var out = Data(head.utf8)
        if !headOnly {
            out.append(body)
        }
        connection.send(content: out, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 404: return "Not Found"
        case 416: return "Range Not Satisfiable"
        default: return "OK"
        }
    }

    // MARK: - MIME / 缓存

    private func mime(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json", "map": return "application/json; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "wasm": return "application/wasm"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "mp3": return "audio/mpeg"
        case "ogg": return "audio/ogg"
        case "wav": return "audio/wav"
        case "mp4": return "video/mp4"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "jpeg", "jpg": return "image/jpeg"
        case "ico": return "image/x-icon"
        case "bin", "city": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }

    private func cacheControl(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "ico", "mp3", "ogg", "wav":
            return "max-age=86400"
        default:
            return "no-store"
        }
    }
}
