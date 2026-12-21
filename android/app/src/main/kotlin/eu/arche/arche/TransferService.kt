package eu.arche.arche

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

class TransferService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = syncNotification(
            this,
            intent?.getStringExtra("label"),
            intent?.getStringExtra("title"),
            intent?.getIntExtra("progress", -1) ?: -1,
            intent?.getBooleanExtra("update", false) ?: false,
        )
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
