package ls.bloomee.musicplayer.haptics

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import kotlin.math.abs

// The Rust wire curve holds absolute values. The expected Android linear drive
// must match those values, including a weak phrase at the default sensitivity.
internal fun checkRustMelodyDrive() {
    val bytes = ByteBuffer.allocate(40 + 2 * 46 + 32).order(ByteOrder.LITTLE_ENDIAN)
    bytes.putInt(0x50414842).putShort(2).putShort(1)
    intArrayOf(0, 30, 8500, 1200, 8000, 0, 2, 0).forEach { bytes.putInt(it) }
    fun phrase(start: Int, peak: Float, end: Float) {
        bytes.putInt(start).putShort(200).put(2).put(16)
        bytes.putFloat(peak).putFloat(0.5f).putFloat(0.5f).putFloat(0.65f).putShort(2)
        bytes.putShort(0).putFloat(peak).putFloat(0.5f)
        bytes.putShort(200).putFloat(end).putFloat(0.5f)
    }
    phrase(100, 0.5f, 0.3f)
    phrase(600, 0.35f, 0.25f)
    val digest = MessageDigest.getInstance("SHA-256")
    digest.update(bytes.array(), 0, bytes.position())
    bytes.put(digest.digest())
    val analysis = RustHapticScore.read(bytes.array()).select(HapticFeelMode.MELODY)
    val rendered = HapticEcgSampler(analysis.pulses, VibrationProfile(
        enabled = true,
        feelMode = HapticFeelMode.MELODY,
        responseCurve = HapticResponseCurve.LINEAR,
    ))
    val points = listOf(100L to 0.5f, 200L to 0.4f, 600L to 0.35f, 700L to 0.3f)
    val observed = points.map { (at, _) -> rendered.sampleAt(at).amplitude }
    println("Rust melody Android drive: $observed; expected ${points.map { it.second }}")
    check(points.zip(observed).all { (point, actual) -> abs(actual - point.second) < 1e-5f }) {
        "Android drive must preserve Rust's curve amplitude and keep quiet phrases audible"
    }
}
