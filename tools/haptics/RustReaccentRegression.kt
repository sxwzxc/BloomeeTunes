package ls.bloomee.musicplayer.haptics

import java.io.File

internal fun checkRustReaccentWaveform(directory: File) {
    val profile = VibrationProfile(enabled = true, outputMode = HapticOutputMode.CONTINUOUS_ENVELOPE)
    fun sampler(name: String): HapticEcgSampler {
        val pulses = RustHapticScore.read(directory.resolve("$name.bh2").readBytes())
            .select(HapticFeelMode.BEAT).pulses
        check(pulses.map { it.timeMs } == listOf(100L, 220L)) { "Strong beat timing must stay fixed" }
        return HapticEcgSampler(pulses, profile)
    }

    val original = sampler("overlapping-beats")
    val reaccent = sampler("overlapping-beats-reaccent")
    val waveform = checkNotNull(reaccent.sampleWaveformChunk(100))
    var at = 100L
    var silent = false
    for ((index, length) in waveform.timings.withIndex()) {
        val until = at + length
        if (at <= 184L && until >= 212L && waveform.amplitudes[index] == 0) silent = true
        at = until
    }

    val oldDrive = original.sampleBucketPeak(184, 212).amplitude
    val newDrive = reaccent.sampleBucketPeak(184, 212).amplitude
    check(oldDrive > 0.5f && newDrive == 0f && silent) { "The pause must survive waveform sampling" }
    check(reaccent.sampleAt(250).amplitude > 0.5f) { "The second strong beat must still play" }
    println("Rust overlapping beats: drive $oldDrive -> $newDrive in the 184-212 ms pause bucket")
    directory.resolve("reaccent-drive.csv").bufferedWriter().use { csv ->
        csv.appendLine("ms,rust,rust_reaccent")
        for (ms in 100L..360L step 4) {
            csv.appendLine("$ms,${original.sampleAt(ms).amplitude},${reaccent.sampleAt(ms).amplitude}")
        }
    }
}

internal fun checkRustCrispWaveform(directory: File) {
    val taps = RustHapticScore.read(directory.resolve("crisp-hit.bh2").readBytes())
        .select(HapticFeelMode.BEAT).pulses
    check(taps.single().crispTap)
    val profile = VibrationProfile(enabled = true, lengthPercent = 175,
        outputMode = HapticOutputMode.CONTINUOUS_ENVELOPE)
    val sampler = HapticEcgSampler(taps, profile)
    fun activeTimes(start: Long): List<Long> {
        val chunk = checkNotNull(sampler.sampleWaveformChunk(start))
        check(chunk.timings.sum() == 504L)
        var time = start
        return buildList {
            chunk.timings.forEachIndexed { i, duration ->
                if (chunk.amplitudes[i] > 0) addAll(time until time + duration)
                time += duration
            }
        }
    }
    check(activeTimes(100L) == (123L until 139L).toList()) { "The tap straddles the 128 ms bucket boundary" }
    check(activeTimes(130L) == (130L until 139L).toList()) { "A new chunk must not restart the tap" }
    check(sampler.sampleAt(122L).amplitude == 0f && sampler.sampleAt(123L).amplitude > 0f)
    check(sampler.sampleAt(139L).amplitude == 0f)
    println("Rust crisp hit: Android waveform preserves the 123-139 ms tap at 175% length")
}
