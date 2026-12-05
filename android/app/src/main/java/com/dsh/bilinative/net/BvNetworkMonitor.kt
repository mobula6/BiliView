package com.dsh.bilinative.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.concurrent.CopyOnWriteArraySet

/**
 * Lightweight ConnectivityManager monitor supporting API 21-36.
 */
object BvNetworkMonitor {
    fun interface Listener {
        fun onNetworkStateChanged(online: Boolean)
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArraySet<Listener>()
    private var cm: ConnectivityManager? = null
    private var callback: ConnectivityManager.NetworkCallback? = null

    @Volatile
    var isOnline: Boolean = true
        private set

    fun init(context: Context) {
        if (cm != null) return
        val manager = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        cm = manager
        isOnline = queryCurrentlyOnline(manager)

        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                updateState(true)
            }

            override fun onLost(network: Network) {
                updateState(queryCurrentlyOnline(manager))
            }

            override fun onUnavailable() {
                updateState(false)
            }
        }
        callback = cb
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                manager.registerDefaultNetworkCallback(cb)
            } else {
                manager.registerNetworkCallback(NetworkRequest.Builder().build(), cb)
            }
        } catch (_: Throwable) {
        }
    }

    fun addListener(listener: Listener) {
        listeners.add(listener)
    }

    fun removeListener(listener: Listener) {
        listeners.remove(listener)
    }

    private fun updateState(online: Boolean) {
        if (isOnline == online) return
        isOnline = online
        mainHandler.post {
            for (l in listeners) l.onNetworkStateChanged(online)
        }
    }

    @Suppress("DEPRECATION")
    private fun queryCurrentlyOnline(manager: ConnectivityManager): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val net = manager.activeNetwork ?: return false
                val caps = manager.getNetworkCapabilities(net) ?: return false
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            } else {
                manager.activeNetworkInfo?.isConnected == true
            }
        } catch (_: Throwable) {
            true
        }
    }
}
