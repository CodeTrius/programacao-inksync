package com.example.inksync

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class ImageTextHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    private var busy = false
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "recognize") { result.notImplemented(); return }
        if (busy) { result.error("busy", "Aguarde o reconhecimento atual.", null); return }
        val path = call.argument<String>("path")
        if (path.isNullOrBlank()) { result.error("invalid", "Imagem indisponível.", null); return }
        try {
            val file = File(path).canonicalFile
            val root = File(context.applicationInfo.dataDir).canonicalPath + File.separator
            if (!file.path.startsWith(root) || !file.isFile || file.length() > 80L * 1024 * 1024) {
                result.error("invalid", "Imagem indisponível ou muito grande.", null); return
            }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0 || bounds.outWidth.toLong() * bounds.outHeight > 40000000) {
                result.error("size", "Recorte a imagem para até 40 megapixels antes de reconhecer.", null); return
            }
            val image = InputImage.fromFilePath(context, Uri.fromFile(file))
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            busy = true
            recognizer.process(image)
                .addOnSuccessListener { result.success(it.text) }
                .addOnFailureListener { result.error("recognition", "Não foi possível ler esta imagem.", null) }
                .addOnCompleteListener { recognizer.close(); busy = false }
        } catch (_: Exception) {
            busy = false
            result.error("image", "Não foi possível abrir a imagem.", null)
        }
    }
}
