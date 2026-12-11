import AppKit
import AVFoundation
import FlutterMacOS
import Security

final class MacServices {
  private let vault: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "com.diplayer.music.mac",
    kSecAttrAccount as String: "kugou-session",
  ]
  private static let destinationKey = "kugou.downloadFolder"
  private static let qualityKey = "kugou.downloadQuality"
  private let files = FileManager.default
  private let worker = DispatchQueue(label: "com.diplayer.downloads")
  private weak var window: NSWindow?
  private let player: MacPlayer
  private var downloadFolder: MusicFolder?
  private var choosing = false

  init(_ messenger: FlutterBinaryMessenger, window: NSWindow, player: MacPlayer) {
    self.window = window
    self.player = player
    FlutterMethodChannel(name: "diplayer/kugou-session", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.session(call, result)
      }
    FlutterMethodChannel(name: "diplayer/kugou-download", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.download(call, result)
      }
    FlutterMethodChannel(name: "diplayer/updates", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        self.updates(call, result)
      }
  }

  private func session(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let status: OSStatus
    switch call.method {
    case "read":
      var query = vault
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var value: CFTypeRef?
      status = SecItemCopyMatching(query as CFDictionary, &value)
      if status == errSecItemNotFound { result(nil); return }
      if status == errSecSuccess, let bytes = value as? Data {
        result(String(data: bytes, encoding: .utf8)); return
      }
    case "write":
      guard let text = call.arguments as? String else {
        result(flutterError("kugou_session", "登录记录格式错误。")); return
      }
      let update = [kSecValueData as String: Data(text.utf8)]
      let existing = SecItemUpdate(vault as CFDictionary, update as CFDictionary)
      status = existing == errSecItemNotFound
        ? SecItemAdd(vault.merging(update) { _, next in next } as CFDictionary, nil) : existing
      if status == errSecSuccess { result(nil); return }
    case "clear":
      status = SecItemDelete(vault as CFDictionary)
      if status == errSecSuccess || status == errSecItemNotFound { result(nil); return }
    default: result(FlutterMethodNotImplemented); return
    }
    result(flutterError("kugou_session", "无法访问钥匙串中的酷狗登录记录。"))
  }

  private func directory(_ name: String) throws -> URL {
    let root = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let folder = root.appendingPathComponent("DiPlayer/" + name, isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  private func updates(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let installed = Bundle.main.infoDictionary ?? [:]
    let currentCode = Int(installed["CFBundleVersion"] as? String ?? "") ?? 0
    let args = call.arguments as? [String: Any] ?? [:]
    do {
      switch call.method {
      case "current":
        result(["versionName": installed["CFBundleShortVersionString"] as? String ?? "", "versionCode": currentCode])
      case "cacheDirectory": result(try directory("updates").path)
      case "install":
        guard let path = args["path"] as? String, let version = args["versionCode"] as? Int, version > currentCode
        else { result(flutterError("invalidApk", "更新安装包版本无效。")); return }
        let cache = try directory("updates").resolvingSymlinksInPath().path + "/"
        let package = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard package.path.hasPrefix(cache), package.lastPathComponent == "update.pkg",
          package.deletingLastPathComponent().lastPathComponent.hasPrefix("download-"),
          try package.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { result(flutterError("invalidApk", "更新安装包路径无效。")); return }
        result(NSWorkspace.shared.open(package))
      default: result(FlutterMethodNotImplemented)
      }
    } catch { result(flutterError("updates", "无法准备 macOS 更新。")) }
  }

  private func chooseDestination(_ result: @escaping FlutterResult, choose: Bool = false) {
    if downloadFolder == nil { downloadFolder = MusicFolder.restore(Self.destinationKey) }
    if !choose, let folder = downloadFolder, folder.isAvailable, files.isWritableFile(atPath: folder.url.path) {
      result(folder.url.path)
      return
    }
    guard !choosing else { result(flutterError("usb_picker", "请完成当前的目录选择。")); return }
    choosing = true
    MusicFolder.choose(window: window, startingAt: downloadFolder?.url ?? player.folder?.url) { [weak self] folder in
      guard let self else { result(nil); return }
      self.choosing = false
      guard let folder else { result(nil); return }
      do {
        guard self.files.isWritableFile(atPath: folder.url.path) else { throw CocoaError(.fileWriteNoPermission) }
        try folder.remember(Self.destinationKey)
        self.downloadFolder = folder
        result(folder.url.path)
      } catch { result(flutterError("usb_write", "无法写入该目录，请检查目录权限。")) }
    }
  }

  private func download(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "destination": chooseDestination(result)
    case "chooseDestination": chooseDestination(result, choose: true)
    case "selectedDestination":
      if downloadFolder == nil { downloadFolder = MusicFolder.restore(Self.destinationKey) }
      result(downloadFolder?.url.path)
    case "qualityPreference":
      result(UserDefaults.standard.string(forKey: Self.qualityKey))
    case "setQualityPreference":
      UserDefaults.standard.set(call.arguments as? String, forKey: Self.qualityKey)
      result(nil)
    case "refresh":
      if let path = call.arguments as? String, path == downloadFolder?.url.path,
        let root = player.folder?.url.path, path == root || path.hasPrefix(root + "/") {
        player.scan()
      }
      result(nil)
    case "directory":
      do { result(try directory("downloads").path) }
      catch { result(flutterError("kugou_download", "无法创建下载目录。")) }
    case "audioDuration":
      Task {
        do {
          let url = try stagedAudio(args)
          let asset = AVURLAsset(url: url)
          let duration = milliseconds(try await asset.load(.duration))
          let audio = try await asset.loadTracks(withMediaType: .audio)
          guard duration > 0, let track = audio.first else { throw CocoaError(.fileReadCorruptFile) }
          if args["quality"] as? String == "320" {
            guard try await track.load(.estimatedDataRate) >= 300_000
            else { throw CocoaError(.fileReadCorruptFile) }
          }
          result(duration)
        } catch { result(flutterError("invalid_audio", "音频不完整，或格式、码率与所选音质不符。")) }
      }
    case "existsOnUsb", "writeToUsb":
      guard let folder = downloadFolder, folder.url.path == args["destination"] as? String else {
        result(flutterError("usb_write", "请先选择下载目录。")); return
      }
      worker.async { [weak self] in
        guard let self else { DispatchQueue.main.async { result(nil) }; return }
        do {
          let value = try self.saveOrCheck(call.method, args: args, folder: folder)
          DispatchQueue.main.async { result(value) }
        } catch {
          DispatchQueue.main.async { result(flutterError("usb_write", "无法写入目录，请检查连接、空间和访问权限。")) }
        }
      }
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func stagedAudio(_ args: [String: Any]) throws -> URL {
    let (ext, _) = try quality(args)
    guard let path = args["path"] as? String else { throw CocoaError(.fileReadInvalidFileName) }
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let root = try directory("downloads").resolvingSymlinksInPath()
    let parent = url.deletingLastPathComponent()
    guard parent.deletingLastPathComponent().path == root.path,
      parent.lastPathComponent.hasPrefix(".download-"),
      url.lastPathComponent == "audio." + ext else { throw CocoaError(.fileReadNoPermission) }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let prefix = try handle.read(upToCount: 4) ?? Data()
    if ext == "flac" {
      guard prefix.starts(with: Data("fLaC".utf8)) else { throw CocoaError(.fileReadCorruptFile) }
    } else {
      guard prefix.starts(with: Data("ID3".utf8)) ||
        (prefix.count >= 2 && prefix[0] == 0xff && prefix[1] & 0xe0 == 0xe0)
      else { throw CocoaError(.fileReadCorruptFile) }
    }
    return url
  }

  private func quality(_ args: [String: Any]) throws -> (String, String) {
    switch args["quality"] as? String {
    case "128": return ("mp3", "")
    case "320": return ("mp3", "-320")
    case "flac": return ("flac", "")
    default: throw CocoaError(.fileReadCorruptFile)
    }
  }

  private func name(_ value: String, fallback: String) -> String {
    let invalid = CharacterSet(charactersIn: "/\\:*?<>|\"").union(.controlCharacters)
    let cleaned = value.components(separatedBy: invalid).joined(separator: "_")
      .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
    return cleaned.isEmpty ? fallback : String(cleaned.prefix(35))
  }

  private func saveOrCheck(_ method: String, args: [String: Any], folder: MusicFolder) throws -> Any? {
    guard folder.isAvailable, files.isWritableFile(atPath: folder.url.path),
      let hash = args["hash"] as? String, hash.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil
    else { throw CocoaError(.fileWriteNoPermission) }
    let (ext, quality) = try quality(args)
    let label = name(args["playlistName"] as? String ?? "", fallback: "酷狗歌单")
    let directory = folder.url.appendingPathComponent(label, isDirectory: true)
    let suffix = " [" + hash + quality + "]." + ext
    if files.fileExists(atPath: directory.path) {
      let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard values.isDirectory == true, values.isSymbolicLink != true
      else { throw CocoaError(.fileWriteNoPermission) }
      let existing = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      if existing.contains(where: { url in
        guard url.lastPathComponent.hasSuffix(suffix),
          let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
      }) { return method == "existsOnUsb" ? true : nil }
    }
    if method == "existsOnUsb" { return false }
    if !files.fileExists(atPath: directory.path) {
      try files.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    let source = try stagedAudio(args)
    let artist = args["artist"] as? String ?? ""
    let title = args["title"] as? String ?? ""
    let stem = name(artist.isEmpty ? title : artist + " - " + title, fallback: "未命名")
    let target = directory.appendingPathComponent(stem + suffix)
    let staging = directory.appendingPathComponent(".diplayer-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: staging) }
    let staged = staging.appendingPathComponent(target.lastPathComponent)
    try files.copyItem(at: source, to: staged)
    if let lyrics = args["lyrics"] as? String, !lyrics.isEmpty {
      try Data(lyrics.utf8).write(to: target.deletingPathExtension().appendingPathExtension("lrc"), options: .atomic)
    }
    if let cover = args["cover"] as? FlutterStandardTypedData, NSImage(data: cover.data) != nil {
      try cover.data.write(to: target.deletingPathExtension().appendingPathExtension("jpg"), options: .atomic)
    }
    try files.moveItem(at: staged, to: target)
    return nil
  }
}
