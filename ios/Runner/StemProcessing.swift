import BackgroundTasks
import Darwin
import Flutter
import Metal
import UIKit
import os

@_silgen_name("bloomee_stem_interrupt_job")
private func interruptRustStem(_ id: UnsafePointer<CChar>)

/// BGContinuedProcessingTask is submitted only for a live, user-initiated job.
/// No task registration starts audio or revives Rust work after process death.
final class StemProcessing {
  private final class Job {
    let id: String
    let identifier: String
    var units: Int64 = 0
    var task: BGContinuedProcessingTask?

    init(id: String, identifier: String) {
      self.id = id
      self.identifier = identifier
    }
  }

  private let scheduler = BGTaskScheduler.shared
  private let resources = DispatchQueue(label: "ls.bloomee.stem.resources", qos: .utility)
  private var job: Job?
  private var benchmarkId: String?
  private var cachePrepared = false // Accessed on resources only.
  private var channel: FlutterMethodChannel?

  func register(messenger: FlutterBinaryMessenger) {
    let bridge = FlutterMethodChannel(name: "ls.bloomee/stem_policy", binaryMessenger: messenger)
    channel = bridge
    UIDevice.current.isBatteryMonitoringEnabled = true
    FlutterMethodChannel(name: "ls.bloomee/stem_benchmark", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else { result(FlutterMethodNotImplemented); return }
        switch call.method {
        case "begin":
          guard benchmarkId == nil, UIApplication.shared.applicationState != .background,
                let id = call.arguments as? String, id.utf8.count == 32 else {
            result(false); return
          }
          benchmarkId = id
          result(true)
        case "end":
          if benchmarkId == call.arguments as? String { benchmarkId = nil }
          result(nil)
        case "device": result(device())
        case "conditions": result(conditions())
        default: result(FlutterMethodNotImplemented)
        }
      }
    bridge.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      let args = call.arguments as? [String: Any] ?? [:]
      let id = args["id"] as? String ?? ""
      switch call.method {
      case "check":
        let lookahead = args["lookahead"] as? Bool ?? false
        let bytes = (args["bytes"] as? NSNumber)?.int64Value ?? 0
        let battery = UIDevice.current.batteryLevel
        let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        resources.async {
          do {
            let value = try self.check(lookahead: lookahead, bytes: bytes, battery: battery, charging: charging)
            DispatchQueue.main.async { result(value) }
          } catch {
            DispatchQueue.main.async { result(FlutterError(code: "resources", message: error.localizedDescription, details: nil)) }
          }
        }
      case "begin":
        let title = args["title"] as? String ?? ""
        let track = args["track"] as? String ?? ""
        result(begin(id: id, title: title, track: track))
      case "progress":
        if let job, job.id == id, let units = (args["units"] as? NSNumber)?.int64Value, units >= 0 {
          job.units = min(1000, units)
          job.task?.progress.completedUnitCount = job.units
        }
        result(nil)
      case "end":
        if let job, job.id == id { end(job, success: args["success"] as? Bool ?? false) }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  func interruptForegroundBenchmark() {
    guard let id = benchmarkId else { return }
    benchmarkId = nil
    id.withCString { interruptRustStem($0) }
    channel?.invokeMethod("expire", arguments: id)
  }

  private func device() -> [String: Any] {
    let process = ProcessInfo.processInfo
    var family: UInt32 = 0
    var size = MemoryLayout<UInt32>.size
    let hasFamily = sysctlbyname("hw.cpufamily", &family, &size, nil, 0) == 0
    var info: [String: Any] = [
      "manufacturer": "Apple",
      "model": UIDevice.current.model,
      "systemVersion": UIDevice.current.systemVersion,
      "ramBytes": process.physicalMemory,
      "systemProcessorCount": process.processorCount,
    ]
    if hasFamily { info["cpuFamily"] = UInt64(family) }
    size = 0
    if sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1, size < 256 {
      var buffer = [UInt8](repeating: 0, count: size)
      if sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 {
        info["cpuModel"] = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
      }
    }
    if let gpu = MTLCreateSystemDefaultDevice() { info["metalGpu"] = gpu.name }
    return info
  }

  private func conditions() -> [String: Any] {
    let process = ProcessInfo.processInfo
    let battery = UIDevice.current
    let thermal: String
    switch process.thermalState {
    case .nominal: thermal = "nominal"
    case .fair: thermal = "fair"
    case .serious: thermal = "serious"
    case .critical: thermal = "critical"
    @unknown default: thermal = "unknown"
    }
    var result: [String: Any] = [
      "thermalStatus": thermal,
      "lowPowerMode": process.isLowPowerModeEnabled,
      "availableProcessMemoryBytes": os_proc_available_memory(),
      "activeCpuCount": process.activeProcessorCount,
    ]
    if battery.batteryLevel >= 0 { result["batteryPercent"] = Double(battery.batteryLevel) * 100 }
    if battery.batteryState != .unknown {
      result["pluggedIn"] = battery.batteryState == .charging || battery.batteryState == .full
    }
    return result
  }

  private func check(lookahead: Bool, bytes: Int64, battery: Float, charging: Bool) throws -> String? {
    let fm = FileManager.default
    let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                            appropriateFor: nil, create: true)
    if !cachePrepared {
      var root = support.appendingPathComponent("stem_store", isDirectory: true)
      try fm.createDirectory(at: root, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try root.setResourceValues(values)
      cachePrepared = true
    }
    let stats = try fm.attributesOfFileSystem(forPath: support.path)
    if let free = stats[.systemFreeSize] as? NSNumber, free.int64Value < bytes { return "storage" }

    let process = ProcessInfo.processInfo
    switch process.thermalState {
    case .critical, .serious: return "thermal"
    case .fair where lookahead: return "thermal"
    default: break
    }
    if !charging && ((battery >= 0 && battery <= (lookahead ? 0.15 : 0.08)) ||
                     (lookahead && process.isLowPowerModeEnabled)) { return "lowBattery" }
    let memory = os_proc_available_memory()
    if memory > 0 && memory < 512 * 1024 * 1024 { return "memory" }
    return nil
  }

  private func begin(id: String, title: String, track: String) -> Bool {
    guard job == nil, id.utf8.count == 32, !title.isEmpty,
          UIApplication.shared.applicationState != .background,
          let bundleID = Bundle.main.bundleIdentifier else { return false }
    let pending = Job(id: id, identifier: "\(bundleID).stem.\(id)")
    job = pending
    let registered = scheduler.register(forTaskWithIdentifier: pending.identifier, using: .main) { [weak self, weak pending] task in
      guard let self, let pending, self.job === pending,
            let task = task as? BGContinuedProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      pending.task = task
      task.progress.totalUnitCount = 1000
      task.progress.completedUnitCount = pending.units
      task.expirationHandler = { [weak self, weak pending] in
        guard let pending else { return }
        pending.id.withCString { interruptRustStem($0) }
        DispatchQueue.main.async { [weak self, weak pending] in
          guard let self, let pending, self.job === pending else { return }
          self.channel?.invokeMethod("expire", arguments: pending.id)
          self.end(pending, success: false)
        }
      }
    }
    guard registered else { job = nil; return false }
    let request = BGContinuedProcessingTaskRequest(identifier: pending.identifier, title: title, subtitle: track)
    request.strategy = .fail
    do {
      try scheduler.submit(request)
      return true
    } catch {
      job = nil
      return false
    }
  }

  private func end(_ pending: Job, success: Bool) {
    job = nil
    if let task = pending.task {
      if success { task.progress.completedUnitCount = 1000 }
      task.expirationHandler = nil
      task.setTaskCompleted(success: success)
    } else {
      scheduler.cancel(taskRequestWithIdentifier: pending.identifier)
    }
  }
}
