package com.example.job_auto_flow

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private data class Export(val bytes: ByteArray, val reply: MethodChannel.Result)

    private var export: Export? = null
    private var importReply: MethodChannel.Result? = null
    private val documentRequest = 741
    private val importRequest = 742
    private val maxPdfBytes = 8 * 1024 * 1024

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "job_auto_flow/documents")
            .setMethodCallHandler { call, reply ->
                if (call.method == "pickPdf") {
                    pickPdf(reply)
                    return@setMethodCallHandler
                }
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

    private fun pickPdf(reply: MethodChannel.Result) {
        if (importReply != null || export != null) {
            reply.error("picker_unavailable", null, null)
            return
        }
        importReply = reply
        try {
            val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/pdf"
            }
            @Suppress("DEPRECATION")
            startActivityForResult(picker, importRequest)
        } catch (_: Exception) {
            importReply = null
            reply.error("picker_unavailable", null, null)
        }
    }

    private fun readPdf(uri: Uri, reply: MethodChannel.Result) {
        Thread {
            try {
                val bytes = ByteArrayOutputStream()
                requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                    val buffer = ByteArray(8192)
                    while (true) {
                        val count = input.read(buffer)
                        if (count == -1) break
                        if (bytes.size() + count > maxPdfBytes) {
                            runOnUiThread { reply.error("pdf_too_large", null, null) }
                            return@Thread
                        }
                        bytes.write(buffer, 0, count)
                    }
                }
                val content = bytes.toByteArray()
                runOnUiThread { reply.success(content) }
            } catch (_: Exception) {
                runOnUiThread { reply.error("read_failed", null, null) }
            }
        }.start()
    }

    @Deprecated("Receives the Android document picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == importRequest) {
            val reply = importReply ?: return
            importReply = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                readPdf(uri, reply)
            } else {
                reply.success(null)
            }
            return
        }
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
