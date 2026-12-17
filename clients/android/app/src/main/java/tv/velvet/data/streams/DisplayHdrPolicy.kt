package tv.velvet.data.streams

import tv.velvet.core.VelvetCore

/** Capabilities of the connected screen, not the decoder in the streaming box. */
data class DisplayHdrPolicy(
    val dolbyVision: Boolean = false,
    val hdr10: Boolean = false,
    val hdr10Plus: Boolean = false,
    val hlg: Boolean = false,
) {
    /**
     * A filename is enough to exclude an unsupported format, never to prove that
     * Dolby Vision has an HDR10-compatible base layer. Profile 5 does not. Until
     * we inspect the actual profile, even a mixed DV/HDR label requires DV output.
     * HDR10+, on the other hand, is backward compatible with ordinary HDR10.
     */
    fun supportsRelease(title: String): Boolean {
        val range = releaseRange(title)
        return VelvetCore.display(range == DynamicRange.DOLBY_VISION,
            range == DynamicRange.HDR10_PLUS || range == DynamicRange.HDR10,
            range == DynamicRange.HLG, dolbyVision, hdr10 || hdr10Plus, hlg)
    }

    fun supportsVideo(sampleMimeType: String?, codecs: String?, pq: Boolean, hybridLogGamma: Boolean): Boolean =
        VelvetCore.display(sampleMimeType.equals("video/dolby-vision", true) ||
            codecs.orEmpty().split(',').any { DOLBY_CODEC.containsMatchIn(it.trim()) },
            pq, hybridLogGamma, dolbyVision, hdr10 || hdr10Plus, hlg)

    companion object {
        private val DOLBY_CODEC = Regex("^(?:dvhe|dvh1|dvav|dva1|dav1)(?:\\.|$)", RegexOption.IGNORE_CASE)
        private val HLG = Regex("(?<![a-z0-9])hlg(?![a-z0-9])", RegexOption.IGNORE_CASE)

        fun releaseRange(title: String): DynamicRange {
            val hdr = StreamTags.parse(title).firstOrNull { it.kind == ReleaseTagKind.HDR }?.label
            return when (hdr) {
                "Dolby Vision" -> DynamicRange.DOLBY_VISION
                "HDR10+" -> DynamicRange.HDR10_PLUS
                "HDR10", "HDR" -> DynamicRange.HDR10
                else -> if (HLG.containsMatchIn(title)) DynamicRange.HLG else DynamicRange.SDR_OR_UNKNOWN
            }
        }
    }
}

enum class DynamicRange { SDR_OR_UNKNOWN, DOLBY_VISION, HDR10, HDR10_PLUS, HLG }
