package ls.bloomee.musicplayer

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.Process
import android.system.Os
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal class StemForegroundBenchmark(private val context: Context) {
    private var bridge: MethodChannel? = null
    private var visible = false
    private var jobId: String? = null

    fun register(messenger: BinaryMessenger) {
        bridge = MethodChannel(messenger, "ls.bloomee/stem_benchmark").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "begin" -> {
                        val id = call.arguments as? String
                        val started = visible && jobId == null && id != null && jobPattern.matches(id)
                        if (started) jobId = id
                        result.success(started)
                    }
                    "end" -> {
                        if (jobId == call.arguments) jobId = null
                        result.success(null)
                    }
                    "qnnBackends" -> result.success(qnnBackends())
                    "prepareQnn" -> result.success(prepareQnn(call.arguments as? String))
                    "device", "conditions" -> diagnostics.execute {
                        runCatching { if (call.method == "device") device() else conditions() }
                            .onSuccess { result.success(it) }
                            .onFailure { result.error("diagnostics", null, null) }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun setVisible(value: Boolean) {
        visible = value
        if (!value) {
            val id = jobId
            jobId = null
            if (id != null) StemProcessingService.interruptForegroundBenchmark(id)
        }
    }

    fun detach() {
        setVisible(false)
        bridge?.setMethodCallHandler(null)
        bridge = null
    }

    private fun memory(): ActivityManager.MemoryInfo = ActivityManager.MemoryInfo().also {
        context.getSystemService(ActivityManager::class.java)?.getMemoryInfo(it)
    }

    private fun qnnBackends(): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return emptyList()
        val vendor = if (Build.VERSION.SDK_INT >= 31) Build.SOC_MANUFACTURER else ""
        val qualcomm = vendor.contains("qualcomm", ignoreCase = true) ||
            Build.HARDWARE.equals("qcom", ignoreCase = true)
        if (!qualcomm || !Process.is64Bit() || "arm64-v8a" !in Build.SUPPORTED_64_BIT_ABIS) {
            return emptyList()
        }
        val nativeDir = File(context.applicationInfo.nativeLibraryDir)
        if (!File(nativeDir, "libonnxruntime_providers_qnn.so").isFile) return emptyList()
        return buildList {
            if (File(nativeDir, "libQnnGpu.so").isFile) add("qnnGpu")
            if (File(nativeDir, "libQnnHtp.so").isFile) add("qnnHtp")
        }
    }

    private fun prepareQnn(backend: String?): Boolean {
        if (!visible || backend == null || backend !in qnnBackends()) return false
        // FastRPC needs to find the matching Hexagon skeleton outside the ELF linker path.
        val adspPathReady = runCatching {
            val path = context.applicationInfo.nativeLibraryDir
            val existing = Os.getenv("ADSP_LIBRARY_PATH").orEmpty().split(';').filter(String::isNotBlank)
            val systemPaths = listOf("/vendor/dsp/cdsp", "/vendor/lib/rfsa/adsp", "/system/lib/rfsa/adsp", "/dsp")
            Os.setenv("ADSP_LIBRARY_PATH", (listOf(path) + existing + systemPaths).distinct().joinToString(";"), true)
        }.isSuccess
        return adspPathReady || backend == "qnnGpu"
    }

    private fun device(): Map<String, Any?> {
        val adapters = try {
            System.loadLibrary("rust_lib_Bloomee")
            nativeVulkanAdapters()
        } catch (_: LinkageError) {
            null
        }
        val cpu = runCatching {
            File("/proc/cpuinfo").useLines { lines ->
                lines.map { it.split(':', limit = 2) }
                    .firstOrNull { it.size == 2 && it[0].trim() == "model name" }
                    ?.get(1)?.trim()
            }
        }.getOrNull()
        return mapOf(
            "manufacturer" to Build.MANUFACTURER,
            "brand" to Build.BRAND,
            "model" to Build.MODEL,
            "modelIdentifier" to Build.DEVICE,
            "hardware" to Build.HARDWARE,
            "socModel" to (if (Build.VERSION.SDK_INT >= 31) Build.SOC_MODEL else null),
            "socManufacturer" to (if (Build.VERSION.SDK_INT >= 31) Build.SOC_MANUFACTURER else null),
            "cpuModel" to cpu,
            "sdk" to Build.VERSION.SDK_INT,
            "securityPatch" to Build.VERSION.SECURITY_PATCH,
            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
            "ramBytes" to memory().totalMem,
            "qnnBackendCandidates" to qnnBackends(),
            "vulkanAdaptersJson" to adapters,
        )
    }

    private fun conditions(): Map<String, Any?> {
        val power = context.getSystemService(PowerManager::class.java)
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val temperature = battery?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
        return mapOf(
            "thermalStatus" to (if (Build.VERSION.SDK_INT >= 29) power?.currentThermalStatus else null),
            "lowPowerMode" to power?.isPowerSaveMode,
            "batteryPercent" to (if (level >= 0 && scale > 0) 100.0 * level / scale else null),
            "pluggedIn" to battery?.let { it.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0 },
            "batteryCelsius" to temperature?.takeUnless { it == Int.MIN_VALUE }?.div(10.0),
            "availableSystemRamBytes" to memory().availMem,
        )
    }

    private external fun nativeVulkanAdapters(): String?

    companion object {
        private val jobPattern = Regex("[a-f0-9]{32}")
        private val diagnostics = Executors.newSingleThreadExecutor()
    }
}
