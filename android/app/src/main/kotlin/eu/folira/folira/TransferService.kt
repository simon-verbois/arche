package eu.folira.folira

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder

class TransferService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val channelId = "folira_transfer_service"
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(
                channelId, "Folira · Background transfers", NotificationManager.IMPORTANCE_LOW
            ))
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = builder.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Folira").setContentText(intent?.getStringExtra("label"))
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setProgress(0, 0, true).build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(61, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(61, notification)
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf(startId)
    }
}

internal fun notifyTransfer(context: android.content.Context, id: Int, name: String, status: String, progress: Int?) {
    val manager = context.getSystemService(NotificationManager::class.java)
    if (status.isEmpty()) { manager.cancel(id); return }
    val channelId = "folira_transfers"
    val builder = if (Build.VERSION.SDK_INT >= 26) {
        manager.createNotificationChannel(NotificationChannel(channelId, "Folira · Transfers", NotificationManager.IMPORTANCE_LOW))
        Notification.Builder(context, channelId)
    } else {
        @Suppress("DEPRECATION")
        Notification.Builder(context)
    }
    builder.setSmallIcon(android.R.drawable.stat_sys_download)
        .setContentTitle(name).setContentText(status).setOnlyAlertOnce(true).setLocalOnly(true)
        .setVisibility(Notification.VISIBILITY_SECRET)
    if (progress != null) builder.setProgress(100, progress.coerceIn(0, 100), progress < 0)
    if (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
        manager.notify(id, builder.build())
    }
}
