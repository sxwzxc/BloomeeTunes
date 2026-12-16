import AVFoundation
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

  private enum LibraryError: Error {
    case invalidReference, folderUnavailable, unavailable, notDownloaded, partialScan
  }

  private let fm = FileManager.default
  private let queue = DispatchQueue(label: "ls.bloomee.library", qos: .utility)
  private let libraryKey = "bloomee.music.systemLibrary"
  private var leases: [String: IOSMusicLease] = [:]
  private var pendingPicker: (String, FlutterResult)?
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
    default:
      queue.async { [self] in
        do {
          let value: Any?
          switch call.method {
          case "folders":
            value = folders.sorted { $0.value.name < $1.value.name }.map { ["id": $0.key, "name": $0.value.name] }
          case "unlinkFolder":
            if let id = args["id"] as? String { try setFolder(nil, for: id) }
            value = nil
          case "scan": value = scan()
          case "acquireMetadata", "acquirePlayback", "acquirePreload":
            let lease = try resolve(args["uri"] as? String ?? "", materialize: call.method == "acquirePlayback")
            guard lease.url.isFileURL else { throw LibraryError.invalidReference }
            let token = UUID().uuidString
            leases[token] = lease
            value = ["token": token, "path": lease.url.path]
          case "releaseAccess":
            if let token = args["token"] as? String { leases.removeValue(forKey: token) }
            value = nil
          case "deleteManaged":
            let lease = try resolve(args["uri"] as? String ?? "", managedOnly: true)
            try fm.removeItem(at: lease.url)
            // This is a content-hash directory; remove it only when empty.
            let parent = lease.url.deletingLastPathComponent()
            if (try? fm.contentsOfDirectory(atPath: parent.path).isEmpty) == true {
              try? fm.removeItem(at: parent)
            }
            value = nil
          default: value = FlutterMethodNotImplemented
          }
          DispatchQueue.main.async { result(value) }
        } catch {
          DispatchQueue.main.async { result(self.flutterError(error)) }
        }
      }
    }
  }

  private func flutterError(_ error: Error) -> FlutterError {
    FlutterError(code: "ios_music", message: String(describing: error), details: nil)
  }

  private var replacementFolder: String?

  private func pick(_ mode: String, replacement: String?, result: @escaping FlutterResult) {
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
    let files = mode == "importFiles"
    let types = files ? [.audio] + extensions.compactMap { UTType(filenameExtension: $0) } : [.folder]
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
    picker.allowsMultipleSelection = files
    picker.delegate = self
    pendingPicker = (mode, result)
    replacementFolder = replacement
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let pending = pendingPicker
    pendingPicker = nil
    replacementFolder = nil
    pending?.1(nil)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let (mode, result) = pendingPicker else { return }
    let replacement = replacementFolder
    replacementFolder = nil
    // Start access before moving work off the picker callback.
    let scoped = urls.compactMap { url in
      url.startAccessingSecurityScopedResource() ? IOSMusicLease(url, scope: url) : nil
    }
    queue.async { [self] in
      let value: Any
      do {
        guard !scoped.isEmpty else { throw LibraryError.folderUnavailable }
        if mode == "linkFolder", let url = scoped.first?.url {
          let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
          let existing = folders.first { (try? resolveBookmark($0.value.bookmark).0) == url }?.key
          let id = replacement ?? existing ?? UUID().uuidString
          try setFolder(Folder(name: url.lastPathComponent, bookmark: bookmark), for: id)
          value = ["id": id]
        } else {
          value = try importMusic(scoped.map(\.url), directory: mode == "importFolder", rejected: urls.count - scoped.count)
        }
      } catch { value = flutterError(error) }
      withExtendedLifetime(scoped) {}
      DispatchQueue.main.async {
        self.pendingPicker = nil
        result(value)
      }
    }
  }

  private func importMusic(_ urls: [URL], directory: Bool, rejected: Int) throws -> [String: Int] {
    let root = try managedRoot()
    var imported = 0, duplicate = 0, failed = rejected
    // Staging entries are hidden from the index until the copy is complete.
    for url in urls {
      let handle: (URL) -> Void = { source in
        do {
          let copied = try self.coordinated(source) { try self.copy($0, to: root) }
          if copied { imported += 1 } else { duplicate += 1 }
        } catch { failed += 1 }
      }
      if directory {
        do {
          let complete = try coordinated(url) { folder in
            // Coordinate the directory once; do not nest file coordination.
            try self.walk(folder) { source, _ in
              do {
                if try self.copy(source, to: root) { imported += 1 } else { duplicate += 1 }
              } catch { failed += 1 }
            }
          }
          if !complete { failed += 1 }
        } catch { failed += 1 }
      } else if extensions.contains(url.pathExtension.lowercased()) { handle(url) }
      else { failed += 1 }
    }
    return ["imported": imported, "duplicate": duplicate, "failed": failed]
  }

  private func copy(_ source: URL, to root: URL) throws -> Bool {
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
    if fm.fileExists(atPath: destination.path) { return false }
    try fm.moveItem(at: staging, to: destination)
    // Imports should remain readable when the device locks after first unlock.
    try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                          ofItemAtPath: destination.appendingPathComponent(source.lastPathComponent).path)
    return true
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
    for id in ["managed"] + folders.keys.sorted() {
      do {
        let lease = try id == "managed" ? IOSMusicLease(managedRoot()) : folderLease(id)
        let options: NSFileCoordinator.ReadingOptions = [.withoutChanges, .immediatelyAvailableMetadataOnly]
        let ok = try withExtendedLifetime(lease) {
          try coordinated(lease.url, options) { root in
            try walk(root) { url, values in
              let path = Array(url.pathComponents.dropFirst(root.pathComponents.count))
              guard !path.isEmpty else { return }
              entries.append(["kind": id == "managed" ? "managed" : "folder", "source": id,
                              "path": path, "title": url.deletingPathExtension().lastPathComponent,
                              "size": values.fileSize ?? 0,
                              "mtime": Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000),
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
