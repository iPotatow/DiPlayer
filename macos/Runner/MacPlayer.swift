import Darwin
import AppKit
import AVFoundation
import CoreFoundation
import CryptoKit
import FlutterMacOS
import MediaPlayer

func flutterError(_ code: String, _ message: String) -> FlutterError {
  FlutterError(code: code, message: message, details: nil)
}

func jsonText(_ value: Any) -> String? {
  guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
  else { return nil }
  return String(data: data, encoding: .utf8)
}

func milliseconds(_ time: CMTime) -> Int {
  let seconds = time.seconds
  return seconds.isFinite && seconds > 0 && seconds < Double(Int.max / 1000)
    ? Int((seconds * 1000).rounded()) : 0
}

final class MusicFolder {
  let url: URL
  private let scoped: Bool

  init(_ url: URL) {
    self.url = url
    self.scoped = url.startAccessingSecurityScopedResource()
  }

  deinit {
    if scoped { url.stopAccessingSecurityScopedResource() }
  }

  static func restore(_ key: String) -> MusicFolder? {
    guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
    var stale = false
    guard let url = try? URL(
      resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
      relativeTo: nil, bookmarkDataIsStale: &stale
    ) else { return nil }
    let folder = MusicFolder(url)
    if stale && folder.isAvailable { try? folder.remember(key) }
    return folder
  }

  func remember(_ key: String) throws {
    let data = try url.bookmarkData(options: .withSecurityScope,
      includingResourceValuesForKeys: nil, relativeTo: nil)
    UserDefaults.standard.set(data, forKey: key)
  }

  var isAvailable: Bool {
    (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
  }

  static func choose(window: NSWindow?, startingAt: URL?, completion: @escaping (MusicFolder?) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = startingAt
    panel.message = "选择音乐文件夹或 U 盘目录"
    let finish: (NSApplication.ModalResponse) -> Void = { response in
      completion(response == .OK ? panel.url.map(MusicFolder.init) : nil)
    }
    if let window { panel.beginSheetModal(for: window, completionHandler: finish) }
    else { panel.begin(completionHandler: finish) }
  }
}

private final class SidecarPlan {
  let token = UUID().uuidString
  let folder: MusicFolder
  private var files: [URL: String] = [:]

  init(_ folder: MusicFolder) { self.folder = folder }

  private func signature(_ url: URL) throws -> String? {
    let name = url.lastPathComponent
    guard name.hasPrefix("._"), name.count > 2 else { return nil }
    let root = folder.url.resolvingSymlinksInPath().standardizedFileURL.path
    guard url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root == "/" ? "/" : root + "/")
      else { return nil }
    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
    guard attrs[.type] as? FileAttributeType == .typeRegular,
          let inode = attrs[.systemFileNumber] as? NSNumber,
          let device = attrs[.systemNumber] as? NSNumber,
          let size = attrs[.size] as? NSNumber,
          let modified = attrs[.modificationDate] as? Date else { return nil }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let bytes = try file.read(upToCount: 26), bytes.count == 26,
          bytes.prefix(4).elementsEqual([0, 5, 22, 7]),
          bytes[4] == 0, (bytes[5] == 1 || bytes[5] == 2), bytes[6] == 0, bytes[7] == 0,
          bytes[24] != 0 || bytes[25] != 0 else { return nil }
    return "\(device):\(inode):\(size):\(modified.timeIntervalSince1970)"
  }

  func preview() -> [String: Any]? {
    var unreadable = 0
    guard folder.isAvailable, let iterator = FileManager.default.enumerator(at: folder.url,
      includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsPackageDescendants],
      errorHandler: { _, _ in unreadable += 1; return true }) else { return nil }
    while let url = iterator.nextObject() as? URL {
      do {
        if let stamp = try signature(url) { files[url] = stamp }
      } catch { unreadable += 1 }
    }
    return ["folder": folder.url.path, "token": token, "count": files.count,
            "examples": files.keys.prefix(3).map { $0.lastPathComponent }, "unreadable": unreadable]
  }

  func remove() -> Int {
    var count = 0
    for (url, stamp) in files {
      guard (try? signature(url)) == stamp else { continue }
      if url.withUnsafeFileSystemRepresentation({ path in
        guard let path else { return false }
        return Darwin.unlink(path) == 0
      }) { count += 1 }
    }
    return count
  }
}

final class MacPlayer {
  private var sidecars: SidecarPlan?
  static let bookmarkKey = "player.musicFolder"
  private static let extensions: Set<String> = [
    "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "amr", "mp4", "wma", "aiff", "aif", "caf", "alac",
  ]

  private struct Track {
    let id: String
    let url: URL
    let sidecar: URL?
    let title: String
    let artist: String
    let album: String
    let duration: Int
    let folderPath: String
    let rootName: String

    var data: [String: Any] {
      ["id": id, "title": title, "artist": artist, "album": album, "ms": duration,
       "file": url.lastPathComponent, "folder": folderPath.isEmpty ? rootName : folderPath,
       "folderPath": folderPath, "lyrics": sidecar != nil]
    }
  }

  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private let player = AVPlayer()
  private var scanTask: Task<Void, Never>?
  private var generation = UUID()
  private(set) var folder: MusicFolder?
  private var publishedPath: String?
  private var unavailable = false
  private var tracks: [String: Track] = [:]
  private var current: Track?
  private var playing = false
  private var preparing = false
  private var seeking = false
  private var preparedPosition = 0
  private var seekGeneration = UUID()
  private var clock: Any?
  private var status: NSKeyValueObservation?
  private var observers: [NSObjectProtocol] = []

  init(_ messenger: FlutterBinaryMessenger, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "diplayer/player", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      self.handle(call, result)
    }
    clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) {
      [weak self] _ in self?.sendTime()
    }
    let notifications = NotificationCenter.default
    observers.append(notifications.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
      object: nil, queue: .main) { [weak self] note in
        guard let self, let item = note.object as? AVPlayerItem,
          item === self.player.currentItem, let id = self.current?.id else { return }
        self.playing = false
        self.event("ended", id)
      })
    observers.append(notifications.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
      object: nil, queue: .main) { [weak self] note in
        guard let self, let item = note.object as? AVPlayerItem,
          item === self.player.currentItem else { return }
        self.playing = false
        self.sendTime()
        self.event("failure", "无法播放该音频文件。")
      })
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      let token = NSWorkspace.shared.notificationCenter.addObserver(forName: name,
        object: nil, queue: .main) { [weak self] note in
          self?.storageChanged(remounted: note.name == NSWorkspace.didMountNotification)
        }
      observers.append(token)
    }
    configureMediaCommands()
  }

  deinit {
    scanTask?.cancel()
    if let clock { player.removeTimeObserver(clock) }
    for token in observers {
      NotificationCenter.default.removeObserver(token)
      NSWorkspace.shared.notificationCenter.removeObserver(token)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let defaults = UserDefaults.standard
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "ready": result(defaults.string(forKey: "player.resume"))
    case "catalog": result(defaults.string(forKey: "player.catalog"))
    case "save", "saveCatalog":
      defaults.set(call.arguments as? String, forKey: call.method == "save" ? "player.resume" : "player.catalog")
      result(nil)
    case "scan":
      if folder == nil { folder = MusicFolder.restore(Self.bookmarkKey) }
      scan()
      result(nil)
    case "cancelScan":
      scanTask?.cancel()
      generation = UUID()
      event("scanCancelled", NSNull())
      result(nil)
    case "previewSidecars":
      sidecars = nil
      MusicFolder.choose(window: window, startingAt: folder?.url) { [weak self] chosen in
        guard let self, let chosen else { result(nil); return }
        let plan = SidecarPlan(chosen)
        DispatchQueue.global(qos: .utility).async {
          let info = plan.preview()
          DispatchQueue.main.async {
            guard let info else { result(flutterError("scan", "无法读取所选目录。")); return }
            self.sidecars = plan
            result(info)
          }
        }
      }
    case "discardSidecars", "deleteSidecars":
      guard let plan = sidecars, (call.arguments as? String) == plan.token else {
        result(flutterError("expired", "清理预览已失效，请重新选择目录。")); return
      }
      sidecars = nil
      if call.method == "discardSidecars" { result(nil); return }
      DispatchQueue.global(qos: .utility).async {
        let count = plan.remove()
        DispatchQueue.main.async { result(count) }
      }
    case "pick":
      MusicFolder.choose(window: window, startingAt: folder?.url) { [weak self] chosen in
        guard let self, let chosen else { return }
        do {
          try chosen.remember(Self.bookmarkKey)
          if chosen.url != self.folder?.url { self.stop() }
          self.folder = chosen
          self.scan()
        } catch { self.event("scanError", "无法保存音乐目录权限，请重新选择文件夹。") }
      }
      result(nil)
    case "load":
      let track = (args["id"] as? String).flatMap { tracks[$0] }
      load(track, at: args["position"] as? Int ?? 0, play: args["play"] as? Bool == true)
      result(nil)
    case "toggle":
      setPlaying(!playing)
      result(nil)
    case "seek":
      seek(call.arguments as? Int ?? 0)
      result(nil)
    case "lyrics":
      if let id = args["id"] as? String, let track = tracks[id],
        let request = args["request"] as? Int, let sidecar = track.sidecar {
        let access = folder
        Task.detached { [weak self] in
          let text = withExtendedLifetime(access) { Self.readLyrics(sidecar) }
          await MainActor.run { [weak self] in
            self?.eventJSON("lyrics", ["id": id, "request": request, "text": text])
          }
        }
      }
      result(nil)
    case "cover":
      guard let id = call.arguments as? String, let track = tracks[id] else { result(nil); return }
      let access = folder
      Task {
        let asset = AVURLAsset(url: track.url)
        let metadata = try? await asset.load(.commonMetadata)
        let item = AVMetadataItem.metadataItems(from: metadata ?? [], filteredByIdentifier: .commonIdentifierArtwork).first
        var artwork: Data?
        if let item { artwork = try? await item.load(.dataValue) }
        if artwork == nil {
          let directory = track.url.deletingLastPathComponent()
          let stem = track.url.deletingPathExtension().lastPathComponent
          for name in [stem + ".jpg", stem + ".png", "cover.jpg", "folder.jpg", "cover.png"] {
            let url = directory.appendingPathComponent(name)
            if let bytes = Self.readBounded(url, limit: 10 * 1024 * 1024) { artwork = bytes; break }
          }
        }
        withExtendedLifetime(access) {
          result(artwork.flatMap { $0.count <= 10 * 1024 * 1024 ? FlutterStandardTypedData(bytes: $0) : nil })
        }
      }
    case "background":
      window?.miniaturize(nil)
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func storageChanged(remounted: Bool) {
    if remounted && unavailable {
      folder = MusicFolder.restore(Self.bookmarkKey) ?? folder
      if folder?.isAvailable == true { scan() }
    } else if let folder, !folder.isAvailable, !unavailable {
      disconnect()
    }
  }

  private func disconnect() {
    scanTask?.cancel()
    generation = UUID()
    unavailable = true
    stop()
    event("disconnected", "音乐目录已断开，请重新连接或选择目录。")
  }

  func scan() {
    scanTask?.cancel()
    let generation = UUID()
    self.generation = generation
    guard let folder else {
      if UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil { disconnect() }
      else { publish([], label: "", path: nil) }
      return
    }
    guard folder.isAvailable else { disconnect(); return }
    event("loading", NSNull())
    scanTask = Task.detached(priority: .userInitiated) { [weak self] in
      do {
        let tracks = try await Self.collect(folder) { count in
          DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == generation else { return }
            self.event("scanProgress", [folder.url.lastPathComponent, count] as [Any])
          }
        }
        guard !Task.isCancelled else { return }
        await MainActor.run { [weak self] in
          guard let self, self.generation == generation else { return }
          guard folder.isAvailable else { self.disconnect(); return }
          self.publish(tracks, label: folder.url.lastPathComponent, path: folder.url.path)
        }
      } catch {
        await MainActor.run { [weak self] in
          guard let self, self.generation == generation else { return }
          if folder.isAvailable { self.event("scanError", "无法扫描音乐目录，请检查访问权限。") }
          else { self.disconnect() }
        }
      }
    }
  }

  private static func collect(_ folder: MusicFolder, progress: (Int) -> Void) async throws -> [Track] {
    let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
    let root = folder.url
    guard let iterator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { throw CocoaError(.fileReadNoPermission) }
    var audio: [URL] = []
    var lyrics: [String: URL] = [:]
    while let url = iterator.nextObject() as? URL {
      try Task.checkCancellation()
      guard let values = try? url.resourceValues(forKeys: Set(keys)),
        values.isSymbolicLink != true, values.isRegularFile == true else { continue }
      let ext = url.pathExtension.lowercased()
      if ext == "lrc" { lyrics[url.deletingPathExtension().path.lowercased()] = url }
      else if extensions.contains(ext) { audio.append(url) }
    }
    var tracks: [Track] = []
    let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
    for url in audio {
      try Task.checkCancellation()
      let metadata = AVURLAsset(url: url)
      let values = (try? await metadata.load(.commonMetadata)) ?? []
      func tag(_ identifier: AVMetadataIdentifier) async -> String {
        guard let item = AVMetadataItem.metadataItems(from: values, filteredByIdentifier: identifier).first
        else { return "" }
        return (try? await item.load(.stringValue)) ?? ""
      }
      let title = await tag(.commonIdentifierTitle)
      let artist = await tag(.commonIdentifierArtist)
      let album = await tag(.commonIdentifierAlbumName)
      let duration = milliseconds((try? await metadata.load(.duration)) ?? .zero)
      let stem = url.deletingPathExtension()
      let id = SHA256.hash(data: Data(url.path.utf8)).map { String(format: "%02x", $0) }.joined()
      let parent = url.deletingLastPathComponent().path
      let relative = parent.hasPrefix(rootPrefix) ? String(parent.dropFirst(rootPrefix.count)) : ""
      tracks.append(Track(id: id, url: url, sidecar: lyrics[stem.path.lowercased()],
        title: title.isEmpty ? stem.lastPathComponent : title, artist: artist,
        album: album, duration: duration, folderPath: relative, rootName: root.lastPathComponent))
      if tracks.count % 20 == 0 { progress(tracks.count) }
    }
    return tracks
  }

  private func publish(_ values: [Track], label: String, path: String?) {
    tracks = Dictionary(values.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let same = publishedPath != nil && publishedPath == path
    publishedPath = path
    unavailable = false
    eventJSON("library", ["tracks": values.map { $0.data }, "label": label,
      "sameSource": same, "available": true])
  }

  static func readBounded(_ url: URL, limit: Int) -> Data? {
    guard (try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
      $0.isRegularFile == true && $0.isSymbolicLink != true
    }) == true, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let bytes = try? handle.read(upToCount: limit + 1), bytes.count <= limit else { return nil }
    return bytes
  }

  private static func readLyrics(_ url: URL) -> String {
    guard let bytes = readBounded(url, limit: 256 * 1024) else { return "" }
    if bytes.starts(with: [0xff, 0xfe]) || bytes.starts(with: [0xfe, 0xff]) {
      return String(data: bytes, encoding: .utf16) ?? ""
    }
    let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    return String(data: bytes, encoding: .utf8) ??
      String(data: bytes, encoding: String.Encoding(rawValue: gb)) ?? ""
  }

  private func load(_ track: Track?, at position: Int, play: Bool) {
    stop()
    guard let track else { return }
    current = track
    let item = AVPlayerItem(url: track.url)
    playing = play
    preparing = true
    preparedPosition = position
    player.replaceCurrentItem(with: item)
    status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
      DispatchQueue.main.async {
        guard let self, item === self.player.currentItem else { return }
        if item.status == .readyToPlay && self.preparing {
          self.preparing = false
          self.seek(self.preparedPosition)
        } else if item.status == .failed {
          self.playing = false
          self.preparing = false
          self.seeking = false
          self.sendTime()
          self.event("failure", "无法播放该音频文件。")
        }
      }
    }
    sendTime()
  }

  private func stop() {
    status = nil
    playing = false
    preparing = false
    seeking = false
    seekGeneration = UUID()
    player.pause()
    player.replaceCurrentItem(with: nil)
    current = nil
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }

  private func seek(_ position: Int) {
    if preparing { preparedPosition = position; return }
    guard let item = player.currentItem else { return }
    let duration = milliseconds(item.duration)
    let target = max(0, duration > 0 ? min(position, duration) : position)
    seeking = true
    let ticket = UUID()
    seekGeneration = ticket
    player.seek(to: CMTime(value: Int64(target), timescale: 1000),
      toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      DispatchQueue.main.async {
        guard let self, item === self.player.currentItem, ticket == self.seekGeneration else { return }
        self.seeking = false
        if self.playing { self.player.play() }
        self.sendTime()
      }
    }
  }

  private func setPlaying(_ play: Bool) {
    guard current != nil else { return }
    playing = play
    if !play { player.pause() }
    else if !preparing && !seeking { player.play() }
    sendTime()
  }

  private func sendTime() {
    guard let track = current, !preparing, !seeking else { return }
    let measured = player.currentItem.map { milliseconds($0.duration) } ?? 0
    let duration = measured > 0 ? measured : track.duration
    let position = milliseconds(player.currentTime())
    let active = playing
    eventJSON("time", ["id": track.id, "ms": position, "duration": duration, "playing": active])
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist,
      MPMediaItemPropertyPlaybackDuration: Double(duration) / 1000,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(position) / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: active ? 1.0 : 0.0,
    ]
  }

  private func configureMediaCommands() {
    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { self?.setPlaying(true) }
      return .success
    }
    commands.pauseCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { self?.setPlaying(false) }
      return .success
    }
    commands.togglePlayPauseCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { if let self { self.setPlaying(!self.playing) } }
      return .success
    }
    commands.nextTrackCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { self?.event("mediaStep", 1) }
      return .success
    }
    commands.previousTrackCommand.addTarget { [weak self] _ in
      DispatchQueue.main.async { self?.event("mediaStep", -1) }
      return .success
    }
    commands.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      DispatchQueue.main.async { self?.event("mediaSeekTo", Int(event.positionTime * 1000)) }
      return .success
    }
  }

  private func event(_ type: String, _ value: Any) {
    channel.invokeMethod("event", arguments: [type, value])
  }

  private func eventJSON(_ type: String, _ value: Any) {
    if let message = jsonText(value) { event(type, message) }
  }
}
