import AVFoundation
import CoreHaptics
import Flutter
import UIKit

private func usesEnhancedHaptics(_ args: [String: Any]) -> Bool {
  let backend = args["analysisBackend"] as? String
  return backend == "RUST_ENHANCED" || backend == "RUST_REACCENT"
}

private struct HapticBand: Equatable {
  let mode: UInt32
  let low: UInt32
  let high: UInt32
  let enhanced: Bool

  init(_ args: [String: Any]) {
    mode = ["AUTO", "BASS", "VOICE", "BROAD", "CUSTOM"].firstIndex(of: args["analysisMode"] as? String ?? "AUTO")
      .map { UInt32($0) } ?? 0
    low = mode == 4 ? UInt32(clamping: args["customLowHz"] as? Int ?? 80) : 0
    high = mode == 4 ? UInt32(clamping: args["customHighHz"] as? Int ?? 1000) : 0
    enhanced = mode == 0 && usesEnhancedHaptics(args)
  }
}

private func hapticProfile(_ args: [String: Any]) -> BHProfile {
  BHProfile(melody: args["feelMode"] as? String == "MELODY" ? 1 : 0,
            linear: args["responseCurve"] as? String == "LINEAR" ? 1 : 0,
            strength: UInt32(clamping: args["strengthPercent"] as? Int ?? 100),
            sensitivity: UInt32(clamping: args["sensitivityPercent"] as? Int ?? 85),
            length: UInt32(clamping: args["lengthPercent"] as? Int ?? 100),
            offset: Int32(clamping: args["timingMs"] as? Int ?? 0))
}

private final class HapticScore {
  let raw: UnsafeMutableRawPointer
  init(_ raw: UnsafeMutableRawPointer) { self.raw = raw }
  deinit { bh_score_free(raw) }
}

private final class HapticJob {
  let raw = bh_task_new()
  let uri: String
  let band: HapticBand
  // Only main queue reads/writes this property. Rust's cancellation flag is atomic.
  private(set) var cancelled = false

  init(uri: String, band: HapticBand) {
    self.uri = uri
    self.band = band
  }

  func cancel() { cancelled = true; bh_task_cancel(raw) }
  deinit { bh_task_free(raw) }
}

final class CoreHapticsOutput {
  let available = CHHapticEngine.capabilitiesForHardware().supportsHaptics
  private var engine: CHHapticEngine?
  private var running = false
  private var players: [(end: TimeInterval, player: CHHapticPatternPlayer)] = []
  private(set) var generation = 0

  func prepare() throws -> CHHapticEngine {
    if let existing = self.engine, running { return existing }
    let engine: CHHapticEngine
    if let existing = self.engine {
      engine = existing
    } else {
      engine = try CHHapticEngine()
      engine.playsHapticsOnly = true
      engine.isAutoShutdownEnabled = true
      engine.resetHandler = { [weak self, weak engine] in
        DispatchQueue.main.async { if self?.engine === engine { self?.invalidate() } }
      }
      engine.stoppedHandler = { [weak self, weak engine] _ in
        DispatchQueue.main.async { if self?.engine === engine { self?.invalidate() } }
      }
      self.engine = engine
    }
    try engine.start()
    running = true
    return engine
  }

  func cancel() {
    for entry in players { try? entry.player.stop(atTime: CHHapticTimeImmediate) }
    players.removeAll(keepingCapacity: true)
    generation += 1
  }

  private func invalidate() { cancel(); running = false }

  func deactivate() {
    invalidate()
    engine?.stop(completionHandler: nil)
    engine = nil
  }

  func schedule(_ slices: ArraySlice<BHEvent>, from: UInt32, rate: Double, at engineTime: TimeInterval,
                engine: CHHapticEngine) throws {
    players.removeAll { $0.end <= engine.currentTime }
    let unit = 0.001 / rate
    // Merge adjoining pieces of the same envelope into a single continuous event.
    var i = slices.startIndex
    while i < slices.endIndex {
      let first = slices[i]
      guard first.start >= from else { i += 1; continue }
      let relative = Double(first.start - from) * unit
      var length = Double(first.duration) * unit
      var events: [CHHapticEvent] = []
      var curves: [CHHapticParameterCurve] = []
      if first.texture == 0 || (first.texture == 1 && first.onset != 0) {
        events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
          CHHapticEventParameter(parameterID: .hapticIntensity, value: first.intensity),
          CHHapticEventParameter(parameterID: .hapticSharpness, value: first.sharpness),
        ], relativeTime: 0))
      }
      if first.texture != 0 {
        var intensity = [CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: first.intensity)]
        var sharpness = [CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: first.sharpness - 0.5)]
        var last = first
        while true {
          let end = last.start + last.duration
          length = Double(end - first.start) * unit
          intensity.append(.init(relativeTime: length, value: last.end_intensity))
          sharpness.append(.init(relativeTime: length, value: last.end_sharpness - 0.5))
          let next = i + 1
          guard next < slices.endIndex, slices[next].texture == first.texture,
                slices[next].onset == 0, slices[next].start == end else { break }
          i = next
          last = slices[i]
        }
        events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
          CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
          CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5),
        ], relativeTime: 0, duration: length))
        curves.append(CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: intensity, relativeTime: 0))
        curves.append(CHHapticParameterCurve(parameterID: .hapticSharpnessControl, controlPoints: sharpness, relativeTime: 0))
      }
      let pattern = try CHHapticPattern(events: events, parameterCurves: curves)
      let player = try engine.makePlayer(with: pattern)
      let time = max(engineTime + relative, engine.currentTime + 0.002)
      try player.start(atTime: time)
      players.append((time + max(length, 0.05), player))
      i += 1
    }
  }
}

final class IOSMusicHaptics {
  private struct Clock {
    let position: Double
    let at: TimeInterval
    let rate: Double
    func estimate(_ now: TimeInterval) -> Double { position + (now - at) * 1000 * rate }
  }

  private struct MonitorChunk {
    let start: Int64
    let revision: Int
    let wave: Data
    let spectrum: Data
    let maxHz: UInt32
  }

  private let output = CoreHapticsOutput()
  private let library: IOSMusicLibrary
  private let work = DispatchQueue(label: "ls.bloomee.haptic_analysis", qos: .utility)
  private var observers: [NSObjectProtocol] = []
  private var foreground = UIApplication.shared.applicationState == .active
  private var enabled = false
  private var band = HapticBand([:])
  private var profile = hapticProfile([:])
  private var reaccent = false
  private var state = "idle"
  private var current: String?
  private var next: String?
  private var currentJob: HapticJob?
  private var nextJob: HapticJob?
  private var score: HapticScore?
  private var preloaded: (uri: String, band: HapticBand)?
  private var clock: Clock?
  private var timer: Timer?
  private var scheduledThrough: UInt32?
  private var outputGeneration = 0
  private var revision = 0
  private var monitorChunk: MonitorChunk?
  private var previewUntil: TimeInterval = 0
  private var buffer = [BHEvent](repeating: BHEvent(), count: 192)

  private init(library: IOSMusicLibrary) {
    self.library = library
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self else { return }
      self.foreground = false
      self.suspend()
      self.output.deactivate()
      self.cancelJobs()
      if self.score == nil { self.state = "idle" }
    })
    observers.append(center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
      self?.foreground = true
      // A fresh player clock, not the old extrapolated position, restarts output.
    })
    observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] _ in
      self?.suspend()
    })
    observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] _ in
      self?.suspend()
    })
  }

  deinit { observers.forEach { NotificationCenter.default.removeObserver($0) }; timer?.invalidate() }

  static func register(messenger: FlutterBinaryMessenger, library: IOSMusicLibrary) {
    let haptics = IOSMusicHaptics(library: library)
    FlutterMethodChannel(name: "ls.bloomee/music_haptics", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in haptics.handle(call, result) }
  }

  private var capabilities: [String: Any] {
    ["available": output.available, "adjustableStrength": output.available, "miHapticAvailable": false]
  }

  private func handle(_ call: FlutterMethodCall, _ result: FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "available": result(output.available); return
    case "capabilities": result(capabilities); return
    case "status":
      var value = capabilities
      var levels: UInt32 = 0
      value["state"] = state
      value["pulseCount"] = bh_summary(score?.raw, profile, &levels)
      value["levelCount"] = levels
      value["isMelody"] = profile.melody != 0
      result(value)
      return
    case "telemetry": result(telemetry(args)); return
    case "configure":
      let newBand = HapticBand(args)
      if newBand != band {
        band = newBand
        cancelJobs()
        score = nil
        preloaded = nil
        state = "idle"
      }
      profile = hapticProfile(args)
      reaccent = usesEnhancedHaptics(args)
      enabled = args["enabled"] as? Bool ?? false
      revision += 1
      resetWindow()
      bh_score_set_reaccent(score?.raw, profile, enabled && reaccent)
      if !enabled {
        suspend()
        cancelJobs()
        state = "idle"
      } else {
        if score != nil { state = "ready" }
        prepareCurrent()
      }
    case "source", "clear":
      let uri = args["uri"] as? String
      if uri != current {
        suspend()
        currentJob?.cancel()
        currentJob = nil
        if let job = nextJob {
          if job.uri == uri && job.band == band { currentJob = job }
          else { job.cancel() }
        }
        nextJob = nil
        next = nil
        current = uri
        score = nil
        revision += 1
        state = uri == nil ? "idle" : (isLocal(uri) ? "idle" : "unsupported_source")
        if currentJob != nil { state = "analyzing" }
        prepareCurrent()
      }
    case "nextSource":
      let uri = args["uri"] as? String
      if next != uri {
        next = uri
        nextJob?.cancel()
        nextJob = nil
        prepareNext()
      }
    case "sync":
      if foreground, output.available, enabled,
         let position = args["position"] as? NSNumber, let rate = args["rate"] as? NSNumber {
        sync(position: max(0, position.doubleValue), rate: rate.doubleValue)
      }
    case "suspend": suspend()
    case "preview": preview(hapticProfile(args), crisp: HapticBand(args).mode == 0)
    default: result(FlutterMethodNotImplemented); return
    }
    result(nil)
  }

  private func isLocal(_ uri: String?) -> Bool {
    guard let uri, let url = URL(string: uri) else { return false }
    return url.isFileURL || url.scheme == "bloomee-ios"
  }

  private func prepareCurrent() {
    guard enabled, foreground, output.available, score == nil, state != "error", currentJob == nil,
          let uri = current, isLocal(uri) else { return }
    let job = HapticJob(uri: uri, band: band)
    currentJob = job
    state = "analyzing"
    launch(job)
  }

  private func prepareNext() {
    guard enabled, foreground, output.available, clock != nil, score != nil, nextJob == nil,
          let uri = next, isLocal(uri), uri != current,
          preloaded?.uri != uri || preloaded?.band != band else { return }
    let job = HapticJob(uri: uri, band: band)
    nextJob = job
    launch(job)
  }

  private func cancelJobs() {
    currentJob?.cancel()
    nextJob?.cancel()
    currentJob = nil
    nextJob = nil
  }

  private func launch(_ job: HapticJob) {
    library.resolveAsync(job.uri, materialize: false) { [weak self] access in
      guard let self, !job.cancelled else { return }
      guard case .success(let lease) = access else { self.finish(job, nil); return }
      self.work.async { [weak self] in
        let timeline = withExtendedLifetime(lease) { Self.analyze(lease, job: job) }
        DispatchQueue.main.async { self?.finish(job, timeline) }
      }
    }
  }

  private func finish(_ job: HapticJob, _ timeline: HapticScore?) {
    guard !job.cancelled, foreground, enabled else { return }
    if currentJob === job {
      currentJob = nil
      bh_score_set_reaccent(timeline?.raw, profile, reaccent)
      score = timeline
      state = timeline == nil ? "error" : "ready"
      revision += 1
      prepareNext()
    } else if nextJob === job {
      nextJob = nil
      // Also remember a miss so an unsupported next track is not retried every tick.
      preloaded = (job.uri, job.band)
    }
  }

  private static func analyze(_ lease: IOSMusicLease, job: HapticJob) -> HapticScore? {
    guard !bh_task_is_cancelled(job.raw) else { return nil }
    let url = lease.url
    let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("music-haptics-v2").path ?? ""
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    let version = lease.version ?? (values?.fileSize).map { "\($0):\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)" }
    let band = job.band
    let key = band.enhanced ? "enhanced-v1:\(job.uri)" : job.uri
    if let version, !cache.isEmpty, let cached = bh_load(cache, key, version, band.mode, band.low, band.high) {
      return HapticScore(cached)
    }
    let decoded = url.isFileURL ? bh_decode(url.path, band.mode, band.low, band.high, band.enhanced, job.raw) : nil
    guard let handle = decoded ?? (bh_task_is_cancelled(job.raw) ? nil : readAsset(url, job: job)) else { return nil }
    let score = HapticScore(handle)
    guard !bh_task_is_cancelled(job.raw) else { return nil }
    if let version, !cache.isEmpty { bh_store(score.raw, cache, key, version) }
    return score
  }

  private static func readAsset(_ url: URL, job: HapticJob) -> UnsafeMutableRawPointer? {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .audio).first, !asset.hasProtectedContent,
          let reader = try? AVAssetReader(asset: asset) else { return nil }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { return nil }
    reader.add(output)
    guard reader.startReading() else { return nil }
    var pcm: UnsafeMutableRawPointer?
    defer { if let pcm { bh_pcm_free(pcm) }; reader.cancelReading() }
    var rate: UInt32 = 0
    while !bh_task_is_cancelled(job.raw), let sample = output.copyNextSampleBuffer() {
      let ok = autoreleasepool {
        guard let data = CMSampleBufferGetDataBuffer(sample),
              let description = CMSampleBufferGetFormatDescription(sample),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mSampleRate.isFinite, format.mSampleRate >= 8000, format.mSampleRate <= 384000 else { return false }
        let bytes = CMBlockBufferGetDataLength(data)
        guard bytes > 0, bytes <= 4 * 1024 * 1024, bytes % MemoryLayout<Float>.size == 0 else { return false }
        if pcm == nil {
          rate = UInt32(format.mSampleRate)
          pcm = bh_pcm_new(rate, job.band.mode, job.band.low, job.band.high, job.band.enhanced)
        }
        guard let pcm, rate == UInt32(format.mSampleRate) else { return false }
        var values = [Float](repeating: 0, count: bytes / MemoryLayout<Float>.size)
        let status = values.withUnsafeMutableBytes { raw -> OSStatus in
          CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
        }
        return status == noErr && bh_pcm_push(pcm, values, values.count, format.mChannelsPerFrame, job.raw)
      }
      if !ok { return nil }
    }
    guard !bh_task_is_cancelled(job.raw), reader.status == .completed, let handle = pcm else { return nil }
    pcm = nil
    return bh_pcm_finish(handle)
  }

  private func sync(position: Double, rate: Double) {
    guard rate.isFinite, position.isFinite, (0.25...4).contains(rate) else { suspend(); return }
    let now = ProcessInfo.processInfo.systemUptime
    if let clock, abs(clock.estimate(now) - position) > 150 || clock.rate != rate { resetWindow() }
    clock = Clock(position: position, at: now, rate: rate)
    prepareCurrent()
    prepareNext()
    if timer == nil {
      let t = Timer(timeInterval: 0.030, repeats: true) { [weak self] _ in self?.schedule() }
      RunLoop.main.add(t, forMode: .common)
      timer = t
      schedule()
    }
  }

  private func resetWindow() { output.cancel(); scheduledThrough = nil; outputGeneration = output.generation }

  private func suspend() {
    clock = nil
    timer?.invalidate()
    timer = nil
    previewUntil = 0
    resetWindow()
  }

  private func schedule() {
    guard let clock, foreground, enabled else { suspend(); return }
    let now = ProcessInfo.processInfo.systemUptime
    guard now - clock.at <= 0.45 else { suspend(); return }
    guard now >= previewUntil, let score else { return }
    if outputGeneration != output.generation { scheduledThrough = nil; outputGeneration = output.generation }
    let position = min(10_000_000, clock.estimate(now))
    let first = UInt32(max(0, position + 20 * clock.rate))
    let until = UInt32(max(0, position + 145 * clock.rate))
    let from = max(scheduledThrough ?? first, first)
    guard from < until, until - from >= 20 else { return }
    let capacity = buffer.count
    let count = bh_render(score.raw, profile, from, until, &buffer, capacity)
    scheduledThrough = until
    guard count > 0 else { return }
    do {
      let engine = try output.prepare()
      let mediaNow = clock.estimate(ProcessInfo.processInfo.systemUptime)
      let at = engine.currentTime + max(0.002, (Double(from) - mediaNow) / (clock.rate * 1000))
      try output.schedule(buffer.prefix(count), from: from, rate: clock.rate, at: at, engine: engine)
    } catch { output.deactivate() }
  }

  private func preview(_ profile: BHProfile, crisp: Bool) {
    guard foreground, output.available else { return }
    resetWindow()
    let capacity = buffer.count
    let count = bh_preview(profile, crisp, &buffer, capacity)
    let events = buffer.prefix(count)
    do {
      let engine = try output.prepare()
      try output.schedule(events, from: 0, rate: 1, at: engine.currentTime + 0.02, engine: engine)
      let end = events.map { $0.start + $0.duration }.max() ?? 0
      previewUntil = ProcessInfo.processInfo.systemUptime + 0.05 + Double(end) / 1000
    } catch { output.deactivate() }
  }

  private func telemetry(_ args: [String: Any]) -> [String: Any] {
    guard output.available else { return ["state": "unavailable"] }
    guard enabled else { return ["state": "disabled"] }
    guard foreground, let score else { return ["state": state == "ready" ? "idle" : state] }
    let now = ProcessInfo.processInfo.systemUptime
    let liveClock: Clock? = clock.flatMap { now - $0.at <= 0.45 ? $0 : nil }
    let fallback = (args["position"] as? NSNumber)?.doubleValue ?? 0
    let position = UInt32(max(0, min(10_000_000, liveClock?.estimate(now) ?? fallback)))
    let start = Int64(position / 600) * 600 - 4600
    let chunk: MonitorChunk
    if let cached = monitorChunk, cached.start == start, cached.revision == revision {
      chunk = cached
    } else {
      var spectrum = [UInt8](repeating: 0, count: 24 * 146)
      var wave = [UInt8](repeating: 0, count: 365)
      var maxHz: UInt32 = 8000
      _ = bh_telemetry(score.raw, profile, position, start, &wave, 365, &spectrum, 146, &maxHz)
      chunk = MonitorChunk(start: start, revision: revision, wave: Data(wave),
                           spectrum: Data(spectrum), maxHz: maxHz)
      monitorChunk = chunk
    }
    let index = Int((Int64(position) - start) / 20)
    let drive = chunk.wave.indices.contains(index) ? Int(chunk.wave[index]) * 100 / 255 : 0
    var frame: [String: Any] = ["state": "ready", "drive": drive, "positionMs": position,
                               "rate": liveClock?.rate ?? 0, "bands": 24, "minHz": 30,
                               "maxHz": chunk.maxHz, "timelineStartMs": start, "timelineRevision": revision]
    if (args["timelineStartMs"] as? NSNumber)?.int64Value != start ||
       (args["timelineRevision"] as? NSNumber)?.intValue != revision {
      frame["waveform"] = FlutterStandardTypedData(bytes: chunk.wave)
      frame["spectrum"] = FlutterStandardTypedData(bytes: chunk.spectrum)
    }
    return frame
  }
}
