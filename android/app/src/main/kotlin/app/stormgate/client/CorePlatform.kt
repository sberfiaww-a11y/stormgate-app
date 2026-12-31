package app.stormgate.client

import android.content.Context
import android.net.IpPrefix
import android.net.VpnService
import android.os.Build
import io.nekohasekai.libbox.BridgeOptions
import io.nekohasekai.libbox.BridgeSession
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NeighborUpdateListener
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.PlatformUser
import io.nekohasekai.libbox.RoutePrefix
import io.nekohasekai.libbox.RoutePrefixIterator
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.TunOptions
import io.nekohasekai.libbox.WIFIState
import java.io.File
import java.net.InetAddress

/** Подготовка ядра. Выполняется один раз за жизнь процесса. */
object Core {
    private var ready = false

    private fun folder(context: Context) = File(context.noBackupFilesDir, "core")

    @Synchronized
    fun setup(context: Context) {
        if (ready) return
        folder(context).deleteRecursively() // отчёты о прошлых сбоях никуда не отправляются, хранить их незачем
        val options = SetupOptions().apply {
            setBasePath(folder(context).path)
            setWorkingPath(folder(context).path)
            setTempPath(context.cacheDir.path)
            // Ошибка среды Go на этих версиях Android: https://github.com/golang/go/issues/68760
            setFixAndroidStack(
                Build.VERSION.SDK_INT in Build.VERSION_CODES.N..Build.VERSION_CODES.N_MR1 || Build.VERSION.SDK_INT >= Build.VERSION_CODES.P,
            )
            setLogMaxLines(300)
            setCrashReportSource("core")
        }
        Libbox.setup(options)
        ready = true
    }

    /** При каждом запуске ядро оставляет открытую копию конфигурации для своих отчётов. В ней ключи подписки. */
    fun forgetConfig(context: Context) {
        File(folder(context), "configuration.json").delete()
    }
}

/** То, что ядро просит у Android: адаптер туннеля, сокеты мимо него, список сетей и поиск имён узлов. */
class CorePlatform(private val service: TunnelService, private val network: NetworkWatch) : PlatformInterface {
    private val dns = SystemDns(network)

    override fun openTun(options: TunOptions): Int {
        val builder = service.Builder()
            .setSession(service.getString(R.string.app_name))
            .setMtu(options.getMTU())
            .setConfigureIntent(service.screen())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) builder.setMetered(false)
        var hasInet4 = false
        var hasInet6 = false
        options.getInet4Address().each {
            hasInet4 = true
            builder.addAddress(it.address(), it.prefix())
        }
        options.getInet6Address().each {
            hasInet6 = true
            builder.addAddress(it.address(), it.prefix())
        }
        if (options.getAutoRoute()) {
            if (options.getDNSMode().getValue() != Libbox.DNSModeDisabled) options.getDNSServerAddress().each { builder.addDnsServer(it) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                if (!options.getInet4RouteAddress().each { builder.addRoute(it.network()) } && hasInet4) builder.addRoute("0.0.0.0", 0)
                if (!options.getInet6RouteAddress().each { builder.addRoute(it.network()) } && hasInet6) builder.addRoute("::", 0)
                options.getInet4RouteExcludeAddress().each { builder.excludeRoute(it.network()) }
                options.getInet6RouteExcludeAddress().each { builder.excludeRoute(it.network()) }
            } else {
                // Старые версии исключений не знают: ядро само раскладывает маршруты вокруг них.
                options.getInet4RouteRange().each { builder.addRoute(it.address(), it.prefix()) }
                options.getInet6RouteRange().each { builder.addRoute(it.address(), it.prefix()) }
            }
        }
        val tunnel = builder.establish() ?: throw IllegalStateException("VPN permission is missing")
        return service.adopt(tunnel)
    }

    /** Сокеты самого ядра выходят мимо туннеля, иначе соединение с узлом пошло бы внутрь самого себя. */
    override fun usePlatformAutoDetectInterfaceControl() = true

    override fun autoDetectInterfaceControl(fd: Int) {
        service.protect(fd)
    }

    override fun localDNSTransport(): LocalDNSTransport = dns
    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) = network.follow(listener)
    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) = network.follow(null)
    override fun getInterfaces(): NetworkInterfaceIterator = network.interfaces()

    // Остальное относится к другим системам и к возможностям, которых в приложении нет.
    override fun underNetworkExtension() = false
    override fun underAppStore() = false
    override fun includeAllNetworks() = false
    override fun readWIFIState(): WIFIState? = null
    override fun clearDNSCache() = Unit
    override fun sendNotification(notification: Notification) = Unit
    override fun cancelNotification(identifier: String, typeID: Int) = Unit
    override fun startNeighborMonitor(listener: NeighborUpdateListener) = Unit
    override fun closeNeighborMonitor(listener: NeighborUpdateListener) = Unit
    override fun registerMyInterface(name: String) = Unit
    override fun usePlatformShell() = false
    override fun checkPlatformShell(): Unit = unsupported()
    override fun usePlatformBridge() = false
    override fun createBridge(options: BridgeOptions): BridgeSession = unsupported()
    override fun lookupUser(username: String): PlatformUser = unsupported()
    override fun lookupSFTPServer(): String = unsupported()
    override fun readSystemSSHHostKey(): String = unsupported()
    override fun tailscaleHostname() = ""

    override fun openShellSession(
        user: PlatformUser, command: String, environ: StringIterator, term: String, rows: Int, cols: Int,
    ): ShellSession = unsupported()

    override fun findConnectionOwner(
        ipProtocol: Int, sourceAddress: String, sourcePort: Int, destinationAddress: String, destinationPort: Int,
    ): ConnectionOwner = unsupported()

    private fun unsupported(): Nothing = throw UnsupportedOperationException("not supported")

    /** Перебирает список и сообщает, был ли в нём хоть один элемент. */
    private inline fun RoutePrefixIterator.each(action: (RoutePrefix) -> Unit): Boolean {
        var any = false
        while (hasNext()) {
            any = true
            action(next())
        }
        return any
    }

    private inline fun StringIterator.each(action: (String) -> Unit) {
        while (hasNext()) action(next())
    }

    private fun RoutePrefix.network() = IpPrefix(InetAddress.getByName(address()), prefix())
}
