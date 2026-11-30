package com.example.inksync

import android.Manifest
import android.app.*
import android.appwidget.AppWidgetManager
import android.content.*
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Device-local reminders and shortcuts. No notebook files or cloud credentials. */
class StudyAccessHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {
    var channel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null
    fun receive(intent: Intent?) {
        if (intent?.action != OPEN || intent.getStringExtra("token") != token(activity)) return
        val json = intent.getStringExtra("target") ?: return
        try {
            val target = JSONObject(json)
            if (target.optString("owner").isEmpty()) return
            target.put("id", UUID.randomUUID().toString())
            prefs(activity).edit().putString("pending", target.toString()).apply()
            intent.removeExtra("target")
            channel?.invokeMethod("changed", null)
        } catch (_: Exception) { /* Reject malformed external intents. */ }
    }
    fun permissionResponse(code: Int): Boolean {
        if (code != 8172) return false
        if (allowed(activity)) restore(activity)
        permissionResult?.success(allowed(activity))
        permissionResult = null
        return true
    }
    fun detach() { permissionResult?.success(false); permissionResult = null; channel = null }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "setOwner" -> {
                    val owner = call.argument<String>("owner") ?: ""
                    val previous = prefs(activity).getString("owner", "") ?: ""
                    if (previous != owner) {
                        reminders(activity).forEach { cancel(activity, it.optString("id")) }
                        prefs(activity).edit().putString("owner", owner).commit()
                    }
                    restore(activity)
                    InkSyncWidget.updateAll(activity)
                    result.success(null)
                }
                "permission" -> {
                    channelSetup(activity)
                    if (Build.VERSION.SDK_INT >= 33 && activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                        if (permissionResult != null) { result.success(false); return }
                        permissionResult = result
                        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 8172)
                    } else result.success(allowed(activity))
                }
                "status" -> result.success(allowed(activity))
                "pending" -> {
                    val pending = prefs(activity).getString("pending", null)
                    result.success(pending?.let { map(JSONObject(it)) })
                }
                "ack" -> {
                    val old = prefs(activity).getString("pending", null)
                    if (old != null && JSONObject(old).optString("id") == call.argument<String>("id"))
                        prefs(activity).edit().remove("pending").commit()
                    result.success(null)
                }
                "list" -> result.success(reminders(activity).filter { it.optString("owner") == owner(activity) }.map { map(it) })
                "save" -> {
                    if (owner(activity).isEmpty()) throw IllegalStateException("Entre na sua conta primeiro.")
                    if (!allowed(activity)) throw IllegalStateException("Permita as notificações nas configurações do Android.")
                    val args = JSONObject(call.arguments as Map<*, *>)
                    val id = args.optString("id").ifEmpty { UUID.randomUUID().toString() }
                    val at = args.optLong("at")
                    if (at <= System.currentTimeMillis() || args.optString("pageId").isEmpty() || args.optString("notebookId").isEmpty())
                        throw IllegalArgumentException("Escolha uma página e um horário futuro.")
                    val all = reminders(activity)
                    if (all.any { it.optString("id") == id && it.optString("owner") != owner(activity) })
                        throw IllegalArgumentException("Lembrete de outra conta.")
                    if (all.count { it.optString("owner") == owner(activity) } >= 100 && all.none { it.optString("id") == id })
                        throw IllegalArgumentException("Limite de 100 lembretes. Remova os concluídos.")
                    args.put("id", id).put("owner", owner(activity)).put("delivered", false)
                    args.put("title", args.optString("title").take(200))
                    writeReminders(activity, all.filter { it.optString("id") != id } + args)
                    schedule(activity, args)
                    result.success(null)
                }
                "delete" -> {
                    val id = call.argument<String>("id") ?: ""
                    val all = reminders(activity)
                    if (all.any { it.optString("id") == id && it.optString("owner") == owner(activity) }) {
                        cancel(activity, id)
                        writeReminders(activity, all.filter { it.optString("id") != id })
                    }
                    result.success(null)
                }
                "validateTargets" -> {
                    if (call.argument<String>("owner") != owner(activity)) { result.success(null); return }
                    val pages = call.argument<List<String>>("pages")?.toSet() ?: emptySet()
                    val all = reminders(activity)
                    val invalid = all.filter { it.optString("owner") == owner(activity) && !pages.contains(it.optString("notebookId") + ":" + it.optString("pageId")) }
                    invalid.forEach { cancel(activity, it.optString("id")) }
                    writeReminders(activity, all - invalid.toSet())
                    result.success(null)
                }
                "widget" -> {
                    if (owner(activity).isEmpty()) throw IllegalStateException("Entre na sua conta primeiro.")
                    val args = JSONObject(call.arguments as Map<*, *>).put("owner", owner(activity))
                    prefs(activity).edit().putString("widget", args.toString()).commit()
                    InkSyncWidget.updateAll(activity)
                    val manager = AppWidgetManager.getInstance(activity)
                    val supported = Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported
                    if (supported) manager.requestPinAppWidget(ComponentName(activity, InkSyncWidget::class.java), null, null)
                    result.success(supported)
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("study_access", error.message ?: "Não foi possível concluir.", null)
        }
    }
    companion object {
        const val OPEN = "com.example.inksync.STUDY_OPEN"
        const val CHANNEL = "inksync_reviews"
        fun prefs(c: Context) = c.getSharedPreferences("study_access", Context.MODE_PRIVATE)
        fun owner(c: Context) = prefs(c).getString("owner", "") ?: ""
        fun token(c: Context): String {
            val saved = prefs(c).getString("token", null)
            if (saved != null) return saved
            val value = UUID.randomUUID().toString()
            prefs(c).edit().putString("token", value).commit()
            return value
        }
        fun reminders(c: Context): List<JSONObject> {
            val array = JSONArray(prefs(c).getString("reminders", "[]"))
            return (0 until array.length()).map { array.getJSONObject(it) }
        }
        fun writeReminders(c: Context, list: List<JSONObject>) {
            prefs(c).edit().putString("reminders", JSONArray(list).toString()).commit()
        }
        fun map(j: JSONObject): Map<String, Any?> = j.keys().asSequence().associateWith { if (j.isNull(it)) null else j.get(it) }
        fun channelSetup(c: Context) {
            if (Build.VERSION.SDK_INT >= 26) {
                c.getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, "Lembretes de revisão", NotificationManager.IMPORTANCE_DEFAULT))
            }
        }
        fun allowed(c: Context): Boolean {
            val manager = c.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) return false
            if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return false
            return Build.VERSION.SDK_INT < 26 || manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        }
        private fun alarm(c: Context, id: String) = PendingIntent.getBroadcast(c, 0,
            Intent(c, ReviewReminderReceiver::class.java).setAction("review").setData(Uri.parse("inksync://reminder/$id")),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        fun schedule(c: Context, reminder: JSONObject) {
            if (reminder.optString("owner") != owner(c) || reminder.optBoolean("delivered")) return
            c.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,
                maxOf(System.currentTimeMillis() + 1000, reminder.optLong("at")), alarm(c, reminder.optString("id")))
        }
        fun cancel(c: Context, id: String) {
            c.getSystemService(AlarmManager::class.java).cancel(alarm(c, id))
            c.getSystemService(NotificationManager::class.java).cancel(id, 0)
        }
        fun restore(c: Context) {
            reminders(c).forEach { schedule(c, it) }
        }
        fun launch(c: Context, target: JSONObject, identity: String): PendingIntent {
            val intent = Intent(c, MainActivity::class.java).setAction(OPEN)
                .setData(Uri.parse("inksync://open/$identity"))
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("token", token(c)).putExtra("target", target.toString())
            return PendingIntent.getActivity(c, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
    }
}

class ReviewReminderReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        try {
            val id = intent.data?.lastPathSegment ?: return
            val all = StudyAccessHandler.reminders(c)
            val reminder = all.firstOrNull { it.optString("id") == id } ?: return
            if (reminder.optString("owner") != StudyAccessHandler.owner(c) || reminder.optBoolean("delivered")) return
            if (reminder.optLong("at") > System.currentTimeMillis() + 500) {
                StudyAccessHandler.schedule(c, reminder); return
            }
            StudyAccessHandler.channelSetup(c)
            if (!StudyAccessHandler.allowed(c)) return
            val target = JSONObject(reminder.toString()).put("create", false)
            val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, StudyAccessHandler.CHANNEL) else Notification.Builder(c)
            val notification = builder.setSmallIcon(R.drawable.ic_review_notification)
                .setContentTitle("Hora de revisar")
                .setContentText(reminder.optString("title", "Abrir página no InkSync"))
                .setVisibility(Notification.VISIBILITY_PRIVATE).setAutoCancel(true)
                .setContentIntent(StudyAccessHandler.launch(c, target, "review-$id")).build()
            c.getSystemService(NotificationManager::class.java).notify(id, 0, notification)
            reminder.put("delivered", true)
            StudyAccessHandler.writeReminders(c, all)
        } catch (_: Exception) { /* The next app launch can retry scheduling. */ }
    }
}

class ReviewBootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        if (intent.action !in listOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED, Intent.ACTION_TIME_CHANGED)) return
        try { StudyAccessHandler.restore(c); InkSyncWidget.updateAll(c) } catch (_: Exception) { }
    }
}

class InkSyncWidget : android.appwidget.AppWidgetProvider() {
    override fun onUpdate(c: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) {
            val raw = StudyAccessHandler.prefs(c).getString("widget", null)
            val config = try { raw?.let { JSONObject(it) } } catch (_: Exception) { null }
            val active = config != null && config.optString("owner") == StudyAccessHandler.owner(c) && StudyAccessHandler.owner(c).isNotEmpty()
            val view = RemoteViews(c.packageName, R.layout.inksync_widget)
            view.setTextViewText(R.id.widget_title, if (active) config!!.optString("title", "InkSync") else "InkSync · configure no aplicativo")
            for ((viewId, create) in listOf(R.id.widget_open to false, R.id.widget_new to true)) {
                val target = if (active) JSONObject(config.toString()) else JSONObject().put("owner", StudyAccessHandler.owner(c))
                target.put("id", "widget-$id-$create").put("create", create).put("widget", true)
                view.setOnClickPendingIntent(viewId, StudyAccessHandler.launch(c, target, "widget-$id-$create"))
            }
            manager.updateAppWidget(id, view)
        }
    }
    companion object {
        fun updateAll(c: Context) {
            val manager = AppWidgetManager.getInstance(c)
            InkSyncWidget().onUpdate(c, manager, manager.getAppWidgetIds(ComponentName(c, InkSyncWidget::class.java)))
        }
    }
}
