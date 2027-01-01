package app.stormgate.client

import android.os.Handler
import android.os.Looper
import org.json.JSONObject

/** Что запускать. Конфигурация содержит ключи подписки, поэтому на диск попадает только через [SecretFile]. */
data class Plan(val config: String, val title: String, val port: Int, val secret: String) {

    fun encode(): String = JSONObject()
        .put("config", config).put("title", title).put("port", port).put("secret", secret)
        .toString()

    /** Прежний порт за время простоя могла занять другая программа. */
    fun onPort(port: Int): Plan {
        val json = JSONObject(config)
        json.getJSONObject("experimental").getJSONObject("clash_api").put("external_controller", "127.0.0.1:$port")
        return copy(config = json.toString(), port = port)
    }

    companion object {
        fun decode(text: String?): Plan? = runCatching {
            val json = JSONObject(text!!)
            Plan(json.getString("config"), json.getString("title"), json.getInt("port"), json.getString("secret"))
        }.getOrNull()
    }
}

/** Имена совпадают с `LinkState` в приложении. */
enum class Phase { off, connecting, on, stopping }

/**
 * Состояние туннеля, общее для службы и экрана: они живут в одном процессе, но экран может быть закрыт.
 * Меняется и читается в главном потоке.
 */
object Tunnel {
    private val main = Handler(Looper.getMainLooper())

    var phase = Phase.off
        private set
    var since = 0L
        private set
    var plan: Plan? = null
        private set
    var labels: Map<String, String> = emptyMap()
    var routeVerified = false

    /** Экран приложения, если он открыт. */
    var listener: ((Map<String, Any?>) -> Unit)? = null

    /** Обновляет уведомление, если служба работает. */
    var redraw: (() -> Unit)? = null

    private val waiting = mutableListOf<() -> Unit>()

    fun onMain(action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) action() else main.post(action)
    }

    fun set(next: Phase, plan: Plan? = null, failure: String? = null) = onMain {
        // Never carry a former session's verified notification into a native restart.
        labels = labels - "on"
        routeVerified = false
        phase = next
        if (plan != null) this.plan = plan
        since = if (next == Phase.on) System.currentTimeMillis() else 0L
        listener?.invoke(snapshot() + mapOf("type" to "state", "failure" to failure))
        if (next == Phase.off) {
            this.plan = null
            val done = waiting.toList()
            waiting.clear()
            done.forEach { it() }
        }
        redraw?.invoke()
    }

    fun snapshot(): Map<String, Any?> =
        mapOf("state" to phase.name, "since" to since, "port" to plan?.port, "secret" to plan?.secret)

    /** Вызывает [action], когда туннель закрыт. */
    fun whenOff(action: () -> Unit) = onMain { if (phase == Phase.off) action() else waiting.add(action) }

    fun log(text: String) = onMain { listener?.invoke(mapOf("type" to "log", "text" to text)) }

    fun rename(title: String) {
        plan = plan?.copy(title = title)
        redraw?.invoke()
    }
}
