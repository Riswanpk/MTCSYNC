package com.mtc.mtcsync

import android.os.Bundle
import androidx.activity.enableEdgeToEdge
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.mtc.mtcsync/deeplink"

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.mtc.mtcsync/whatsapp").setMethodCallHandler { call, result ->
            when (call.method) {
                "getInstalledWhatsApps" -> {
                    val candidates = listOf("com.whatsapp", "com.whatsapp.w4b")
                    val installed = candidates.filter { pkg ->
                        try {
                            packageManager.getPackageInfo(pkg, 0)
                            true
                        } catch (e: Exception) {
                            false
                        }
                    }
                    result.success(installed)
                }
                "openChat" -> {
                    try {
                        val phone = call.argument<String>("phone") ?: ""
                        val preferredPackage = call.argument<String>("package")
                        val packages = if (!preferredPackage.isNullOrBlank()) {
                            listOf(preferredPackage)
                        } else {
                            listOf("com.whatsapp", "com.whatsapp.w4b")
                        }
                        var launched = false
                        for (pkg in packages) {
                            val installed = try {
                                packageManager.getPackageInfo(pkg, 0); true
                            } catch (e: Exception) { false }
                            if (!installed) continue
                            val intent = android.content.Intent(
                                android.content.Intent.ACTION_VIEW,
                                android.net.Uri.parse("whatsapp://send?phone=$phone")
                            ).apply {
                                setPackage(pkg)
                            }
                            startActivity(intent)
                            launched = true
                            break
                        }
                        result.success(launched)
                    } catch (e: Exception) {
                        result.error("WA_ERROR", e.message, null)
                    }
                }
                "shareFile" -> {
                    try {
                        val phone = call.argument<String>("phone") ?: ""
                        val path = call.argument<String>("path") ?: ""
                        val text = call.argument<String>("text") ?: ""
                        val preferredPackage = call.argument<String>("package")
                        val openChatFirst = call.argument<Boolean>("openChatFirst") ?: false
                        val file = java.io.File(path)
                        val uri = androidx.core.content.FileProvider.getUriForFile(
                            this, "$packageName.wa_share_provider", file
                        )
                        val packages = if (!preferredPackage.isNullOrBlank()) {
                            listOf(preferredPackage)
                        } else {
                            listOf("com.whatsapp", "com.whatsapp.w4b")
                        }
                        var launched = false
                        for (pkg in packages) {
                            val installed = try {
                                packageManager.getPackageInfo(pkg, 0); true
                            } catch (e: Exception) { false }
                            if (!installed) continue
                            val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                                type = "application/pdf"
                                putExtra(android.content.Intent.EXTRA_STREAM, uri)
                                putExtra(android.content.Intent.EXTRA_TEXT, text)
                                putExtra("jid", "$phone@s.whatsapp.net")
                                setPackage(pkg)
                                addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            if (openChatFirst && phone.isNotEmpty()) {
                                // Launch chat + share as one ordered stack (share ends up on top)
                                // so we never depend on starting an activity from the background.
                                val chatIntent = android.content.Intent(
                                    android.content.Intent.ACTION_VIEW,
                                    android.net.Uri.parse("whatsapp://send?phone=$phone")
                                ).apply { setPackage(pkg) }
                                startActivities(arrayOf(chatIntent, intent))
                            } else {
                                startActivity(intent)
                            }
                            launched = true
                            break
                        }
                        result.success(launched)
                    } catch (e: Exception) {
                        result.error("WA_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialDeepLink" -> {
                    val uri = intent?.data?.toString()
                    result.success(uri)
                }
                else -> result.notImplemented()
            }
        }
    }
}
