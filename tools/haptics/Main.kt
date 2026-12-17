package ls.bloomee.musicplayer.haptics

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import javax.sound.sampled.AudioFormat
import javax.sound.sampled.AudioSystem

fun main(args: Array<String>) {
    if (args.isEmpty()) {
        checkRustMelodyDrive()
        checkTelemetryPayloadReuse()
    } else {
        val directory = File(args.single())
        checkRustReaccentWaveform(directory)
        checkRustCrispWaveform(directory)
        compare(directory)
    }
}

private fun checkTelemetryPayloadReuse() {
    val telemetry = HapticTelemetry(TrackHapticsAnalysis(), VibrationProfile(enabled = true))
    val first = telemetry.frame(100, 1.0, 1)
    val start = first.getValue("timelineStartMs") as Long
    check(first.containsKey("waveform") && first.containsKey("spectrum"))
    val follow = telemetry.frame(150, 1.0, 1, start, 1)
    check(follow["positionMs"] == 150L && !follow.containsKey("waveform") && !follow.containsKey("spectrum"))
    check(telemetry.frame(650, 1.0, 1, start, 1).containsKey("waveform"))
    check(telemetry.frame(150, 1.0, 2, start, 1).containsKey("spectrum"))
    println("Haptic telemetry skips unchanged timeline data and resends after a window or revision change")
}

private fun compare(directory: File) {
    val clips = directory.listFiles { file -> file.extension == "wav" }?.sortedBy { it.name }.orEmpty()
    check(clips.isNotEmpty()) { "No WAV clips in $directory" }
    val profile = VibrationProfile(enabled = true, feelMode = HapticFeelMode.MELODY)
    println("Mean Android drive at default settings, from 0 to 1")
    println("clip,engine,phrases,quiet,loud,gap,quiet_active,loud_active")
    for (clip in clips) {
        val (rate, pcm) = AudioSystem.getAudioInputStream(clip).use { source ->
            val format = source.format
            check(format.encoding == AudioFormat.Encoding.PCM_SIGNED && format.channels == 1 &&
                format.sampleSizeInBits == 16 && !format.isBigEndian) { "Expected mono PCM16: $clip" }
            val rate = format.sampleRate.toInt()
            check(source.frameLength in 1..rate * 10L) { "Expected a clip of at most 10 seconds: $clip" }
            val bytes = ByteBuffer.wrap(source.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
            rate to FloatArray(bytes.remaining() / 2) { bytes.short / 32768f }
        }
        val contour = MelodyContourAccumulator()
        SmartMusicHapticsEngine(rate).analyzeWindow(
            pcm, offsetSamples = 0, startSample = 0, endSample = pcm.size,
            onMelodyFrame = contour::record,
        )
        val kotlin = BeatPulseShaper.shapeMelody(contour.build())
        val rust = RustHapticScore.read(clip.resolveSibling("${clip.nameWithoutExtension}.bh2").readBytes())
            .select(HapticFeelMode.MELODY).pulses
        val enhanced = RustHapticScore.read(clip.resolveSibling("${clip.nameWithoutExtension}.enhanced.bh2").readBytes())
            .select(HapticFeelMode.MELODY).pulses
        val kotlinDrive = HapticEcgSampler(kotlin, profile)
        val rustDrive = HapticEcgSampler(rust, profile)
        val enhancedDrive = HapticEcgSampler(enhanced, profile)
        val duration = pcm.size.toLong() * 1000 / rate
        val samples = (0L until duration step 10).map { ms ->
            Sample(ms, kotlinDrive.sampleAt(ms).amplitude, rustDrive.sampleAt(ms).amplitude, enhancedDrive.sampleAt(ms).amplitude)
        }
        clip.resolveSibling("${clip.nameWithoutExtension}-drive.csv").bufferedWriter().use { csv ->
            csv.appendLine("ms,kotlin,rust,rust_enhanced")
            samples.forEach { csv.appendLine("${it.ms},${it.kotlin},${it.rust},${it.enhanced}") }
        }
        if (clip.nameWithoutExtension == "silence") {
            check(kotlin.isEmpty() && rust.isEmpty() && enhanced.isEmpty()) { "Silence must not generate a melody phrase" }
        }
        if (clip.nameWithoutExtension != "user-clip") {
            printSummary(clip, "Kotlin", kotlin.size, samples, Sample::kotlin)
            printSummary(clip, "Rust", rust.size, samples, Sample::rust)
            printSummary(clip, "Rust Enhanced", enhanced.size, samples, Sample::enhanced)
        }
        if (clip.nameWithoutExtension in setOf("dynamics", "outlier")) {
            val quiet = samples.filter { it.ms in 550L until 1400L }.map(Sample::rust).average()
            val loud = samples.filter { it.ms in 2450L until 3300L }.map(Sample::rust).average()
            val minimumContrast = if (clip.nameWithoutExtension == "outlier") 0.20 else 0.81
            check(quiet > 0.03 && loud - quiet >= minimumContrast) {
                "${clip.name}: keep the weak melody present and the strong phrase distinct; quiet=$quiet, loud=$loud"
            }
        }
        if (clip.nameWithoutExtension == "backing") {
            val gapSamples = samples.filter { it.ms in 1750L until 2050L }
            val gap = gapSamples.map(Sample::rust).average()
            val enhancedGap = gapSamples.map(Sample::enhanced).average()
            check(gap <= 0.16) { "Steady low-frequency backing should not dominate a melody gap: $gap" }
            check(enhancedGap <= gap + 0.03) { "Enhanced must not promote a stationary bass bed: $enhancedGap vs $gap" }
        }
        if (clip.nameWithoutExtension == "bass") {
            val loudSamples = samples.filter { it.ms in 2450L until 3300L }
            val loud = loudSamples.map(Sample::rust).average()
            check(loud >= 0.90) { "Low notes without lead accompaniment must still drive melody haptics: $loud" }
            check(loudSamples.map(Sample::enhanced).average() >= 0.90) { "Enhanced must keep bass-only notes" }
        }
    }
}

private data class Sample(val ms: Long, val kotlin: Float, val rust: Float, val enhanced: Float)

private fun printSummary(clip: File, name: String, count: Int, samples: List<Sample>, value: (Sample) -> Float) {
    fun window(start: Long, end: Long) = samples.filter { it.ms in start until end }.map(value)
    val quiet = window(550, 1400)
    val loud = window(2450, 3300)
    val gap = window(1750, 2050)
    println(String.format(Locale.ROOT, "%s,%s,%d,%.4f,%.4f,%.4f,%.3f,%.3f",
        clip.nameWithoutExtension, name, count, quiet.average(), loud.average(), gap.average(),
        quiet.count { it > 0 } / quiet.size.toDouble(), loud.count { it > 0 } / loud.size.toDouble()))
}
