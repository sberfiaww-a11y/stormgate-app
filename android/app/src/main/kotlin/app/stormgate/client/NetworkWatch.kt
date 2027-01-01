package app.stormgate.client

import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.system.OsConstants
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.StringIterator
import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface
import io.nekohasekai.libbox.NetworkInterface as CoreInterface

/**
 * Следит за настоящей сетью под туннелем. При переходе с Wi-Fi на мобильную сеть и обратно ядро сразу узнаёт новый
 * интерфейс и переносит на него соединения, поэтому туннель не пересоздаётся.
 */
class NetworkWatch(private val service: VpnService) {
    private val connectivity = service.getSystemService(ConnectivityManager::class.java)
    private val thread = HandlerThread("stormgate-network").apply { start() }
    private val handler = Handler(thread.looper)
    private var started = false
    private var validated: Boolean? = null

    @Volatile
    var current: Network? = null
        private set

    @Volatile
    private var listener: InterfaceUpdateListener? = null

    // Построитель сам исключает VPN: собственный туннель сюда не попадёт.
    private val request = NetworkRequest.Builder()
        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        .build()

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            if (current != network) {
                current = network
                validated = null
                Tunnel.networkChanged()
            }
            tell()
        }

        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            if (network == current) {
                val next = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                if (validated != next) {
                    validated = next
                    Tunnel.networkChanged()
                }
            }
        }

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
            if (network == current) {
                Tunnel.networkChanged()
                tell()
            }
        }

        override fun onLost(network: Network) {
            if (network == current) {
                current = null
                validated = null
                Tunnel.networkChanged()
                tell()
            }
        }
    }

    fun start() {
        if (started) return
        started = true
        // Синхронно подхватываем активную не-VPN сеть, чтобы первый DNS-запрос ядра не получил ENETUNREACH до callback.
        connectivity.activeNetwork?.let { active ->
            val caps = connectivity.getNetworkCapabilities(active)
            if (caps != null &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            ) {
                current = active
            }
        }
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> connectivity.registerBestMatchingNetworkCallback(request, callback, handler)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> connectivity.requestNetwork(request, callback, handler)
            else -> connectivity.requestNetwork(request, callback)
        }
    }

    fun stop() {
        listener = null
        if (started) {
            started = false
            runCatching { connectivity.unregisterNetworkCallback(callback) }
        }
        current = null
        validated = null
    }

    fun release() {
        stop()
        thread.quitSafely()
    }

    fun follow(listener: InterfaceUpdateListener?) {
        this.listener = listener
        if (listener != null) handler.post { tell() }
    }

    private fun tell() {
        val network = current
        service.setUnderlyingNetworks(network?.let { arrayOf(it) })
        val target = listener ?: return
        if (network == null) return target.updateDefaultInterface("", -1, false, false)
        // Имя интерфейса появляется чуть позже самой сети.
        repeat(10) {
            val name = connectivity.getLinkProperties(network)?.interfaceName
            val index = name?.let { runCatching { NetworkInterface.getByName(it)?.index }.getOrNull() }
            if (name != null && index != null) {
                val metered = connectivity.getNetworkCapabilities(network)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == false
                target.updateDefaultInterface(name, index, metered, false)
                return
            }
            Thread.sleep(100)
        }
    }

    /** Список интерфейсов для ядра. Прямое чтение системных таблиц новым версиям Android недоступно. */
    @Suppress("DEPRECATION") // замены, которая возвращает все сети сразу, нет
    fun interfaces(): NetworkInterfaceIterator {
        val devices = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        val found = connectivity.allNetworks.mapNotNull { network ->
            val link = connectivity.getLinkProperties(network) ?: return@mapNotNull null
            val abilities = connectivity.getNetworkCapabilities(network) ?: return@mapNotNull null
            if (abilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return@mapNotNull null
            val device = devices.find { it.name == link.interfaceName } ?: return@mapNotNull null
            describe(device, link, abilities)
        }
        return object : NetworkInterfaceIterator {
            private val items = found.iterator()
            override fun hasNext() = items.hasNext()
            override fun next(): CoreInterface = items.next()
        }
    }

    private fun describe(device: NetworkInterface, link: LinkProperties, abilities: NetworkCapabilities) = CoreInterface().apply {
        setName(device.name)
        setIndex(device.index)
        runCatching { setMTU(device.mtu) }
        setAddresses(Lines(device.interfaceAddresses.map { "${plain(it.address)}/${it.networkPrefixLength}" }))
        setDNSServer(Lines(link.dnsServers.map(::plain)))
        setGateway(Lines(link.routes.filter { it.isDefaultRoute }.mapNotNull { route -> route.gateway?.let(::plain) }))
        setMetered(!abilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED))
        setType(
            when {
                abilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
                abilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
                abilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
                else -> Libbox.InterfaceTypeOther
            },
        )
        var flags = 0
        if (abilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) flags = OsConstants.IFF_UP or OsConstants.IFF_RUNNING
        if (device.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK
        if (device.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT
        if (device.supportsMulticast()) flags = flags or OsConstants.IFF_MULTICAST
        setFlags(flags)
    }

    /** Адрес IPv6 без имени интерфейса на конце. */
    private fun plain(address: InetAddress): String =
        (if (address is Inet6Address) Inet6Address.getByAddress(address.address) else address).hostAddress.orEmpty().substringBefore('%')
}

/** Список строк в том виде, в каком его читает ядро. */
class Lines(private val items: List<String>) : StringIterator {
    private var place = 0
    override fun len() = items.size
    override fun hasNext() = place < items.size
    override fun next() = items[place++]
}
