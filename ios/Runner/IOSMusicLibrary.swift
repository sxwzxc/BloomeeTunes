import AVFoundation
import AudioToolbox
import CryptoKit
import Flutter
import MediaPlayer
import UIKit
import UniformTypeIdentifiers

final class IOSMusicLease {
  let url: URL
  let version: String?
  private let scope: URL?

  init(_ url: URL, scope: URL? = nil, version: String? = nil) {
    self.url = url
    self.scope = scope
    self.version = version
  }

  deinit { scope?.stopAccessingSecurityScopedResource() }
}

final class IOSMusicLibrary: NSObject, UIDocumentPickerDelegate {
  private struct Folder: Codable {
    let name: String
    let bookmark: Data
  }

  private struct PickerRequest {
    let controller: UIDocumentPickerViewController
    let mode: String
    let replacement: String?
    let result: FlutterResult
  }

  private enum LibraryError: Error {
    case invalidReference, folderUnavailable, unavailable, notDownloaded, partialScan
  }

  private let fm = FileManager.default
  private let queue = DispatchQueue(label: "ls.bloomee.library", qos: .utility)
  private let libraryKey = "bloomee.music.systemLibrary"
  private var leases: [String: IOSMusicLease] = [:]
  private var pendingPicker: PickerRequest?
  private var pickerWatchdog: Timer?
  private var pickerDetachedAt: TimeInterval?
  private let keys: Set<URLResourceKey> = [
    .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey,
    .ubiquitousItemDownloadingStatusKey, .fileSizeKey, .contentModificationDateKey,
  ]
  private let extensions: Set<String> = [
    "mp3", "flac", "m4a", "mp4", "ogg", "opus", "wav", "aac", "aiff", "aif",
    "wv", "ape", "mpc", "oga", "spx", "wma", "webm", "caf", "alac",
  ]

  init(messenger: FlutterBinaryMessenger) {
    super.init()
    FlutterMethodChannel(name: "ls.bloomee/ios_music", binaryMessenger: messenger)
      .setMethodCallHandler { [self] call, result in handle(call, result) }
    FlutterMethodChannel(name: "ls.bloomee/stem_export", binaryMessenger: messenger)
      .setMethodCallHandler { [self] call, result in
        guard call.method == "save" || call.method == "saveEffect" else {
          result(FlutterMethodNotImplemented); return
        }
        let args = call.arguments as? [String: String] ?? [:]
        let effects = call.method == "saveEffect"
        exportAudio(args["path"], prefix: effects ? "bloomee_effect_export_" : "bloomee_stem_export_",
                    extensionName: effects ? "wav" : "flac", result: result)
      }
  }

  private func bookmarksFile() throws -> URL {
    let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: true)
    var folder = support.appendingPathComponent("LocalFolderAccess", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try folder.setResourceValues(values)
    return folder.appendingPathComponent("bookmarks.plist")
  }

  private lazy var folders: [String: Folder] = {
    guard let file = try? bookmarksFile(), let data = try? Data(contentsOf: file) else { return [:] }
    return (try? PropertyListDecoder().decode([String: Folder].self, from: data)) ?? [:]
  }()

  private func setFolder(_ folder: Folder?, for id: String) throws {
    var all = folders
    all[id] = folder
    let data = try PropertyListEncoder().encode(all)
    try data.write(to: bookmarksFile(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    folders = all
  }

  private func managedRoot() throws -> URL {
    let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: true)
    let root = support.appendingPathComponent("ImportedMusic", isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func inboxRoot() throws -> URL {
    let documents = try fm.url(for: .documentDirectory, in: .userDomainMask,
                               appropriateFor: nil, create: true)
    let inbox = documents.appendingPathComponent("Bloomee Imports", isDirectory: true)
    try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
    let values = try inbox.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink != true else { throw LibraryError.unavailable }
    return inbox
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "importFiles", "importFolder", "linkFolder":
      pick(call.method, replacement: args["id"] as? String, result: result)
    case "setSystemLibrary":
      if args["enabled"] as? Bool != true {
        UserDefaults.standard.set(false, forKey: libraryKey)
        result("off")
        return
      }
      MPMediaLibrary.requestAuthorization { status in
        DispatchQueue.main.async {
          UserDefaults.standard.set(status == .authorized, forKey: self.libraryKey)
          result(status == .authorized ? "on" : "denied")
        }
      }
    case "openSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      result(nil)
    case "systemState":
      if !UserDefaults.standard.bool(forKey: libraryKey) { result("off") }
      else { result(MPMediaLibrary.authorizationStatus() == .authorized ? "on" : "denied") }
    case "systemTrackDetails":
      guard let uri = args["uri"] as? String, let url = URL(string: uri),
            url.scheme == "bloomee-ios", url.host == "system" else {
        result(flutterError(LibraryError.invalidReference))
        return
      }
      resolveAsync(uri, materialize: false) { [self] outcome in
        switch outcome {
        case .success(let lease):
          Task { @MainActor in
            result(await Self.inspectSystemAudio(lease.url))
          }
        case .failure(let error): result(flutterError(error))
        }
      }
    default:
      queue.async { [self] in
        do {
          let value: Any?
          switch call.method {
          case "folders":
            // Make the Files-based fallback available without requiring a successful picker.
            _ = try? inboxRoot()
            value = folders.sorted { $0.value.name < $1.value.name }.map { ["id": $0.key, "name": $0.value.name] }
          case "unlinkFolder":
            if let id = args["id"] as? String { try setFolder(nil, for: id) }
            value = nil
          case "scan": value = scan()
          case "importInbox":
            value = try importMusic([inboxRoot()], directory: true, locallyOwned: true, rejected: 0)
          case "acquireMetadata", "acquirePlayback", "acquirePreload", "acquireStemSource":
            let uri = args["uri"] as? String ?? ""
            if call.method == "acquireStemSource" {
              guard let url = URL(string: uri), url.scheme == "bloomee-ios",
                    url.host == "managed" || url.host == "folder" else {
                throw LibraryError.invalidReference
              }
            }
            let lease = try resolve(uri, materialize: call.method == "acquirePlayback")
            guard lease.url.isFileURL else { throw LibraryError.invalidReference }
            let token = UUID().uuidString
            leases[token] = lease
            value = ["token": token, "path": lease.url.path]
          case "readArtwork":
            guard let token = args["token"] as? String, let lease = leases[token] else {
              throw LibraryError.invalidReference
            }
            Task { @MainActor in
              let artwork = await Self.readArtwork(lease.url)
              withExtendedLifetime(lease) {
                result(artwork.map { FlutterStandardTypedData(bytes: $0) })
              }
            }
            return
          case "readSidecarLyrics":
            guard let token = args["token"] as? String, let lease = leases[token] else {
              throw LibraryError.invalidReference
            }
            let format = args["format"] as? String ?? "lrc"
            value = lyricCandidates(lease.url, format: format).lazy.compactMap { item -> Data? in
              guard let values = try? item.resourceValues(forKeys: self.keys),
                    values.isRegularFile == true, !self.isPlaceholder(values) else { return nil }
              return try? self.coordinated(item) { try self.readCompanion($0, limit: 1024 * 1024) }
            }.first.map { FlutterStandardTypedData(bytes: $0) }
          case "releaseAccess":
            if let token = args["token"] as? String { leases.removeValue(forKey: token) }
            value = nil
          case "deleteManaged":
            let lease = try resolve(args["uri"] as? String ?? "", managedOnly: true)
            try fm.removeItem(at: lease.url)
            // Only these exact companion names belong to the imported copy.
            let parent = lease.url.deletingLastPathComponent()
            for companion in lyricCandidates(lease.url) + coverCandidates(lease.url) {
              try? fm.removeItem(at: companion)
            }
            if (try? fm.contentsOfDirectory(atPath: parent.path).isEmpty) == true {
              try? fm.removeItem(at: parent)
            }
            value = nil
          default: value = FlutterMethodNotImplemented
          }
          DispatchQueue.main.async { result(value) }
        } catch LibraryError.notDownloaded where call.method == "acquireStemSource" {
          DispatchQueue.main.async {
            result(FlutterError(code: "stem_source_not_downloaded", message: nil, details: nil))
          }
        } catch {
          DispatchQueue.main.async { result(self.flutterError(error)) }
        }
      }
    }
  }

  private func flutterError(_ error: Error) -> FlutterError {
    FlutterError(code: "ios_music", message: String(describing: error), details: nil)
  }

  @MainActor
  private static func readArtwork(_ url: URL) async -> Data? {
    let asset = AVURLAsset(url: url)
    guard let metadata = try? await asset.load(.commonMetadata) else { return nil }
    for item in metadata where item.commonKey == .commonKeyArtwork {
      guard let bytes = try? await item.load(.dataValue), bytes.count <= 16 * 1024 * 1024,
            let image = UIImage(data: bytes) else { continue }
      let largest = max(image.size.width, image.size.height)
      guard largest > 0 else { continue }
      let scale = min(1, 512 / largest)
      let size = CGSize(width: max(1, image.size.width * scale),
                        height: max(1, image.size.height * scale))
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
        image.draw(in: CGRect(origin: .zero, size: size))
      }
    }
    return nil
  }

  private static func inspectSystemAudio(_ url: URL) async -> [String: Any] {
    var info: [String: Any] = ["location": url.isFileURL ? url.path : url.absoluteString]
    if url.isFileURL {
      info["fileName"] = url.lastPathComponent
      if let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        info["sizeBytes"] = bytes
      }
    }
    let asset = AVURLAsset(url: url)
    guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
          let track = tracks.first else { return info }
    if let bitrate = try? await track.load(.estimatedDataRate), bitrate.isFinite, bitrate > 0,
       bitrate <= Float(UInt32.max) {
      info["audioBitrateKbps"] = max(1, Int((bitrate / 1000).rounded()))
    }
    if let descriptions = try? await track.load(.formatDescriptions),
       let description = descriptions.first,
       let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
      switch format.mFormatID {
      case kAudioFormatLinearPCM:
        info["codec"] = "PCM"
        if format.mBitsPerChannel > 0 { info["bitDepth"] = Int(format.mBitsPerChannel) }
      case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2:
        info["codec"] = "AAC"
      case kAudioFormatAppleLossless: info["codec"] = "ALAC"
      case kAudioFormatFLAC: info["codec"] = "FLAC"
      case kAudioFormatMPEGLayer3: info["codec"] = "MP3"
      default: break
      }
      if format.mSampleRate.isFinite, format.mSampleRate > 0, format.mSampleRate <= Double(UInt32.max) {
        info["sampleRateHz"] = Int(format.mSampleRate.rounded())
      }
      if format.mChannelsPerFrame > 0 { info["channels"] = Int(format.mChannelsPerFrame) }
    }
    return info
  }

  private func pick(_ mode: String, replacement: String?, result: @escaping FlutterResult) {
    let files = mode == "importFiles"
    let types = files ? [.audio] + extensions.compactMap { UTType(filenameExtension: $0) } : [.folder]
    // Songs are imported copies, not bookmarks to the provider's originals.
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: files)
    picker.allowsMultipleSelection = files
    presentPicker(picker, mode: mode, replacement: replacement, result: result)
  }

  private func exportAudio(_ path: String?, prefix: String, extensionName: String,
                           result: @escaping FlutterResult) {
    do {
      guard let path else { throw LibraryError.invalidReference }
      let root = try fm.url(for: .cachesDirectory, in: .userDomainMask,
                            appropriateFor: nil, create: false).resolvingSymlinksInPath()
      let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
      let stage = file.deletingLastPathComponent()
      guard stage.deletingLastPathComponent().path == root.path,
            stage.lastPathComponent.hasPrefix(prefix),
            file.pathExtension == extensionName,
            try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
        throw LibraryError.invalidReference
      }
      let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
      presentPicker(picker, mode: "exportAudio", replacement: nil, result: result)
    } catch {
      result(flutterError(error))
    }
  }

  private func presentPicker(_ picker: UIDocumentPickerViewController, mode: String,
                             replacement: String?, result: @escaping FlutterResult) {
    guard pendingPicker == nil else {
      result(FlutterError(code: "picker_busy", message: nil, details: nil))
      return
    }
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    guard var presenter = scene?.keyWindow?.rootViewController else {
      result(FlutterError(code: "no_active_scene", message: nil, details: nil))
      return
    }
    while let presented = presenter.presentedViewController { presenter = presented }
    picker.delegate = self
    pendingPicker = PickerRequest(controller: picker, mode: mode, replacement: replacement, result: result)
    presenter.present(picker, animated: true)
    watchPicker(picker)
  }

  private func takePicker(_ controller: UIDocumentPickerViewController) -> PickerRequest? {
    guard let request = pendingPicker, request.controller === controller else { return nil }
    pendingPicker = nil
    pickerWatchdog?.invalidate()
    pickerWatchdog = nil
    pickerDetachedAt = nil
    return request
  }

  private func watchPicker(_ picker: UIDocumentPickerViewController) {
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self, weak picker] _ in
      DispatchQueue.main.async { [weak self, weak picker] in
        guard let self, let picker, self.pendingPicker?.controller === picker else { return }
        if picker.presentingViewController != nil {
          self.pickerDetachedAt = nil
          return
        }
        // A host can dismiss the picker without forwarding either callback.
        // Give normal delegate delivery time before unlocking the Flutter action.
        let now = ProcessInfo.processInfo.systemUptime
        if let detachedAt = self.pickerDetachedAt {
          if now - detachedAt >= 1.5 {
            self.takePicker(picker)?.result(FlutterError(
              code: "picker_no_result", message: "The file picker closed without returning a selection.", details: nil))
          }
        } else {
          self.pickerDetachedAt = now
        }
      }
    }
    pickerWatchdog = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    takePicker(controller)?.result(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let request = takePicker(controller) else { return }
    let mode = request.mode
    let replacement = request.replacement
    let result = request.result
    if mode == "exportAudio" {
      result(!urls.isEmpty)
      return
    }
    let files = mode == "importFiles"
    let sources = urls.compactMap { url -> IOSMusicLease? in
      guard url.isFileURL else { return nil }
      // Copies delivered by the picker don't need a security-scoped lease.
      if files { return IOSMusicLease(url) }
      guard url.startAccessingSecurityScopedResource() else { return nil }
      return IOSMusicLease(url, scope: url)
    }
    queue.async { [self] in
      let value: Any
      do {
        if mode == "linkFolder" {
          guard let url = sources.first?.url else { throw LibraryError.folderUnavailable }
          let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
          let existing = folders.first { (try? resolveBookmark($0.value.bookmark).0) == url }?.key
          let id = replacement ?? existing ?? UUID().uuidString
          try setFolder(Folder(name: url.lastPathComponent, bookmark: bookmark), for: id)
          value = ["id": id]
        } else {
          value = try importMusic(sources.map(\.url), directory: mode == "importFolder",
                                  locallyOwned: files, rejected: urls.count - sources.count)
        }
      } catch { value = flutterError(error) }
      withExtendedLifetime(sources) {}
      DispatchQueue.main.async { result(value) }
    }
  }

  private func importMusic(_ urls: [URL], directory: Bool, locallyOwned: Bool,
                           rejected: Int) throws -> [String: Int] {
    let root = try managedRoot()
    var imported = 0, duplicate = 0, failed = rejected
    // Staging entries are hidden from the index until the copy is complete.
    for url in urls {
      let handle: (URL) -> Void = { source in
        do {
          let copyFile = { (item: URL) in try self.copy(item, to: root) }
          let copied = try locallyOwned ? copyFile(source) : self.coordinated(source, .withoutChanges, copyFile)
          if copied { imported += 1 } else { duplicate += 1 }
        } catch { failed += 1 }
      }
      if directory {
        do {
          let visit = { (folder: URL) in
            // Coordinate the directory once; do not nest file coordination.
            try self.walk(folder) { source, _ in
              do {
                if try self.copy(source, to: root, includeCompanions: true) { imported += 1 }
                else { duplicate += 1 }
              } catch { failed += 1 }
            }
          }
          let complete = try locallyOwned ? visit(url) : coordinated(url, .withoutChanges, visit)
          if !complete { failed += 1 }
        } catch { failed += 1 }
      } else if extensions.contains(url.pathExtension.lowercased()) { handle(url) }
      else { failed += 1 }
    }
    return ["imported": imported, "duplicate": duplicate, "failed": failed]
  }

  private func copy(_ source: URL, to root: URL, includeCompanions: Bool = false) throws -> Bool {
    let values = try source.resourceValues(forKeys: keys)
    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw LibraryError.unavailable }
    let staging = root.appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: staging) }
    let copy = staging.appendingPathComponent(source.lastPathComponent)
    try fm.copyItem(at: source, to: copy)
    let handle = try FileHandle(forReadingFrom: copy)
    defer { try? handle.close() }
    var hash = SHA256()
    while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty { hash.update(data: data) }
    let name = hash.finalize().map { String(format: "%02x", Int($0)) }.joined()
    let destination = root.appendingPathComponent(name, isDirectory: true)
    if fm.fileExists(atPath: destination.path) {
      if includeCompanions, let existing = try? fm.contentsOfDirectory(at: destination,
          includingPropertiesForKeys: nil).first(where: { extensions.contains($0.pathExtension.lowercased()) }) {
        copyCompanions(source, to: existing)
      }
      return false
    }
    if includeCompanions { copyCompanions(source, to: copy) }
    try fm.moveItem(at: staging, to: destination)
    // Imports should remain readable when the device locks after first unlock.
    try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                          ofItemAtPath: destination.appendingPathComponent(source.lastPathComponent).path)
    return true
  }

  private func lyricCandidates(_ audio: URL, format: String? = nil) -> [URL] {
    let extensions = ["ttml", "TTML", "Ttml", "lrc", "LRC", "Lrc", "lRc", "lrC", "LRc", "lRC", "LrC"]
    return extensions.filter { format == nil || $0.lowercased() == format }.map {
      audio.deletingPathExtension().appendingPathExtension($0)
    }
  }

  private func coverCandidates(_ audio: URL) -> [URL] {
    let parent = audio.deletingLastPathComponent()
    return ["cover", "Cover", "folder", "Folder", "front", "Front", "album", "Album"].flatMap { stem in
      ["jpg", "jpeg", "png", "webp", "JPG", "JPEG", "PNG", "WEBP"].map {
        parent.appendingPathComponent("\(stem).\($0)")
      }
    }
  }

  private func readCompanion(_ url: URL, limit: Int) throws -> Data? {
    let values = try url.resourceValues(forKeys: keys)
    guard values.isRegularFile == true, values.isSymbolicLink != true, !isPlaceholder(values),
          let size = values.fileSize, size > 0, size <= limit else { return nil }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let bytes = try file.read(upToCount: limit + 1), bytes.count <= limit else { return nil }
    return bytes
  }

  private func copyCompanions(_ source: URL, to audio: URL) {
    for format in ["ttml", "lrc"] where !lyricCandidates(audio, format: format).contains(where: { fm.fileExists(atPath: $0.path) }) {
      for item in lyricCandidates(source, format: format) {
        guard let data = try? readCompanion(item, limit: 1024 * 1024) else { continue }
        try? data.write(to: audio.deletingPathExtension().appendingPathExtension(format), options: .atomic)
        break
      }
    }
    if !coverCandidates(audio).contains(where: { fm.fileExists(atPath: $0.path) }) {
      for item in coverCandidates(source) {
        guard let data = try? readCompanion(item, limit: 16 * 1024 * 1024) else { continue }
        try? data.write(to: audio.deletingLastPathComponent().appendingPathComponent(item.lastPathComponent), options: .atomic)
        break
      }
    }
  }

  private func resolveBookmark(_ data: Data) throws -> (URL, Bool) {
    var stale = false
    let url = try URL(resolvingBookmarkData: data, options: .withoutUI,
                      relativeTo: nil, bookmarkDataIsStale: &stale)
    return (url, stale)
  }

  private func folderLease(_ id: String) throws -> IOSMusicLease {
    guard let folder = folders[id] else { throw LibraryError.folderUnavailable }
    let (url, stale) = try resolveBookmark(folder.bookmark)
    guard url.startAccessingSecurityScopedResource() else { throw LibraryError.folderUnavailable }
    let lease = IOSMusicLease(url, scope: url)
    if stale {
      let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      try setFolder(Folder(name: url.lastPathComponent, bookmark: data), for: id)
    }
    return lease
  }

  private func coordinated<T>(_ url: URL, _ options: NSFileCoordinator.ReadingOptions = .withoutChanges,
                              _ read: (URL) throws -> T) throws -> T {
    var coordinationError: NSError?
    var value: Result<T, Error>?
    NSFileCoordinator().coordinate(readingItemAt: url, options: options, error: &coordinationError) { item in
      value = Result { try read(item) }
    }
    if let error = coordinationError { throw error }
    guard let value else { throw LibraryError.unavailable }
    return try value.get()
  }

  private func walk(_ root: URL, visit: (URL, URLResourceValues) throws -> Void) throws -> Bool {
    var complete = true
    guard let entries = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                      options: [.skipsHiddenFiles], errorHandler: { _, _ in
      complete = false
      return true
    }) else { throw LibraryError.partialScan }
    for case let url as URL in entries {
      do {
        let values = try url.resourceValues(forKeys: keys)
        if values.isSymbolicLink == true { entries.skipDescendants(); continue }
        guard values.isRegularFile == true, extensions.contains(url.pathExtension.lowercased()) else { continue }
        try visit(url, values)
      } catch { complete = false }
    }
    return complete
  }

  private func scan() -> [String: Any] {
    var entries: [[String: Any]] = []
    var complete: [String] = []
    var unavailable: [String] = []
    var directoryVersions: [URL: Int64] = [:]
    for id in ["managed"] + folders.keys.sorted() {
      do {
        let lease = try id == "managed" ? IOSMusicLease(managedRoot()) : folderLease(id)
        let options: NSFileCoordinator.ReadingOptions = [.withoutChanges, .immediatelyAvailableMetadataOnly]
        let ok = try withExtendedLifetime(lease) {
          try coordinated(lease.url, options) { root in
            try walk(root) { url, values in
              let path = Array(url.pathComponents.dropFirst(root.pathComponents.count))
              guard !path.isEmpty else { return }
              let parent = url.deletingLastPathComponent()
              let directoryVersion = directoryVersions[parent] ?? {
                let date = try? parent.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                let version = Int64((date?.timeIntervalSince1970 ?? 0) * 1000)
                directoryVersions[parent] = version
                return version
              }()
              entries.append(["kind": id == "managed" ? "managed" : "folder", "source": id,
                              "path": path, "title": url.deletingPathExtension().lastPathComponent,
                              "size": values.fileSize ?? 0,
                              "mtime": Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000),
                              "directoryMtime": directoryVersion,
                              "offline": self.isPlaceholder(values)])
            }
          }
        }
        if ok { complete.append(id) } else { unavailable.append(id) }
      } catch { unavailable.append(id) }
    }

    var cloud = 0, protected = 0, unreadable = 0
    var system = "off"
    if UserDefaults.standard.bool(forKey: libraryKey) {
      if MPMediaLibrary.authorizationStatus() == .authorized {
        system = "on"
        if let items = MPMediaQuery.songs().items {
          for item in items {
            if item.hasProtectedAsset { protected += 1; continue }
            if item.isCloudItem { cloud += 1; continue }
            guard let url = item.assetURL, ["ipod-library", "file"].contains(url.scheme ?? "") else {
              unreadable += 1
              continue
            }
            guard AVURLAsset(url: url).isPlayable else { unreadable += 1; continue }
            let seconds = item.playbackDuration
            let milliseconds = seconds.isFinite && seconds > 0 ? Int64(seconds * 1000) : 0
            entries.append(["kind": "system", "source": "system", "path": [String(item.persistentID)],
                            "title": item.title ?? "", "artist": item.artist ?? "", "album": item.albumTitle ?? "",
                            "duration": milliseconds])
          }
          complete.append("system")
        }
      } else { system = "denied" }
    } else { complete.append("system") }
    return ["entries": entries, "complete": complete, "unavailable": unavailable,
            "system": system, "cloud": cloud, "protected": protected, "unreadable": unreadable]
  }

  func resolveAsync(_ uri: String, materialize: Bool = true,
                    completion: @escaping (Result<IOSMusicLease, Error>) -> Void) {
    queue.async { [self] in
      let value = Result { try resolve(uri, materialize: materialize) }
      DispatchQueue.main.async { completion(value) }
    }
  }

  private func isPlaceholder(_ values: URLResourceValues) -> Bool {
    values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus != .current &&
      values.ubiquitousItemDownloadingStatus != .downloaded
  }

  private func resolve(_ uri: String, materialize: Bool = true, managedOnly: Bool = false) throws -> IOSMusicLease {
    guard let url = URL(string: uri) else { throw LibraryError.invalidReference }
    if url.isFileURL && !managedOnly { return IOSMusicLease(url) }
    guard url.scheme == "bloomee-ios", let kind = url.host,
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      throw LibraryError.invalidReference
    }
    let path = try components.percentEncodedPath.split(separator: "/").map { part -> String in
      guard let value = String(part).removingPercentEncoding, !value.isEmpty,
            value != ".", value != "..", !value.contains("/"), !value.contains("\0") else {
        throw LibraryError.invalidReference
      }
      return value
    }
    if kind == "system", !managedOnly, path.count == 1, let id = UInt64(path[0]),
       UserDefaults.standard.bool(forKey: libraryKey), MPMediaLibrary.authorizationStatus() == .authorized {
      let query = MPMediaQuery.songs()
      query.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: id), forProperty: MPMediaItemPropertyPersistentID))
      guard let item = query.items?.first, !item.isCloudItem, !item.hasProtectedAsset,
            let asset = item.assetURL, ["ipod-library", "file"].contains(asset.scheme ?? "") else {
        throw LibraryError.unavailable
      }
      let date = item.dateAdded.timeIntervalSince1970
      return IOSMusicLease(asset, version: "\(asset.absoluteString):\(date):\(item.playbackDuration)")
    }

    let root: URL
    let scoped: IOSMusicLease?
    switch kind {
    case "managed" where path.count == 2:
      guard path[0].count == 64, path[0].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
        throw LibraryError.invalidReference
      }
      root = try managedRoot()
      scoped = nil
    case "folder" where !managedOnly && path.count >= 2:
      let lease = try folderLease(path[0])
      root = lease.url
      scoped = lease
    default: throw LibraryError.invalidReference
    }
    let relative = kind == "folder" ? Array(path.dropFirst()) : path
    var file = root
    for component in relative {
      file = file.appendingPathComponent(component)
      guard (try file.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true else {
        throw LibraryError.invalidReference
      }
    }
    let options: NSFileCoordinator.ReadingOptions = materialize ? .withoutChanges : [.withoutChanges, .immediatelyAvailableMetadataOnly]
    return try withExtendedLifetime(scoped) {
      try coordinated(file, options) { item in
        guard item.resolvingSymlinksInPath().pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents) else {
          throw LibraryError.invalidReference
        }
        let values = try item.resourceValues(forKeys: keys)
        guard values.isRegularFile == true else { throw LibraryError.unavailable }
        if isPlaceholder(values) {
          if materialize { try fm.startDownloadingUbiquitousItem(at: item) }
          throw LibraryError.notDownloaded
        }
        if let scoped {
          guard scoped.url.startAccessingSecurityScopedResource() else { throw LibraryError.folderUnavailable }
          return IOSMusicLease(item, scope: scoped.url)
        }
        return IOSMusicLease(item)
      }
    }
  }
}
