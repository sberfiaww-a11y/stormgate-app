package app.stormgate.client

import android.os.Handler
import android.os.Looper
import org.json.JSONObject

/** Что запускать. Конфигурация содержит ключи подписки, поэтому на диск попадает только через [SecretFile]. */
data class Plan(val config: String, val title: String, val port: Int, val secret: String,
                val configurationRevision: String? = null) {

    fun encode(): String = JSONObject()
        .put("config", config).put("title", title).put("port", port).put("secret", secret)
        .put("configurationRevision", configurationRevision)
        .toString()

    /** Прежний порт за время простоя могла занять другая программа. */
    fun onPort(port: Int): Plan {
        val json = JSONObject(config)
        json.getJSONObject("experimental").getJSONObject("clash_api").put("external_controller", "127.0.0.1:$port")
        return copy(config = json.toString(), port = port)
    }

    /** Change only the selected member of the acknowledged selector. Keep credentials and controller intact. */
    fun withSelection(group: String, tag: String, title: String): Plan? = runCatching {
        val json = JSONObject(config)
        val outbounds = json.getJSONArray("outbounds")
        val selector = (0 until outbounds.length()).map { outbounds.getJSONObject(it) }.singleOrNull {
            it.optString("type") == "selector" && it.optString("tag") == group
        } ?: return@runCatching null
        val members = selector.getJSONArray("outbounds")
        if ((0 until members.length()).none { members.getString(it) == tag }) return@runCatching null
        if (selector.optString("default") == tag && this.title == title) return@runCatching this
        selector.put("default", tag)
        copy(config = json.toString(), title = title)
    }.getOrNull()

    companion object {
        fun decode(text: String?): Plan? = runCatching {
            val json = JSONObject(text!!)
            Plan(json.getString("config"), json.getString("title"), json.getInt("port"), json.getString("secret"),
                json.optString("configurationRevision").takeIf { it.matches(Regex("[a-f0-9]{64}")) })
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
        private set
    var networkRevision = 0L
        private set
    private val expireProof = Runnable {
        labels = labels - "on"
        routeVerified = false
        redraw?.invoke()
    }

    /** The notification can outlive the Flutter Activity. Expire its proof without Dart. */
    fun describe(newLabels: Map<String, String>, verifiedUntil: Long?) {
        main.removeCallbacks(expireProof)
        val remaining = (verifiedUntil ?: 0L) - System.currentTimeMillis()
        routeVerified = remaining in 1L..120_000L
        labels = if (routeVerified || verifiedUntil == null) newLabels else newLabels - "on"
        if (routeVerified) main.postDelayed(expireProof, remaining)
    }

    fun networkChanged() = onMain {
        if (phase == Phase.on) {
            networkRevision++
            main.removeCallbacks(expireProof)
            labels = labels - "on"
            routeVerified = false
            listener?.invoke(snapshot() + mapOf("type" to "network"))
            redraw?.invoke()
        }
    }

    fun remember(next: Plan) {
        plan = next
        redraw?.invoke()
    }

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
        main.removeCallbacks(expireProof)
        networkRevision++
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
        mapOf("state" to phase.name, "since" to since, "port" to plan?.port, "secret" to plan?.secret,
            "networkRevision" to networkRevision, "configurationRevision" to plan?.configurationRevision)

    /** Вызывает [action], когда туннель закрыт. */
    fun whenOff(action: () -> Unit) = onMain { if (phase == Phase.off) action() else waiting.add(action) }

    fun log(text: String) = onMain { listener?.invoke(mapOf("type" to "log", "text" to text)) }

    fun rename(title: String) {
        plan = plan?.copy(title = title)
        redraw?.invoke()
    }
}
