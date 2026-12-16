package ls.bloomee.musicplayer.haptics

internal class MelodyContourAccumulator {
    private val stepMs = 25
    private val energyMax = ArrayList<Float>()
    private val sharpWeighted = ArrayList<Float>()
    private val weightTotal = ArrayList<Float>()
    private val flatnessMax = ArrayList<Float>()

    fun record(timeMs: Long, energy: Float, sharpness: Float, flatness: Float) {
        if (timeMs < 0L || !energy.isFinite()) return
        val index = (timeMs / stepMs).toInt()
        if (index !in 0 until MAX_MELODY_FRAMES) return
        while (energyMax.size <= index) {
            energyMax.add(0f)
            sharpWeighted.add(0f)
            weightTotal.add(0f)
            flatnessMax.add(0f)
        }
        if (energy > energyMax[index]) energyMax[index] = energy
        val w = energy.coerceAtLeast(1e-4f)
        sharpWeighted[index] = sharpWeighted[index] + sharpness.coerceIn(0f, 1f) * w
        weightTotal[index] = weightTotal[index] + w
        if (flatness > flatnessMax[index]) flatnessMax[index] = flatness
    }

    fun build(): List<MelodyContourFrame> = List(energyMax.size) { i ->
        val w = weightTotal[i]
        val sharp = if (w > 1e-5f) (sharpWeighted[i] / w).coerceIn(0f, 1f) else 0.5f
        MelodyContourFrame(
            timeMs = i.toLong() * stepMs,
            energy = energyMax[i],
            sharpness = sharp,
            flatness = flatnessMax[i],
        )
    }

    private companion object {
        const val MAX_MELODY_FRAMES = 72_000
    }
}
