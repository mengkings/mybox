package com.github.avbox.osc.util

import android.app.Activity
import android.content.Context
import android.os.Build
import android.os.SystemClock

import com.hjq.permissions.OnPermissionCallback
import com.hjq.permissions.XXPermissions
import com.hjq.permissions.permission.PermissionLists
import com.hjq.permissions.permission.base.IPermission

object PermissionHelper {

    @Volatile
    private var notificationAsked: Boolean = false

    private const val HOST_ASK_WINDOW_MS = 5_000L

    @Volatile
    private var hostAskAt = 0L

    @JvmStatic
    fun hostAskedStorageRecently(): Boolean =
        hostAskAt != 0L && SystemClock.elapsedRealtime() - hostAskAt <= HOST_ASK_WINDOW_MS

    // targetSdk >= 33 时 READ_EXTERNAL_STORAGE 已失效，不能再申请：
    // >= 33 走 READ_MEDIA_*（MANAGE_EXTERNAL_STORAGE 已授也算通过），
    // 30..32 走 MANAGE_EXTERNAL_STORAGE，< 30 走旧的读写权限。
    private fun mediaPermissions(): Array<IPermission> = arrayOf(
        PermissionLists.getReadMediaImagesPermission(),
        PermissionLists.getReadMediaVideoPermission(),
        PermissionLists.getReadMediaAudioPermission()
    )

    private fun storagePermissions(): Array<IPermission> = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU -> mediaPermissions()
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
            arrayOf(PermissionLists.getManageExternalStoragePermission())
        else -> arrayOf(
            PermissionLists.getReadExternalStoragePermission(),
            PermissionLists.getWriteExternalStoragePermission()
        )
    }

    // 设备 API < 30 但 targetSdk >= 33 时，READ/WRITE_EXTERNAL_STORAGE
    // 已被系统废弃，XXPermissions 会直接抛异常导致闪退（安卓 9 电视盒子）。
    // 这种组合下不申请存储权限、直接放行进首页，本地文件能不能读由
    // 实际文件访问结果决定。
    private fun storagePermissionUnsupported(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.R &&
            context.applicationInfo.targetSdkVersion >= Build.VERSION_CODES.TIRAMISU

    @JvmStatic
    fun isStorageGranted(context: Context): Boolean {
        if (storagePermissionUnsupported(context)) return true
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                XXPermissions.isGrantedPermission(context, PermissionLists.getManageExternalStoragePermission())
            ) {
                return true
            }
            XXPermissions.isGrantedPermissions(context, storagePermissions())
        } catch (e: Throwable) {
            true
        }
    }

    @JvmStatic
    fun requestStorage(activity: Activity, callback: OnPermissionCallback) {
        hostAskAt = SystemClock.elapsedRealtime()
        if (storagePermissionUnsupported(activity)) {
            callback.onPermissionResult(emptyList(), emptyList())
            return
        }
        try {
            XXPermissions.with(activity).permissions(storagePermissions()).request(callback)
        } catch (e: Throwable) {
            callback.onPermissionResult(emptyList(), emptyList())
        }
    }

    @JvmStatic
    fun requestNotificationIfNeeded(activity: Activity?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (activity == null) return
        if (notificationAsked) return
        if (XXPermissions.isGrantedPermission(activity, PermissionLists.getPostNotificationsPermission())) return
        notificationAsked = true
        XXPermissions.with(activity)
            .permission(PermissionLists.getPostNotificationsPermission())
            .request { permissions, allGranted ->
            }
    }

    private const val SDK_ANDROID_17 = 37

    @Volatile
    private var localNetworkAutoAsked: Boolean = false

    @JvmStatic
    fun isLocalNetworkGranted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < SDK_ANDROID_17) return true
        return XXPermissions.isGrantedPermission(context, PermissionLists.getAccessLocalNetworkPermission())
    }

    @JvmStatic
    fun requestLocalNetwork(activity: Activity?, callback: OnPermissionCallback) {
        if (activity == null) return
        if (isLocalNetworkGranted(activity)) return
        XXPermissions.with(activity)
            .permission(PermissionLists.getAccessLocalNetworkPermission())
            .request(callback)
    }

    @JvmStatic
    fun requestLocalNetworkAuto(activity: Activity?, callback: OnPermissionCallback) {
        if (activity == null) return
        if (isLocalNetworkGranted(activity)) return
        if (localNetworkAutoAsked) return
        localNetworkAutoAsked = true
        requestLocalNetwork(activity, callback)
    }
}
