package app.stormgate.client

import android.annotation.SuppressLint
import android.net.DnsResolver
import android.os.Build
import android.os.CancellationSignal
import android.system.ErrnoException
import android.system.OsConstants
import io.nekohasekai.libbox.ExchangeContext
import io.nekohasekai.libbox.LocalDNSTransport
import java.net.Inet4Address
import java.net.UnknownHostException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Имена самих узлов. Их нужно узнать до туннеля, поэтому вопрос уходит в обычную сеть через системный механизм.
 * Все остальные запросы ядро отправляет внутри туннеля.
 */
class SystemDns(private val network: NetworkWatch) : LocalDNSTransport {

    /** Полные запросы DNS система принимает с Android 10, раньше умеет искать только адреса по имени. */
    override fun raw() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q

    @SuppressLint("NewApi") // ядро вызывает этот метод, только если raw() разрешил
    override fun exchange(ctx: ExchangeContext, message: ByteArray) {
        val target = network.current ?: return ctx.errnoCode(OsConstants.ENETUNREACH)
        val answered = CountDownLatch(1)
        val cancel = CancellationSignal()
        ctx.onCancel {
            cancel.cancel()
            answered.countDown()
        }
        DnsResolver.getInstance().rawQuery(
            target,
            message,
            DnsResolver.FLAG_NO_RETRY,
            { it.run() },
            cancel,
            object : DnsResolver.Callback<ByteArray> {
                override fun onAnswer(answer: ByteArray, rcode: Int) {
                    if (rcode == 0) ctx.rawSuccess(answer) else ctx.errorCode(rcode)
                    answered.countDown()
                }

                override fun onError(error: DnsResolver.DnsException) {
                    ctx.errnoCode((error.cause as? ErrnoException)?.errno ?: OsConstants.EIO)
                    answered.countDown()
                }
            },
        )
        if (!answered.await(WAIT_SECONDS, TimeUnit.SECONDS)) {
            cancel.cancel()
            ctx.errnoCode(OsConstants.ETIMEDOUT)
        }
    }

    override fun lookup(ctx: ExchangeContext, network: String, domain: String) {
        val target = this.network.current ?: return ctx.errnoCode(OsConstants.ENETUNREACH)
        try {
            val found = target.getAllByName(domain).filter { (it is Inet4Address) == (network != "ip6") }
            ctx.success(found.mapNotNull { it.hostAddress }.joinToString("\n"))
        } catch (_: UnknownHostException) {
            ctx.errorCode(NAME_NOT_FOUND)
        }
    }

    private companion object {
        const val WAIT_SECONDS = 10L
        const val NAME_NOT_FOUND = 3
    }
}
