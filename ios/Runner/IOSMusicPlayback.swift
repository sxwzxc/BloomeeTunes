import AVFoundation
import Flutter

// AVPlayer owns playback only. audio_service owns Now Playing and remote commands.
final class IOSMusicPlayback: NSObject, FlutterStreamHandler {
  private let library: IOSMusicLibrary
  private var event: FlutterEventSink?
  private var session: Int?
  private var player: AVPlayer?
  private var lease: IOSMusicLease?
  private var tick: Any?
  private var end: NSObjectProtocol?
  private var failed: NSObjectProtocol?
  private var itemStatus: NSKeyValueObservation?
  private var clockStatus: NSKeyValueObservation?
  private var openTask: Task<Void, Never>?
  private var wantsPlay = false
  private var looping = false
  private var speed: Float = 1
  private var ended = false
  private var durationMs = 0
  private var seeking = 0

  private init(library: IOSMusicLibrary) { self.library = library }

  static func register(messenger: FlutterBinaryMessenger, library: IOSMusicLibrary) {
    let playback = IOSMusicPlayback(library: library)
    FlutterEventChannel(name: "ls.bloomee/ios_playback_events", binaryMessenger: messenger)
      .setStreamHandler(playback)
    FlutterMethodChannel(name: "ls.bloomee/ios_playback", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in playback.handle(call, result) }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    event = events
    publish()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    event = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let id = args["session"] as? Int else { result(nil); return }
    if call.method == "open", let uri = args["uri"] as? String {
      close()
      session = id
      speed = (args["speed"] as? NSNumber)?.floatValue ?? 1
      library.resolveAsync(uri) { [self] resolved in
        guard session == id else { result(nil); return }
        switch resolved {
        case .failure(let error): result(playbackError(error))
        case .success(let access):
          openTask = Task { @MainActor [self] in
            do {
              let asset = AVURLAsset(url: access.url)
              let (playable, duration) = try await asset.load(.isPlayable, .duration)
              guard !Task.isCancelled, session == id else { result(nil); return }
              guard playable else { throw PlaybackError.unplayable }
              durationMs = milliseconds(duration)
              lease = access
              let item = AVPlayerItem(asset: asset)
              item.audioTimePitchAlgorithm = .spectral
              let p = AVPlayer(playerItem: item)
              player = p
              p.defaultRate = speed
              looping = args["loop"] as? Bool ?? false
              p.volume = (args["volume"] as? NSNumber)?.floatValue ?? 1
              let start = args["position"] as? Int ?? 0
              if start > 0 { _ = await p.seek(to: time(min(start, durationMs)), toleranceBefore: .zero, toleranceAfter: .zero) }
              guard !Task.isCancelled, session == id else { result(nil); return }
              observe(p, item: item, id: id)
              wantsPlay = args["play"] as? Bool ?? false
              if wantsPlay { p.playImmediately(atRate: speed) }
              result(snapshot())
            } catch {
              result(session == id ? playbackError(error) : nil)
            }
          }
        }
      }
      return
    }
    guard session == id else { result(nil); return }
    if call.method == "close" { close(); result(nil); return }
    if call.method == "speed" {
      speed = (args["value"] as? NSNumber)?.floatValue ?? 1
      player?.defaultRate = speed
      if wantsPlay { player?.playImmediately(atRate: speed) }
      publish()
      result(nil)
      return
    }
    guard let player else { result(nil); return }
    switch call.method {
    case "play":
      wantsPlay = true
      player.playImmediately(atRate: speed)
    case "pause":
      wantsPlay = false
      player.pause()
    case "seek":
      ended = false
      seeking += 1
      let epoch = seeking
      let position = args["position"] as? Int ?? 0
      player.seek(to: time(position), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
        DispatchQueue.main.async {
          if let self, self.session == id, self.seeking == epoch { self.publish() }
          result(nil)
        }
      }
      return
    case "volume": player.volume = (args["value"] as? NSNumber)?.floatValue ?? 1
    case "loop": looping = args["value"] as? Bool ?? false
    default: result(FlutterMethodNotImplemented); return
    }
    publish()
    result(nil)
  }

  private func observe(_ player: AVPlayer, item: AVPlayerItem, id: Int) {
    tick = player.addPeriodicTimeObserver(forInterval: time(80), queue: .main) { [weak self] _ in
      if self?.session == id { self?.publish() }
    }
    itemStatus = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
      DispatchQueue.main.async {
        guard let self, self.session == id else { return }
        if item.status == .failed { self.fail(item.error) } else { self.publish() }
      }
    }
    clockStatus = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
      DispatchQueue.main.async { if self?.session == id { self?.publish() } }
    }
    end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
      guard let self, self.session == id, !self.ended else { return }
      if self.looping {
        self.player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] done in
          DispatchQueue.main.async {
            guard done, let self, self.session == id, self.wantsPlay else { return }
            self.player?.playImmediately(atRate: self.speed)
            self.publish()
          }
        }
      } else {
        self.wantsPlay = false
        self.ended = true
        self.publish()
      }
    }
    failed = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] note in
      if self?.session == id { self?.fail(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error) }
    }
  }

  private func close() {
    session = nil
    openTask?.cancel()
    openTask = nil
    itemStatus = nil
    clockStatus = nil
    if let tick { player?.removeTimeObserver(tick) }
    if let end { NotificationCenter.default.removeObserver(end) }
    if let failed { NotificationCenter.default.removeObserver(failed) }
    tick = nil
    end = nil
    failed = nil
    player?.pause()
    player?.replaceCurrentItem(with: nil)
    player = nil
    lease = nil
    wantsPlay = false
    looping = false
    ended = false
    durationMs = 0
    seeking = 0
  }

  private func snapshot() -> [String: Any] {
    guard let session, let player, let item = player.currentItem else { return [:] }
    let buffering = item.status == .unknown || (wantsPlay && player.timeControlStatus == .waitingToPlayAtSpecifiedRate)
    let loaded = item.loadedTimeRanges.map { milliseconds(CMTimeRangeGetEnd($0.timeRangeValue)) }.max() ?? 0
    return ["session": session, "position": milliseconds(player.currentTime()), "duration": durationMs,
            "buffered": loaded, "playing": !ended && wantsPlay && player.timeControlStatus == .playing,
            "buffering": !ended && buffering, "ended": ended, "rate": Double(player.rate)]
  }

  private func publish() {
    let state = snapshot()
    if !state.isEmpty { event?(state) }
  }

  private func fail(_ error: Error?) {
    guard let session else { return }
    event?(["session": session, "error": error?.localizedDescription ?? "AVPlayer failed"])
    close()
  }

  private enum PlaybackError: Error { case unplayable }

  private func playbackError(_ error: Error) -> FlutterError {
    FlutterError(code: "ios_playback", message: String(describing: error), details: nil)
  }

  private func time(_ ms: Int) -> CMTime { CMTime(value: Int64(ms), timescale: 1000) }

  private func milliseconds(_ time: CMTime) -> Int {
    let seconds = time.seconds
    return seconds.isFinite && seconds >= 0 ? Int(seconds * 1000) : 0
  }
}
