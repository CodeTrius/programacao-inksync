package com.example.inksync

import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognition
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognitionModel
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognitionModelIdentifier
import com.google.mlkit.vision.digitalink.recognition.DigitalInkRecognizerOptions
import com.google.mlkit.vision.digitalink.recognition.Ink
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Handwriting is recognized on device; downloading a model requires network. */
class HandwritingRecognitionHandler : MethodChannel.MethodCallHandler {
    private val model by lazy {
        val identifier = DigitalInkRecognitionModelIdentifier.fromLanguageTag("pt-BR")
            ?: DigitalInkRecognitionModelIdentifier.fromLanguageTag("pt")
            ?: error("Portuguese handwriting model unavailable")
        DigitalInkRecognitionModel.builder(identifier).build()
    }
    private val manager = RemoteModelManager.getInstance()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "modelStatus" -> manager.isModelDownloaded(model)
                    .addOnSuccessListener { result.success(it) }
                    .addOnFailureListener { result.error("model_status", "Modelo indisponível.", null) }
                "downloadModel" -> manager.download(model, DownloadConditions.Builder().build())
                    .addOnSuccessListener { result.success(null) }
                    .addOnFailureListener { result.error("download_failed", "Não foi possível baixar o modelo.", null) }
                "recognize" -> recognize(call, result)
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            result.error("invalid_ink", "Não foi possível preparar o reconhecimento.", null)
        }
    }

    private fun recognize(call: MethodCall, result: MethodChannel.Result) {
        val strokes = call.argument<List<List<Map<String, Number>>>>("strokes")
            ?: throw IllegalArgumentException("Missing strokes")
        require(strokes.isNotEmpty() && strokes.size <= 1000)
        require(strokes.sumOf { it.size } <= 100000)
        val ink = Ink.builder()
        for (points in strokes) {
            require(points.isNotEmpty())
            val stroke = Ink.Stroke.builder()
            for (point in points) {
                val x = point["x"]?.toFloat() ?: throw IllegalArgumentException("Missing x")
                val y = point["y"]?.toFloat() ?: throw IllegalArgumentException("Missing y")
                require(x.isFinite() && y.isFinite())
                // Saved/imported strokes need not share a monotonic time origin.
                stroke.addPoint(Ink.Point.create(x, y))
            }
            ink.addStroke(stroke.build())
        }
        manager.isModelDownloaded(model).addOnSuccessListener { ready ->
            if (!ready) {
                result.error("model_missing", "Baixe o modelo de português primeiro.", null)
            } else {
                try {
                    val recognizer = DigitalInkRecognition.getClient(
                        DigitalInkRecognizerOptions.builder(model).build())
                    try {
                        recognizer.recognize(ink.build())
                            .addOnSuccessListener { recognized ->
                                result.success(recognized.candidates.take(5).map { it.text })
                            }
                            .addOnFailureListener {
                                result.error("recognition_failed", "Não foi possível reconhecer a escrita.", null)
                            }
                            .addOnCompleteListener { recognizer.close() }
                    } catch (error: Exception) {
                        recognizer.close()
                        throw error
                    }
                } catch (_: Exception) {
                    result.error("recognition_failed", "Não foi possível iniciar o reconhecimento.", null)
                }
            }
        }.addOnFailureListener {
            result.error("model_status", "Não foi possível consultar o modelo.", null)
        }
    }
}
