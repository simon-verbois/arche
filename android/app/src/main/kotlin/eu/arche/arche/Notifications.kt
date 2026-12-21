package eu.arche.arche

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

internal const val DOWNLOADS_CHANNEL = "arche_downloads"
internal const val TRANSFERS_CHANNEL = "arche_transfers"
internal const val SYNC_CHANNEL = "arche_transfer_service"
internal const val UPDATES_CHANNEL = "arche_updates"

internal fun configureNotifications(context: Context) {
    if (Build.VERSION.SDK_INT < 26) return
    val manager = context.getSystemService(NotificationManager::class.java)
    manager.createNotificationChannel(NotificationChannel(
        DOWNLOADS_CHANNEL, context.getString(R.string.notification_downloads), NotificationManager.IMPORTANCE_DEFAULT
    ))
    manager.createNotificationChannel(NotificationChannel(
        UPDATES_CHANNEL, context.getString(R.string.notification_updates), NotificationManager.IMPORTANCE_DEFAULT
    ))
    manager.createNotificationChannel(NotificationChannel(
        TRANSFERS_CHANNEL, context.getString(R.string.notification_transfers), NotificationManager.IMPORTANCE_LOW
    ))
    manager.createNotificationChannel(NotificationChannel(
        SYNC_CHANNEL, context.getString(R.string.notification_sync), NotificationManager.IMPORTANCE_LOW
    ))
}

private fun notificationBuilder(context: Context, channel: String): Notification.Builder {
    configureNotifications(context)
    return if (Build.VERSION.SDK_INT >= 26) {
        Notification.Builder(context, channel)
    } else {
        @Suppress("DEPRECATION")
        Notification.Builder(context)
    }
}

internal const val EXTRA_OPEN_UPDATE = "eu.arche.arche.OPEN_UPDATE"

/** Opens Arche; with [update] it also asks for the update screen, so one tap installs the downloaded release. */
private fun openApp(context: Context, update: Boolean = false): PendingIntent = PendingIntent.getActivity(
    context, if (update) 1 else 0,
    Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP).apply {
        if (update) putExtra(EXTRA_OPEN_UPDATE, true)
    },
    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
)

/**
 * The notification the foreground service has to show. While an update downloads it is the
 * only one: it carries the release name and the progress ([progress] is a percentage, or
 * negative while unknown), so the download is not announced twice.
 */
internal fun syncNotification(context: Context, label: String?, title: String? = null, progress: Int = -1, update: Boolean = false): Notification =
    notificationBuilder(context, SYNC_CHANNEL)
        .setSmallIcon(android.R.drawable.stat_sys_download)
        .setContentTitle(title ?: context.getString(R.string.app_name))
        .setContentText(label)
        .setContentIntent(openApp(context, update))
        .setOngoing(true)
        .setOnlyAlertOnce(true)
        .setVisibility(Notification.VISIBILITY_SECRET)
        .setProgress(100, progress.coerceIn(0, 100), progress < 0)
        .build()

private fun transferIcon(inProgress: Boolean, completed: Boolean): Int = when {
    inProgress -> android.R.drawable.stat_sys_download
    completed -> R.drawable.ic_transfer_done
    else -> android.R.drawable.stat_sys_warning
}

internal fun notifyTransfer(context: Context, id: Int, name: String, status: String, progress: Int?, completed: Boolean = false) {
    val manager = context.getSystemService(NotificationManager::class.java)
    if (status.isEmpty()) {
        manager.cancel(id)
        return
    }
    val builder = notificationBuilder(context, TRANSFERS_CHANNEL)
        .setSmallIcon(transferIcon(progress != null, completed))
        .setContentTitle(name)
        .setContentText(status)
        .setContentIntent(openApp(context))
        .setOnlyAlertOnce(true)
        .setLocalOnly(true)
        .setVisibility(Notification.VISIBILITY_SECRET)
    if (progress != null) builder.setProgress(100, progress.coerceIn(0, 100), progress < 0)
    if (Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
        manager.notify(id, builder.build())
    }
}

internal fun notifyDownload(context: Context, id: Int, name: String, status: String, progress: Int?, terminal: Boolean, channel: String = DOWNLOADS_CHANNEL) {
    if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
    val builder = notificationBuilder(context, channel)
        .setSmallIcon(transferIcon(!terminal, terminal && progress == 100))
        .setContentTitle(name)
        .setContentText(status)
        .setContentIntent(openApp(context, channel == UPDATES_CHANNEL))
        .setOnlyAlertOnce(true)
        .setLocalOnly(true)
        .setVisibility(Notification.VISIBILITY_SECRET)
        .setOngoing(!terminal)
        .setAutoCancel(terminal)
    if (!terminal && progress != null) builder.setProgress(100, progress.coerceIn(0, 100), progress < 0)
    context.getSystemService(NotificationManager::class.java).notify(id, builder.build())
}

internal fun cancelNotification(context: Context, id: Int) {
    context.getSystemService(NotificationManager::class.java).cancel(id)
}
