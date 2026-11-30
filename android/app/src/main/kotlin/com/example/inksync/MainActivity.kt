package com.example.inksync

import android.content.Intent
import android.os.Bundle

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val sharedInbox by lazy { SharedInboxHandler(applicationContext) }
    private val studyAccess by lazy { StudyAccessHandler(this) }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) sharedInbox.receive(intent)
        if (savedInstanceState == null) studyAccess.receive(intent)
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sharedInbox.receive(intent)
        studyAccess.receive(intent)
    }
    override fun onDestroy() {
        sharedInbox.detach()
        studyAccess.detach()
        super.onDestroy()
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val inboxChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inksync/shared_inbox")
        sharedInbox.channel = inboxChannel
        inboxChannel.setMethodCallHandler(sharedInbox)
        val studyChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inksync/study_access")
        studyAccess.channel = studyChannel
        studyChannel.setMethodCallHandler(studyAccess)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inksync/handwriting")
            .setMethodCallHandler(HandwritingRecognitionHandler())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inksync/image_text")
            .setMethodCallHandler(ImageTextHandler(applicationContext))
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        studyAccess.permissionResponse(requestCode)
    }
}
