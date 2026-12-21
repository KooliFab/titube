package org.titube.playback

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.titube.core.RemoteTVCasting
import org.titube.core.RemoteTVDevice
import org.titube.core.RemoteTVState
import org.titube.core.RemoteTVStatus
import org.titube.core.VideoSummary
import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class RemoteTVClient(
    context: Context?,
    private val httpClient: OkHttpClient = defaultClient(),
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
) : RemoteTVCasting {

    private val appContext = context?.applicationContext
    private val prefs = appContext?.getSharedPreferences("titube_remote_tv", Context.MODE_PRIVATE)
    private val nsdManager = appContext?.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val wifiManager = appContext?.getSystemService(Context.WIFI_SERVICE) as? WifiManager

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val discoveredDevices = ConcurrentHashMap<String, RemoteTVDevice>()
    private var manualDevice: RemoteTVDevice? = null
    private var savedSelectedId: String? = prefs?.getString(KEY_SELECTED_ID, null)
    private var multicastLock: WifiManager.MulticastLock? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var pollJob: Job? = null
    private val statusEpoch = AtomicInteger(0)

    private val _state = MutableStateFlow(
        RemoteTVState(
            manualAddress = prefs?.getString(KEY_MANUAL_ADDRESS, "").orEmpty(),
            authToken = prefs?.getString(KEY_AUTH_TOKEN, "").orEmpty(),
        )
    )
    override val state: StateFlow<RemoteTVState> = _state.asStateFlow()

    init {
        val storedAddr = _state.value.manualAddress
        if (storedAddr.isNotEmpty()) {
            manualDevice = RemoteTVDevice.parseManualAddress(storedAddr)
        }
        rebuildDevices()
    }

    override fun startDiscovery() {
        val nsd = nsdManager
        if (nsd != null && discoveryListener == null) {
            runCatching {
                val lock = wifiManager?.createMulticastLock("titube-tv-mdns")?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
                multicastLock = lock
            }
            val listener = object : NsdManager.DiscoveryListener {
                override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {
                    discoveryListener = null
                    updateState { it.copy(isDiscovering = false) }
                }

                override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {
                    discoveryListener = null
                    updateState { it.copy(isDiscovering = false) }
                }

                override fun onDiscoveryStarted(serviceType: String?) {
                    updateState { it.copy(isDiscovering = true) }
                }

                override fun onDiscoveryStopped(serviceType: String?) {
                    updateState { it.copy(isDiscovering = false) }
                }

                override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                    if (!serviceInfo.serviceType.contains("_titube._tcp")) return
                    resolveNsdService(nsd, serviceInfo)
                }

                override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                    val key = "mdns:${serviceInfo.serviceName}"
                    if (discoveredDevices.remove(key) != null) {
                        scope.launch { rebuildDevices() }
                    }
                }
            }
            discoveryListener = listener
            runCatching {
                nsd.discoverServices(RemoteTVDevice.SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
            }.onFailure {
                Log.w(TAG, "NSD discovery failed to start", it)
                discoveryListener = null
                updateState { it.copy(isDiscovering = false) }
            }
        }
        startPollingIfNeeded()
        if (_state.value.selectedDevice != null) {
            scope.launch { refreshStatus() }
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveNsdService(nsd: NsdManager, info: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            runCatching {
                nsd.registerServiceInfoCallback(
                    info,
                    { it.run() },
                    object : NsdManager.ServiceInfoCallback {
                        override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) = Unit
                        override fun onServiceUpdated(serviceInfo: NsdServiceInfo) {
                            val host = preferredAddress(serviceInfo.hostAddresses) ?: return
                            val port = serviceInfo.port.takeIf { it > 0 } ?: RemoteTVDevice.DEFAULT_PORT
                            registerResolved(serviceInfo.serviceName, host, port)
                            runCatching { nsd.unregisterServiceInfoCallback(this) }
                        }
                        override fun onServiceLost() = Unit
                        override fun onServiceInfoCallbackUnregistered() = Unit
                    },
                )
            }
        } else {
            runCatching {
                nsd.resolveService(
                    info,
                    object : NsdManager.ResolveListener {
                        override fun onResolveFailed(serviceInfo: NsdServiceInfo?, errorCode: Int) = Unit
                        override fun onServiceResolved(resolved: NsdServiceInfo) {
                            val host = resolved.host?.hostAddress ?: return
                            val port = resolved.port.takeIf { it > 0 } ?: RemoteTVDevice.DEFAULT_PORT
                            registerResolved(resolved.serviceName, host, port)
                        }
                    },
                )
            }
        }
    }

    private fun registerResolved(name: String, host: String, port: Int) {
        val key = "mdns:$name"
        discoveredDevices[key] = RemoteTVDevice(id = key, name = name, host = host, port = port, isManual = false)
        scope.launch {
            rebuildDevices()
            if (_state.value.selectedDevice?.id == key) {
                refreshStatus()
            }
        }
    }

    override fun stopDiscovery() {
        val listener = discoveryListener
        discoveryListener = null
        if (listener != null) {
            runCatching { nsdManager?.stopServiceDiscovery(listener) }
        }
        runCatching {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        }
        multicastLock = null
        pollJob?.cancel()
        pollJob = null
        statusEpoch.incrementAndGet()
        updateState { it.copy(isDiscovering = false, isReachable = false, isConnecting = false) }
    }

    override fun selectDevice(device: RemoteTVDevice?) {
        val changed = _state.value.selectedDevice?.id != device?.id
        if (changed) statusEpoch.incrementAndGet()
        savedSelectedId = device?.id
        prefs?.edit()?.putString(KEY_SELECTED_ID, device?.id)?.apply()
        updateState {
            it.copy(
                selectedDevice = device,
                status = if (changed) null else it.status,
                isReachable = if (changed) false else it.isReachable,
                lastError = null,
            )
        }
        if (device != null) {
            startPollingIfNeeded()
            scope.launch { refreshStatus() }
        }
    }

    override suspend fun setManualAddress(address: String): Boolean {
        val trimmed = address.trim()
        updateState { it.copy(manualAddressError = null) }
        if (trimmed.isEmpty()) {
            manualDevice = null
            prefs?.edit()?.remove(KEY_MANUAL_ADDRESS)?.apply()
            updateState { it.copy(manualAddress = "") }
            if (_state.value.selectedDevice?.isManual == true) selectDevice(null)
            rebuildDevices()
            return true
        }
        val parsed = RemoteTVDevice.parseManualAddress(trimmed)
        if (parsed == null || !RemoteTVDevice.isAllowedLanHost(parsed.host)) {
            updateState { it.copy(manualAddressError = "Invalid local network address.") }
            return false
        }
        statusEpoch.incrementAndGet()
        updateState { it.copy(isConnecting = true, manualAddressError = null) }
        return try {
            val decoded = readStatus(parsed)
            val named = if (decoded.deviceName.isNotEmpty()) parsed.copy(name = decoded.deviceName) else parsed
            manualDevice = named
            savedSelectedId = named.id
            prefs?.edit()
                ?.putString(KEY_MANUAL_ADDRESS, trimmed)
                ?.putString(KEY_SELECTED_ID, named.id)
                ?.apply()
            updateState {
                it.copy(
                    manualAddress = trimmed,
                    selectedDevice = named,
                    status = decoded,
                    isReachable = true,
                    isConnecting = false,
                    lastError = decoded.error,
                )
            }
            rebuildDevices()
            startPollingIfNeeded()
            true
        } catch (e: Exception) {
            updateState {
                it.copy(
                    isConnecting = false,
                    manualAddressError = "Unable to reach \"$trimmed\".",
                )
            }
            false
        }
    }

    override fun setAuthToken(token: String) {
        val trimmed = token.trim()
        prefs?.edit()?.putString(KEY_AUTH_TOKEN, trimmed)?.apply()
        updateState { it.copy(authToken = trimmed) }
    }

    override suspend fun retryConnection() {
        startDiscovery()
        refreshStatus()
    }

    override suspend fun refreshStatus() {
        val device = _state.value.selectedDevice ?: return
        if (_state.value.isSending) return
        val epoch = statusEpoch.incrementAndGet()
        try {
            val decoded = readStatus(device)
            if (epoch != statusEpoch.get() || _state.value.selectedDevice?.id != device.id) return
            updateDeviceName(device.id, decoded.deviceName)
            updateState {
                it.copy(
                    status = decoded,
                    isReachable = true,
                    isConnecting = false,
                    lastError = decoded.error,
                )
            }
        } catch (_: Exception) {
            if (epoch != statusEpoch.get() || _state.value.selectedDevice?.id != device.id) return
            updateState {
                it.copy(
                    isReachable = false,
                    isConnecting = false,
                    lastError = "Unable to read status from ${device.name}.",
                )
            }
        }
    }

    override suspend fun play(
        videoId: String,
        title: String,
        startSeconds: Double,
        maxHeight: Int,
        sponsorBlock: Boolean,
    ): Boolean = postCommand(
        "play",
        json.encodeToString(
            PlayPayload(
                videoID = videoId,
                title = title,
                startSeconds = startSeconds.coerceAtLeast(0.0),
                maxHeight = maxHeight,
                sponsorBlock = sponsorBlock,
            )
        ),
    )

    override suspend fun enqueue(video: VideoSummary, maxHeight: Int, sponsorBlock: Boolean): Boolean =
        postCommand(
            "queue",
            json.encodeToString(
                PlayPayload(
                    videoID = video.id,
                    title = video.title,
                    startSeconds = 0.0,
                    maxHeight = maxHeight,
                    sponsorBlock = sponsorBlock,
                )
            ),
        )

    override suspend fun next() {
        if (!_state.value.isReachable || _state.value.status?.queue.isNullOrEmpty()) return
        postCommand("next", "{}")
    }

    override suspend fun togglePlayPause() {
        postCommand("toggle", "{}")
    }

    override suspend fun seekTo(seconds: Double) {
        postCommand("seek", json.encodeToString(SeekPayload(seconds = seconds.coerceAtLeast(0.0))))
    }

    override suspend fun seekDelta(deltaSeconds: Double) {
        postCommand("seek", json.encodeToString(SeekPayload(delta = deltaSeconds)))
    }

    override suspend fun setVolume(volume: Double) {
        postCommand("volume", json.encodeToString(VolumePayload(volume = volume.coerceIn(0.0, 1.0))))
    }

    override suspend fun setMuted(muted: Boolean) {
        postCommand("volume", json.encodeToString(VolumePayload(muted = muted)))
    }

    override suspend fun setSpeed(speed: Double) {
        postCommand("speed", json.encodeToString(SpeedPayload(speed = speed.coerceIn(0.25, 2.5))))
    }

    override suspend fun stop() {
        postCommand("stop", "{}")
    }

    override suspend fun powerOn() {
        postCommand("tv/on", "{}")
    }

    override suspend fun powerOff() {
        postCommand("tv/off", "{}")
    }

    // MARK: - HTTP Helpers

    private suspend fun readStatus(device: RemoteTVDevice): RemoteTVStatus = withContext(Dispatchers.IO) {
        if (!RemoteTVDevice.isAllowedLanHost(device.host)) throw IOException("Host outside LAN")
        val req = requestBuilder("${device.baseUrl}/status").get().build()
        httpClient.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("HTTP ${resp.code}")
            val body = resp.body?.string() ?: throw IOException("Empty status body")
            json.decodeFromString<RemoteTVStatus>(body)
        }
    }

    private suspend fun postCommand(path: String, jsonBody: String): Boolean {
        val device = _state.value.selectedDevice ?: _state.value.devices.firstOrNull()
        if (device == null) {
            updateState { it.copy(lastError = "No TV receiver selected.") }
            return false
        }
        if (!RemoteTVDevice.isAllowedLanHost(device.host)) return false
        val epoch = statusEpoch.incrementAndGet()
        updateState { it.copy(isSending = true) }
        return try {
            val decoded = withContext(Dispatchers.IO) {
                val req = requestBuilder("${device.baseUrl}/$path")
                    .post(jsonBody.toRequestBody(JSON_MEDIA_TYPE))
                    .build()
                httpClient.newCall(req).execute().use { resp ->
                    val raw = resp.body?.string().orEmpty()
                    if (!resp.isSuccessful) {
                        val err = runCatching { json.decodeFromString<ErrorPayload>(raw).error }.getOrNull()
                        throw IOException(err ?: "TV receiver error (HTTP ${resp.code})")
                    }
                    runCatching { json.decodeFromString<RemoteTVStatus>(raw) }.getOrNull()
                }
            }
            if (epoch == statusEpoch.get() && _state.value.selectedDevice?.id == device.id) {
                if (decoded != null) {
                    updateDeviceName(device.id, decoded.deviceName)
                    updateState {
                        it.copy(
                            status = decoded,
                            isReachable = true,
                            isSending = false,
                            lastError = decoded.error,
                        )
                    }
                } else {
                    updateState { it.copy(isReachable = true, isSending = false, lastError = null) }
                }
            } else {
                updateState { it.copy(isSending = false) }
            }
            startPollingIfNeeded()
            decoded?.error == null
        } catch (e: Exception) {
            updateState {
                it.copy(
                    isSending = false,
                    isReachable = false,
                    lastError = e.message ?: "Unable to reach ${device.name}",
                )
            }
            false
        }
    }

    private fun requestBuilder(url: String): Request.Builder {
        val builder = Request.Builder().url(url)
        val token = _state.value.authToken
        if (token.isNotEmpty()) {
            builder.header("X-TiTube-Token", token)
        }
        return builder
    }

    private fun updateDeviceName(id: String, name: String) {
        if (name.isEmpty()) return
        if (manualDevice?.id == id) manualDevice = manualDevice?.copy(name = name)
        discoveredDevices[id]?.let { discoveredDevices[id] = it.copy(name = name) }
        if (_state.value.selectedDevice?.id == id) {
            updateState { it.copy(selectedDevice = it.selectedDevice?.copy(name = name)) }
        }
        rebuildDevices()
    }

    private fun rebuildDevices() {
        val list = discoveredDevices.values.sortedBy { it.name.lowercase() }.toMutableList()
        manualDevice?.let { manual ->
            val matchPredicate: (RemoteTVDevice) -> Boolean = {
                it.host.equals(manual.host, ignoreCase = true) && it.port == manual.port
            }
            if (_state.value.selectedDevice?.id == manual.id) {
                list.removeAll(matchPredicate)
                list.add(manual)
            } else if (list.none(matchPredicate)) {
                list.add(manual)
            }
        }
        val currentSelected = _state.value.selectedDevice
        val nextSelected = when {
            currentSelected != null -> list.firstOrNull { it.id == currentSelected.id } ?: currentSelected
            savedSelectedId != null -> list.firstOrNull { it.id == savedSelectedId }
            else -> list.firstOrNull()
        }
        updateState { it.copy(devices = list, selectedDevice = nextSelected) }
    }

    private fun startPollingIfNeeded() {
        if (pollJob?.isActive == true) return
        pollJob = scope.launch {
            while (isActive) {
                delay(1500L)
                if (_state.value.selectedDevice != null) {
                    refreshStatus()
                }
            }
        }
    }

    private inline fun updateState(transform: (RemoteTVState) -> RemoteTVState) {
        _state.value = transform(_state.value)
    }

    @Serializable
    private data class PlayPayload(
        val videoID: String,
        val title: String,
        val startSeconds: Double,
        val maxHeight: Int,
        val sponsorBlock: Boolean,
    )

    @Serializable
    private data class SeekPayload(val seconds: Double? = null, val delta: Double? = null)

    @Serializable
    private data class VolumePayload(val volume: Double? = null, val muted: Boolean? = null)

    @Serializable
    private data class SpeedPayload(val speed: Double)

    @Serializable
    private data class ErrorPayload(val error: String? = null)

    companion object {
        private const val TAG = "RemoteTVClient"
        private const val KEY_MANUAL_ADDRESS = "remoteTV.manualAddress"
        private const val KEY_SELECTED_ID = "remoteTV.selectedDeviceID"
        private const val KEY_AUTH_TOKEN = "remoteTV.authToken"
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

        fun preferredAddress(addresses: List<InetAddress>): String? {
            val ipv4 = addresses.filterIsInstance<Inet4Address>()
                .mapNotNull { it.hostAddress }
                .firstOrNull { !it.startsWith("169.254.") }
            return ipv4 ?: addresses.firstOrNull()?.hostAddress
        }

        private fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(4, TimeUnit.SECONDS)
            .readTimeout(6, TimeUnit.SECONDS)
            .writeTimeout(4, TimeUnit.SECONDS)
            .build()
    }
}
