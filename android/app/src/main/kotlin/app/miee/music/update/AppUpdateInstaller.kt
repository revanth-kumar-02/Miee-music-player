package app.miee.music.update

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/**
 * Native Android bridge for safe, in-place APK update verification & installation.
 *
 * Enforces:
 * - Package identity must equal the currently installed package (`app.miee.music`).
 * - Archive versionCode must be >= installed versionCode (no downgrades).
 * - Signing certificate SHA-256 must match the installed app certificate.
 * - Uses FileProvider content:// URIs; never bypasses Android user confirmation.
 */
class AppUpdateInstaller(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "app.miee.music/app_update"
        private const val EXPECTED_PACKAGE_ID = "app.miee.music"
    }

    private var activity: Activity? = null

    fun attachActivity(activity: Activity) {
        this.activity = activity
    }

    fun detachActivity() {
        this.activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAppVersion" -> handleGetAppVersion(result)
            "canRequestPackageInstalls" -> handleCanRequestPackageInstalls(result)
            "openInstallPermissionSettings" -> handleOpenInstallPermissionSettings(result)
            "verifyApk" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGUMENT", "APK path is required", null)
                    return
                }
                result.success(verifyApkInternal(path))
            }
            "installApk" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGUMENT", "APK path is required", null)
                    return
                }
                handleInstallApk(path, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleGetAppVersion(result: MethodChannel.Result) {
        try {
            val info = getInstalledPackageInfo(withSignatures = false)
            val versionCode = getLongVersionCode(info)
            val versionName = info.versionName ?: "0.0.0"
            result.success(
                mapOf(
                    "versionName" to versionName,
                    "versionCode" to versionCode.toInt(),
                    "packageName" to info.packageName
                )
            )
        } catch (e: Exception) {
            result.error("VERSION_ERROR", e.message, null)
        }
    }

    private fun handleCanRequestPackageInstalls(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            result.success(context.packageManager.canRequestPackageInstalls())
        } else {
            result.success(true)
        }
    }

    private fun handleOpenInstallPermissionSettings(result: MethodChannel.Result) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}")
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                (activity ?: context).startActivity(intent)
            }
            result.success(true)
        } catch (e: Exception) {
            result.error("SETTINGS_ERROR", e.message, null)
        }
    }

    private fun handleInstallApk(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!isPathInsideAppPrivateUpdates(file)) {
                result.success(
                    mapOf(
                        "launched" to false,
                        "code" to "INVALID_PATH",
                        "message" to "APK must be stored in app-private updates directory."
                    )
                )
                return
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !context.packageManager.canRequestPackageInstalls()
            ) {
                result.success(
                    mapOf(
                        "launched" to false,
                        "code" to "PERMISSION_REQUIRED",
                        "message" to "Install unknown apps permission is required."
                    )
                )
                return
            }

            val verification = verifyApkInternal(path)
            if (verification["valid"] != true) {
                result.success(
                    mapOf(
                        "launched" to false,
                        "code" to (verification["code"] ?: "VERIFICATION_FAILED"),
                        "message" to (verification["message"] ?: "APK verification failed.")
                    )
                )
                return
            }

            val authority = "${context.packageName}.update_fileprovider"
            val apkUri = FileProvider.getUriForFile(context, authority, file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(apkUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

            val host = activity ?: context
            host.startActivity(intent)
            result.success(
                mapOf(
                    "launched" to true,
                    "code" to "INSTALLER_LAUNCHED",
                    "message" to "Android package installer opened."
                )
            )
        } catch (e: Exception) {
            result.success(
                mapOf(
                    "launched" to false,
                    "code" to "INSTALL_ERROR",
                    "message" to (e.message ?: "Unable to launch package installer.")
                )
            )
        }
    }

    private fun verifyApkInternal(path: String): Map<String, Any> {
        return try {
            val file = File(path)
            if (!file.exists() || !file.isFile || file.length() <= 0L) {
                return mapOf(
                    "valid" to false,
                    "code" to "FILE_MISSING",
                    "message" to "Downloaded APK file is missing or empty."
                )
            }
            if (!isPathInsideAppPrivateUpdates(file)) {
                return mapOf(
                    "valid" to false,
                    "code" to "INVALID_PATH",
                    "message" to "APK file path is outside the app-private updates folder."
                )
            }

            val installedInfo = getInstalledPackageInfo(withSignatures = true)
            val installedVersionCode = getLongVersionCode(installedInfo)
            val installedCerts = extractSignatureSha256Set(installedInfo)

            val archiveInfo = getArchivePackageInfo(file.absolutePath)
                ?: return mapOf(
                    "valid" to false,
                    "code" to "INVALID_APK",
                    "message" to "Could not parse APK archive metadata."
                )

            if (archiveInfo.packageName != EXPECTED_PACKAGE_ID ||
                archiveInfo.packageName != context.packageName
            ) {
                return mapOf(
                    "valid" to false,
                    "code" to "PACKAGE_MISMATCH",
                    "message" to "APK package (${archiveInfo.packageName}) does not match $EXPECTED_PACKAGE_ID."
                )
            }

            val archiveVersionCode = getLongVersionCode(archiveInfo)
            if (archiveVersionCode < installedVersionCode) {
                return mapOf(
                    "valid" to false,
                    "code" to "DOWNGRADE_BLOCKED",
                    "message" to "Update version code ($archiveVersionCode) is lower than installed ($installedVersionCode)."
                )
            }

            val archiveCerts = extractSignatureSha256Set(archiveInfo)
            if (installedCerts.isEmpty() || archiveCerts.isEmpty() ||
                installedCerts.intersect(archiveCerts).isEmpty()
            ) {
                return mapOf(
                    "valid" to false,
                    "code" to "SIGNATURE_MISMATCH",
                    "message" to "APK signing certificate does not match the installed app."
                )
            }

            mapOf(
                "valid" to true,
                "code" to "VERIFIED",
                "packageName" to archiveInfo.packageName,
                "versionCode" to archiveVersionCode.toInt(),
                "versionName" to (archiveInfo.versionName ?: "")
            )
        } catch (e: Exception) {
            mapOf(
                "valid" to false,
                "code" to "VERIFY_ERROR",
                "message" to (e.message ?: "APK verification failed.")
            )
        }
    }

    private fun isPathInsideAppPrivateUpdates(file: File): Boolean {
        val canonical = file.canonicalPath
        val filesUpdates = File(context.filesDir, "updates").canonicalPath
        val cacheUpdates = File(context.cacheDir, "updates").canonicalPath
        return canonical.startsWith(filesUpdates + File.separator) ||
            canonical.startsWith(cacheUpdates + File.separator)
    }

    @Suppress("DEPRECATION")
    private fun getInstalledPackageInfo(withSignatures: Boolean): PackageInfo {
        val pm = context.packageManager
        val flags = if (withSignatures) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                PackageManager.GET_SIGNATURES
            }
        } else {
            0
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(flags.toLong())
            )
        } else {
            pm.getPackageInfo(context.packageName, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun getArchivePackageInfo(apkPath: String): PackageInfo? {
        val pm = context.packageManager
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageArchiveInfo(
                apkPath,
                PackageManager.PackageInfoFlags.of(flags.toLong())
            )
        } else {
            pm.getPackageArchiveInfo(apkPath, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun getLongVersionCode(info: PackageInfo): Long {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
    }

    @Suppress("DEPRECATION")
    private fun extractSignatureSha256Set(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo ?: return emptySet()
            if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
        } else {
            info.signatures ?: return emptySet()
        }
        val md = MessageDigest.getInstance("SHA-256")
        return signatures.map { sig ->
            md.reset()
            md.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
        }.toSet()
    }
}
