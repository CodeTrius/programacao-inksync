package com.example.inksync

import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** Copies only explicitly shared content URIs into the private inbox. */
class SharedInboxHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    var channel: MethodChannel? = null
    fun detach() { channel = null; worker.shutdown() }
    private val inbox get() = File(context.filesDir, "shared-inbox").also { it.mkdirs() }
    private val limit = 150L * 1024 * 1024

    @Suppress("DEPRECATION")
    fun receive(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND && intent?.action != Intent.ACTION_SEND_MULTIPLE) return
        val uris = try {
            if (intent.action == Intent.ACTION_SEND_MULTIPLE)
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.toList().orEmpty()
            else listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        } catch (_: Exception) { emptyList() }
        worker.execute {
            if (uris.isEmpty()) errorEntry("O aplicativo de origem não enviou um arquivo acessível.")
            if (uris.size > 20) errorEntry("Recebidos apenas os primeiros 20 arquivos. Compartilhe os restantes separadamente.")
            for (uri in uris.distinct().take(20)) copy(uri)
            main.post { channel?.invokeMethod("changed", null) }
        }
    }

    private fun metadata(id: String, data: JSONObject) {
        val temporary = File(inbox, "$id.json.part")
        temporary.writeText(data.toString())
        check(temporary.renameTo(File(inbox, "$id.json"))) { "Falha ao guardar entrada" }
    }
    private fun errorEntry(message: String) {
        try {
            val id = UUID.randomUUID().toString()
            metadata(id, JSONObject().put("id", id).put("name", "Arquivo não recebido").put("error", message))
        } catch (_: Exception) { /* Disk failure must not crash the receiving Activity. */ }
    }
    private fun copy(uri: Uri) {
        val id = UUID.randomUUID().toString()
        val temporary = File(inbox, "$id.part")
        var completed: File? = null
        try {
            require(uri.scheme == "content") { "Compartilhe usando um aplicativo que forneça acesso ao arquivo." }
            val used = inbox.listFiles()?.sumOf { it.length() } ?: 0L
            require(used < 500L * 1024 * 1024) { "A caixa de entrada está cheia. Importe ou descarte arquivos antes de receber outros." }
            var name = "Arquivo compartilhado"
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIndex >= 0) name = cursor.getString(nameIndex)?.take(200) ?: name
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) require(cursor.getLong(sizeIndex) <= limit) { "Limite de 150 MB por arquivo compartilhado." }
                }
            }
            context.contentResolver.openInputStream(uri).use { input ->
                requireNotNull(input) { "Sem permissão para ler o arquivo." }
                temporary.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        total += count
                        require(total <= limit && used + total <= 500L * 1024 * 1024) { "Arquivo ou caixa de entrada acima do limite de espaço." }
                        output.write(buffer, 0, count)
                    }
                }
            }
            val signature = ByteArray(5)
            val isPdf = temporary.inputStream().use { it.read(signature) == 5 } && String(signature, Charsets.US_ASCII) == "%PDF-"
            val kind = if (isPdf) "pdf" else {
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(temporary.path, options)
                require(options.outWidth > 0 && options.outHeight > 0 && options.outWidth.toLong() * options.outHeight <= 40_000_000L) { "Formato de imagem não suportado ou imagem acima de 40 megapixels." }
                "image"
            }
            completed = File(inbox, "$id.$kind")
            check(temporary.renameTo(completed))
            metadata(id, JSONObject().put("id", id).put("name", name.replace(Regex("[\\p{Cntrl}]"), " "))
                .put("kind", kind).put("path", completed.path).put("bytes", completed.length()))
        } catch (e: Exception) {
            temporary.delete()
            completed?.delete()
            errorEntry(e.message ?: "Não foi possível receber este arquivo. Tente compartilhar novamente.")
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            try {
                val response: Any? = when (call.method) {
                    "pending" -> inbox.listFiles()?.filter { it.extension == "json" }?.sortedBy { it.lastModified() }?.map { file ->
                        val json = JSONObject(file.readText())
                        json.keys().asSequence().associateWith { json.get(it) }
                    } ?: emptyList<Map<String, Any>>()
                    "dismiss" -> {
                        val id = call.argument<String>("id") ?: ""
                        require(id.matches(Regex("[a-f0-9-]{36}")))
                        // Paths are constructed from a validated ID, never supplied by a sender.
                        for (extension in listOf("pdf", "image", "json")) {
                            val file = File(inbox, "$id.$extension")
                            if (file.exists()) check(file.delete())
                        }
                        null
                    }
                    else -> throw IllegalArgumentException("Método desconhecido")
                }
                main.post { result.success(response) }
            } catch (_: Exception) {
                main.post { result.error("shared_inbox", "Não foi possível acessar a caixa de entrada.", null) }
            }
        }
    }
}
