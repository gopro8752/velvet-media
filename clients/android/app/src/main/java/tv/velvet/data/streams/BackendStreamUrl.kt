package tv.velvet.data.streams

import okhttp3.HttpUrl
import tv.velvet.core.VelvetCore
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * A remotely reached Velvet backend can still advertise its configured LAN address.
 * Registered streams belong to that same backend, so use the address this device
 * successfully queried. Other add-ons, public CDNs and non-stream paths stay intact.
 */
internal fun backendStreamPlaybackUrl(raw: String, queriedSource: String, configuredBackend: String): String {
    val backend = backendBase(configuredBackend) ?: return raw
    val source = backendBase(queriedSource) ?: return raw
    if (source != backend) return raw
    val advertised = raw.toHttpUrlOrNull() ?: return raw
    if (advertised.username.isNotEmpty() || advertised.password.isNotEmpty() ||
        !VelvetCore.localOrigin(advertised.host.encodeToByteArray())) return raw

    val prefix = backend.encodedPath.trimEnd('/')
    // Accept only the backend's opaque registered-stream route, either rooted or
    // already carrying this device's configured reverse-proxy prefix.
    val route = advertised.encodedPath.let { path ->
        when {
            VelvetCore.validPath(path.encodeToByteArray()) -> path
            prefix.isNotEmpty() && path.startsWith("$prefix/") -> path.removePrefix(prefix)
            else -> return raw
        }
    }
    if (!VelvetCore.validPath(route.encodeToByteArray())) return raw
    return backend.newBuilder()
        .encodedPath(prefix + route)
        .encodedQuery(advertised.encodedQuery)
        .encodedFragment(advertised.encodedFragment)
        .build().toString()
}

private fun backendBase(raw: String): HttpUrl? {
    val clean = raw.trim().trimEnd('/').removeSuffix("/manifest.json").trimEnd('/')
    val url = clean.toHttpUrlOrNull() ?: return null
    if (url.username.isNotEmpty() || url.password.isNotEmpty() || url.query != null || url.fragment != null) return null
    return url
}
