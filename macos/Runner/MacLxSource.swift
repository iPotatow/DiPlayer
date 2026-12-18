import CommonCrypto
import CryptoKit
import FlutterMacOS
import Security
import WebKit
import zlib

private let scriptLimit = 1024 * 1024
private let responseLimit = 4 * scriptLimit

private func address(_ value: String, secure: Bool = false) -> URL? {
  guard value.utf8.count <= 2048, let url = URL(string: value),
    let scheme = url.scheme?.lowercased(), secure ? scheme == "https" : ["http", "https"].contains(scheme),
    url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
  return url
}

private final class SourceRequest: NSObject, URLSessionDataDelegate {
  private var session: URLSession?
  private var bytes = Data()
  private let limit: Int
  private let callback: ((HTTPURLResponse, Data)?) -> Void

  init(_ request: URLRequest, limit: Int, callback: @escaping ((HTTPURLResponse, Data)?) -> Void) {
    self.limit = limit
    self.callback = callback
    super.init()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpShouldSetCookies = false
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = request.timeoutInterval
    configuration.timeoutIntervalForResource = request.timeoutInterval
    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    self.session = session
    session.dataTask(with: request).resume()
  }

  func cancel() { session?.invalidateAndCancel() }

  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    completionHandler(response.expectedContentLength > Int64(limit) ? .cancel : .allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    if bytes.count + data.count > limit { dataTask.cancel() }
    else { bytes.append(data) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let response = error == nil ? (task.response as? HTTPURLResponse).map { ($0, bytes) } : nil
    self.session = nil
    session.finishTasksAndInvalidate()
    callback(response)
  }
}

final class MacLxSource: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
  private static let primaryURL = "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/2792bff97ef92fbc8239e1a46d782f71a646ed2e/xinglan/latest.js"
  private static let backupURL = "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/2792bff97ef92fbc8239e1a46d782f71a646ed2e/xinghai/latest.js"
  private let secondary: Bool
  private var backup: MacLxSource?
  private var prefix: String { secondary ? "lx.backup." : "lx." }
  private var digest: String { secondary ? "MjVL2cU54VyWzzw7vv+GLqRGsXCX60BzDtChSz9ADO4=" : "0YY0bOyPgT3ER768xNWimlrUH2LJAQLtsZbWfMhw6vI=" }
  private var sourceName: String { secondary ? "星海" : "星澜" }
  private static let qualities = ["128k", "320k", "flac"]
  private static let origin = URL(string: "https://lx-source.invalid/")!
  private var view: WKWebView?
  private var pending: FlutterResult?
  private var timer: DispatchWorkItem?
  private var operation = UUID()
  private var requests: [Int: (UUID, SourceRequest)] = [:]
  private var scriptRequest: SourceRequest?
  private var ready: [String: Any]?
  private var script: String = ""
  private var scriptInfo: [String: String] = [:]
  private var scriptURL = ""
  private var builtIn = false
  private var persist = false
  private var nextID = 0
  private var resolveID: Int?
  private var authorizedLoad = false

  init(_ messenger: FlutterBinaryMessenger, secondary: Bool = false) {
    self.secondary = secondary
    super.init()
    if !secondary { backup = MacLxSource(messenger, secondary: true) }
    FlutterMethodChannel(name: secondary ? "diplayer/lx-source-backup" : "diplayer/lx-source", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.handle(call, result)
      }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard pending == nil else { result(flutterError("lx_busy", "洛雪音源正在处理，请稍后重试。")); return }
    let args = call.arguments as? [String: Any] ?? [:]
    let defaults = UserDefaults.standard
    switch call.method {
    case "setLxPlatform":
      defaults.set(args["platform"] as? String, forKey: "lx.platform")
      result(nil)
    case "preferBackup" where secondary:
      defaults.set(args["enabled"] as? Bool ?? false, forKey: "lx.backup.preferred")
      result(nil)
    case "clearBackup" where secondary:
      discardView()
      for key in ["url","script","preferred"] { defaults.removeObject(forKey: prefix + key) }
      defaults.set(true, forKey: prefix + "disabled")
      result(nil)
    case "source":
      if secondary && defaults.bool(forKey: prefix + "disabled") { result(nil); return }
      if var ready {
        ready["lxPlatform"] = defaults.string(forKey: "lx.platform") ?? "kg"
        ready["preferBackup"] = defaults.bool(forKey: "lx.backup.preferred"); result(ready); return }
      let custom = defaults.string(forKey: prefix + "url")
      let url = custom ?? (secondary ? Self.backupURL : Self.primaryURL)
      let saved = defaults.string(forKey: custom == nil ? "lx.default." + self.digest : prefix + "script")
      begin(result)
      if let saved { start(saved, url: url, builtIn: custom == nil, persist: false) }
      else { fetch(url, original: url, builtIn: custom == nil, redirects: 0) }
    case "setSourceUrl":
      guard let url = args["url"] as? String, address(url, secure: true) != nil else {
        result(flutterError("lx_source", "请输入有效的 HTTPS 音源链接。")); return
      }
      begin(result)
      fetch(url, original: url, builtIn: false, redirects: 0)
    case "resolve":
      guard let quality = args["quality"] as? String,
        (ready?["qualities"] as? [String])?.contains(quality) == true,
        let music = args["musicInfo"] as? [String: Any],
        let payload = jsonText(["type": quality, "musicInfo": music]) else {
        result(flutterError("lx_source", "请填写支持所选音质的洛雪音源链接。")); return
      }
      begin(result)
      nextID += 1
      resolveID = nextID
      evaluate("window.__lxResolve(\(nextID),\(payload))")
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func begin(_ result: @escaping FlutterResult) {
    pending = result
    operation = UUID()
    let ticket = operation
    let timeout = DispatchWorkItem { [weak self] in
      guard let self, self.operation == ticket, self.pending != nil else { return }
      self.fail("洛雪音源请求超时，请检查音源链接和网络。")
    }
    timer = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 65, execute: timeout)
  }

  private func fetch(_ link: String, original: String, builtIn: Bool, redirects: Int) {
    guard redirects <= 5, let url = address(link, secure: true) else {
      fail("无法加载洛雪音源，请检查链接和网络后重试。"); return
    }
    let ticket = operation
    scriptRequest = SourceRequest(URLRequest(url: url, timeoutInterval: 15), limit: scriptLimit) {
      [weak self] reply in
      guard let self, self.operation == ticket, self.pending != nil else { return }
      guard let (response, data) = reply else {
        self.fail("无法加载洛雪音源，请检查链接和网络后重试。"); return
      }
      if [301, 302, 303, 307, 308].contains(response.statusCode),
        let target = response.value(forHTTPHeaderField: "Location"),
        let next = URL(string: target, relativeTo: url)?.absoluteURL {
        self.fetch(next.absoluteString, original: original, builtIn: builtIn, redirects: redirects + 1)
        return
      }
      guard response.statusCode == 200, !data.isEmpty, let script = String(data: data, encoding: .utf8) else {
        self.fail("洛雪音源返回了无效的脚本。"); return
      }
      if builtIn && Data(SHA256.hash(data: data)).base64EncodedString() != self.digest {
        self.fail("\(self.sourceName)音源版本已变更，请更换音源链接或更新 DiPlayer。")
        return
      }
      self.start(script, url: original, builtIn: builtIn, persist: true)
    }
  }

  private func start(_ script: String, url: String, builtIn: Bool, persist: Bool) {
    discardView()
    self.script = script
    scriptURL = url
    self.builtIn = builtIn
    self.persist = persist
    scriptInfo = [:]
    for field in ["name", "description", "version", "author", "homepage"] {
      let regex = try? NSRegularExpression(pattern: "(?m)^\\s*\\*?\\s*@\(field)[ \\t]+([^\\r\\n]*)")
      if let match = regex?.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
        let range = Range(match.range(at: 1), in: script) {
        scriptInfo[field] = script[range].trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    if scriptInfo["name"]?.isEmpty != false { scriptInfo["name"] = "洛雪自定义音源" }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
    configuration.userContentController.add(self, name: "lxEvents")
    let frame = WKWebView(frame: .zero, configuration: configuration)
    frame.navigationDelegate = self
    frame.uiDelegate = self
    view = frame
    authorizedLoad = true
    let document = """
      <!doctype html><meta charset=utf-8>
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-eval'; connect-src 'none'; form-action 'none'; base-uri 'none'">
      """
    frame.loadHTMLString(document, baseURL: Self.origin)
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    let url = navigationAction.request.url
    let isDocument = url == Self.origin || url?.absoluteString == "about:blank"
    if webView === view && authorizedLoad && isDocument && navigationAction.targetFrame?.isMainFrame != false {
      authorizedLoad = false
      decisionHandler(.allow)
    } else { decisionHandler(.cancel) }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === view, let program = Bundle.main.url(forResource: "lx_source_runtime", withExtension: "js"),
      let bootstrap = try? String(contentsOf: program, encoding: .utf8),
      let encoded = jsonText(script), let info = jsonText(scriptInfo) else {
      if webView === view { fail("无法启动洛雪音源。") }
      return
    }
    let bridge = """
      window.LxSourceHost = Object.freeze({
        post: text => window.webkit.messageHandlers.lxEvents.postMessage(text),
        utility: (name, args) => window.prompt('diplayer.lx.utility', JSON.stringify([name, args]))
      });
      """
    evaluate(bridge + "\n" + bootstrap + "\nwindow.__lxStart(\(encoded),\(info));")
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    guard webView === view else { return }
    discardView()
    if pending != nil { fail("洛雪音源运行已中断，请重试。") }
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
    defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    guard webView === view, frame.isMainFrame, prompt == "diplayer.lx.utility",
      let text = defaultText, text.utf8.count <= scriptLimit,
      let args = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String], args.count == 2,
      let values = try? JSONSerialization.jsonObject(with: Data(args[1].utf8)) as? [Any] else {
      completionHandler(nil); return
    }
    let output = (try? SourceCrypto.run(args[0], values))
    completionHandler(output.flatMap { jsonText(["value": $0]) } ?? jsonText(["error": "Unsupported or invalid source utility input"]))
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    guard message.webView === view, message.frameInfo.isMainFrame, pending != nil,
      let text = message.body as? String, text.utf8.count <= scriptLimit,
      let event = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
    let id = event["id"] as? Int ?? 0
    switch event["kind"] as? String {
    case "inited":
      guard ready == nil else { return }
      let offered = Set(event["qualities"] as? [String] ?? [])
      let qualities = Self.qualities.filter(offered.contains)
      guard !qualities.isEmpty else { discardView(); fail("该洛雪音源未提供可用的下载音质。"); return }
      if persist {
        let defaults = UserDefaults.standard
        defaults.set(script, forKey: builtIn ? "lx.default." + self.digest : prefix + "script")
        if !builtIn { defaults.set(scriptURL, forKey: prefix + "url"); defaults.removeObject(forKey: prefix + "disabled") }
      }
      let info: [String: Any] = ["name": builtIn ? sourceName : scriptInfo["name"] ?? "",
        "platforms": event["platforms"] as? [String: [String]] ?? [:],
        "lxPlatform": UserDefaults.standard.string(forKey: "lx.platform") ?? "kg",
        "qualities": qualities, "url": scriptURL, "preferBackup": UserDefaults.standard.bool(forKey: "lx.backup.preferred")]
      ready = info
      finish(info)
    case "initError":
      if ready == nil { discardView(); fail("该洛雪音源脚本初始化失败。") }
    case "resolved":
      guard resolveID == id else { return }
      if let value = event["url"] as? String, address(value) != nil { finish(value) }
      else { fail("洛雪音源未返回所选音质的下载地址。") }
    case "http":
      request(id, url: event["url"] as? String ?? "", options: event["options"] as? [String: Any] ?? [:])
    case "abort":
      requests.removeValue(forKey: id)?.1.cancel()
    default: break
    }
  }

  private func request(_ id: Int, url: String, options: [String: Any]) {
    guard requests[id] == nil else { return }
    guard requests.count < 8, let url = address(url),
      let request = Self.makeRequest(url, options: options) else {
      reply(["id": id, "error": "Invalid URL or too many requests"]); return
    }
    let ticket = UUID()
    let task = SourceRequest(request, limit: responseLimit) { [weak self] response in
      guard let self, self.requests[id]?.0 == ticket else { return }
      self.requests.removeValue(forKey: id)
      guard let (headers, data) = response else {
        self.reply(["id": id, "error": "Source network request failed"]); return
      }
      var fields: [String: String] = [:]
      for (key, value) in headers.allHeaderFields {
        if let key = key as? String { fields[key.lowercased()] = String(describing: value) }
      }
      let body: Any = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ??
        String(decoding: data, as: UTF8.self)
      self.reply(["id": id, "response": ["statusCode": headers.statusCode,
        "statusMessage": HTTPURLResponse.localizedString(forStatusCode: headers.statusCode),
        "headers": fields, "raw": data.base64EncodedString(), "bytes": data.count, "body": body]])
    }
    requests[id] = (ticket, task)
  }

  private static func makeRequest(_ url: URL, options: [String: Any]) -> URLRequest? {
    let timeout = max(1, min(options["timeout"] as? Int ?? 60_000, 60_000))
    var request = URLRequest(url: url, timeoutInterval: Double(timeout) / 1000)
    let method = (options["method"] as? String ?? "GET").uppercased()
    guard ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"].contains(method) else { return nil }
    request.httpMethod = method
    for (name, value) in options["headers"] as? [String: Any] ?? [:] {
      let text = String(describing: value)
      guard !name.contains(where: \.isNewline), !text.contains(where: \.isNewline) else { return nil }
      request.setValue(text, forHTTPHeaderField: name)
    }
    if method == "GET" || method == "HEAD" { return request }
    if let body = options["body"], !(body is NSNull) {
      if let body = body as? String { request.httpBody = Data(body.utf8) }
      else if let encoded = jsonText(body) {
        request.httpBody = Data(encoded.utf8)
        if request.value(forHTTPHeaderField: "Content-Type") == nil {
          request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
      }
    } else if let form = options["form"] as? [String: Any] {
      let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._*")
      func escape(_ text: String) -> String {
        (text.addingPercentEncoding(withAllowedCharacters: safe) ?? "").replacingOccurrences(of: "%20", with: "+")
      }
      let encoded = form.map { escape($0.key) + "=" + escape(String(describing: $0.value)) }.joined(separator: "&")
      request.httpBody = Data(encoded.utf8)
      if request.value(forHTTPHeaderField: "Content-Type") == nil {
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      }
    } else if let form = options["formData"] as? [String: Any] {
      let boundary = UUID().uuidString
      var encoded = ""
      for (key, value) in form {
        guard !key.contains("\""), !key.contains(where: \.isNewline) else { return nil }
        encoded += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n"
      }
      request.httpBody = Data((encoded + "--\(boundary)--\r\n").utf8)
      request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
    }
    return request
  }

  private func reply(_ value: [String: Any]) {
    if let encoded = jsonText(value) { evaluate("window.__lxHttpResult(\(encoded))") }
  }

  private func evaluate(_ code: String) {
    view?.evaluateJavaScript(code) { [weak self] _, error in
      if error != nil && self?.pending != nil { self?.fail("洛雪音源脚本运行失败。") }
    }
  }

  private func discardView() {
    view?.configuration.userContentController.removeScriptMessageHandler(forName: "lxEvents")
    view?.stopLoading()
    view = nil
    ready = nil
  }

  private func fail(_ message: String) {
    if ready == nil { discardView() }
    finish(flutterError("lx_source", message))
  }

  private func finish(_ value: Any?) {
    let result = pending
    pending = nil
    operation = UUID()
    timer?.cancel()
    timer = nil
    resolveID = nil
    scriptRequest?.cancel()
    scriptRequest = nil
    let active = requests.values.map { $0.1 }
    requests.removeAll()
    active.forEach { $0.cancel() }
    result?(value)
  }
}

private enum SourceCrypto {
  enum Invalid: Error { case arguments }

  static func run(_ name: String, _ args: [Any]) throws -> String {
    func data(_ index: Int) throws -> Data {
      guard let text = args.indices.contains(index) ? args[index] as? String : nil,
        let bytes = Data(base64Encoded: text, options: .ignoreUnknownCharacters) else { throw Invalid.arguments }
      return bytes
    }
    let value: Data
    switch name {
    case "md5": value = Data(Insecure.MD5.hash(data: try data(0)))
    case "random":
      guard let count = args.first as? Int, (0...65_536).contains(count) else { throw Invalid.arguments }
      var output = Data(count: count)
      if count > 0 {
        let status = output.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Invalid.arguments }
      }
      value = output
    case "aes":
      guard let mode = args.first as? String, args.count == 4 else { throw Invalid.arguments }
      value = try aes(mode.lowercased(), input: data(1), key: data(2), iv: data(3))
    case "rsa":
      guard args.count == 2, let pem = args[1] as? String else { throw Invalid.arguments }
      value = try rsa(data(0), pem: pem)
    case "inflate", "deflate":
      value = try zlibData(data(0), inflate: name == "inflate")
    default: throw Invalid.arguments
    }
    return value.base64EncodedString()
  }

  private static func aes(_ mode: String, input: Data, key: Data, iv: Data) throws -> Data {
    let fields = mode.split(separator: "-")
    guard fields.count == 3, fields[0] == "aes", [16, 24, 32].contains(key.count),
      Int(fields[1]) == key.count * 8 else { throw Invalid.arguments }
    let blockMode: CCMode
    let padding: CCPadding
    switch fields[2] {
    case "ecb": blockMode = CCMode(kCCModeECB); padding = CCPadding(ccPKCS7Padding)
    case "cbc": blockMode = CCMode(kCCModeCBC); padding = CCPadding(ccPKCS7Padding)
    case "ctr": blockMode = CCMode(kCCModeCTR); padding = CCPadding(ccNoPadding)
    case "cfb": blockMode = CCMode(kCCModeCFB); padding = CCPadding(ccNoPadding)
    case "ofb": blockMode = CCMode(kCCModeOFB); padding = CCPadding(ccNoPadding)
    default: throw Invalid.arguments
    }
    guard fields[2] == "ecb" || iv.count == kCCBlockSizeAES128 else { throw Invalid.arguments }
    var cryptor: CCCryptorRef?
    let options = fields[2] == "ctr" ? CCModeOptions(kCCModeOptionCTR_BE) : CCModeOptions(0)
    let status = key.withUnsafeBytes { keyBytes in
      iv.withUnsafeBytes { ivBytes in
        CCCryptorCreateWithMode(CCOperation(kCCEncrypt), blockMode, CCAlgorithm(kCCAlgorithmAES),
          padding, fields[2] == "ecb" ? nil : ivBytes.baseAddress, keyBytes.baseAddress, key.count,
          nil, 0, 0, options, &cryptor)
      }
    }
    guard status == kCCSuccess, let cryptor else { throw Invalid.arguments }
    defer { CCCryptorRelease(cryptor) }
    let capacity = CCCryptorGetOutputLength(cryptor, input.count, true)
    var output = Data(count: max(capacity, 1))
    var first = 0
    var last = 0
    let result = output.withUnsafeMutableBytes { target -> CCCryptorStatus in
      let written = input.withUnsafeBytes {
        CCCryptorUpdate(cryptor, $0.baseAddress, input.count, target.baseAddress, target.count, &first)
      }
      guard written == kCCSuccess else { return written }
      return CCCryptorFinal(cryptor, target.baseAddress?.advanced(by: first), target.count - first, &last)
    }
    guard result == kCCSuccess else { throw Invalid.arguments }
    return output.prefix(first + last)
  }

  private static func rsa(_ input: Data, pem: String) throws -> Data {
    let clean = pem.replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
      .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
    guard let der = Data(base64Encoded: clean, options: .ignoreUnknownCharacters) else { throw Invalid.arguments }
    var outer = 0
    let sequence = try field(der, offset: &outer, tag: 0x30)
    var cursor = 0
    _ = try field(sequence, offset: &cursor, tag: 0x30)
    let bits = try field(sequence, offset: &cursor, tag: 0x03)
    guard bits.first == 0, let key = SecKeyCreateWithData(Data(bits.dropFirst()) as CFData,
      [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
       kSecAttrKeyClass as String: kSecAttrKeyClassPublic] as CFDictionary, nil)
    else { throw Invalid.arguments }
    let count = SecKeyGetBlockSize(key)
    guard input.count <= count, count <= 1024 else { throw Invalid.arguments }
    let padded = Data(repeating: 0, count: count - input.count) + input
    guard let encrypted = SecKeyCreateEncryptedData(key, .rsaEncryptionRaw, padded as CFData, nil)
    else { throw Invalid.arguments }
    return encrypted as Data
  }

  private static func field(_ bytes: Data, offset: inout Int, tag: UInt8) throws -> Data {
    guard offset + 2 <= bytes.count, bytes[offset] == tag else { throw Invalid.arguments }
    let prefix = Int(bytes[offset + 1])
    offset += 2
    var size = prefix
    if prefix >= 128 {
      let length = prefix - 128
      guard (1...4).contains(length), offset + length <= bytes.count else { throw Invalid.arguments }
      size = 0
      for _ in 0..<length {
        size = (size << 8) + Int(bytes[offset])
        offset += 1
      }
    }
    guard size <= bytes.count - offset else { throw Invalid.arguments }
    let start = offset
    offset += size
    return bytes.subdata(in: start..<offset)
  }

  private static func zlibData(_ input: Data, inflate: Bool) throws -> Data {
    let capacity = inflate ? responseLimit : Int(compressBound(uLong(input.count)))
    var result = Data(count: capacity)
    var count = uLongf(capacity)
    let status = result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
      input.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
        let destination = output.bindMemory(to: Bytef.self).baseAddress
        let source = source.bindMemory(to: Bytef.self).baseAddress
        return inflate
          ? uncompress(destination, &count, source, uLong(input.count))
          : compress2(destination, &count, source, uLong(input.count), Z_DEFAULT_COMPRESSION)
      }
    }
    guard status == Z_OK else { throw Invalid.arguments }
    return result.prefix(Int(count))
  }
}
