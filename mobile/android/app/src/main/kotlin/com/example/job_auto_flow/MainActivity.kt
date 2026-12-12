package com.example.job_auto_flow

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private data class Export(val bytes: ByteArray, val reply: MethodChannel.Result)

    private var export: Export? = null
    private val documentRequest = 741

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "job_auto_flow/documents")
            .setMethodCallHandler { call, reply ->
                if (call.method != "savePdf") {
                    reply.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.argument<ByteArray>("bytes")
                val name = call.argument<String>("name") ?: "CV.pdf"
                if (bytes == null || bytes.isEmpty() || export != null) {
                    reply.error("export_unavailable", null, null)
                    return@setMethodCallHandler
                }
                export = Export(bytes, reply)
                try {
                    val picker = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/pdf"
                        putExtra(Intent.EXTRA_TITLE, name)
                    }
                    @Suppress("DEPRECATION")
                    startActivityForResult(picker, documentRequest)
                } catch (_: Exception) {
                    export = null
                    reply.error("picker_unavailable", null, null)
                }
            }
    }

    @Deprecated("Receives the Android document picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != documentRequest) return
        val pending = export ?: return
        export = null
        val destination = data?.data
        if (resultCode != Activity.RESULT_OK || destination == null) {
            pending.reply.success(false)
            return
        }
        Thread {
            try {
                requireNotNull(contentResolver.openOutputStream(destination)).use {
                    it.write(pending.bytes)
                }
                runOnUiThread { pending.reply.success(true) }
            } catch (_: Exception) {
                runOnUiThread { pending.reply.error("write_failed", null, null) }
            }
        }.start()
    }
}
