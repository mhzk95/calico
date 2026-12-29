package com.mhzk.calico

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import io.flutter.plugin.common.MethodChannel

/** One foreground request, owned by the visible location editor. */
internal class PaymentLocationRequest(private val activity: FragmentActivity) : LocationListener {
    private val manager by lazy { activity.getSystemService(LocationManager::class.java) }
    private val handler = Handler(Looper.getMainLooper())
    private var reply: MethodChannel.Result? = null
    private var awaitingPermission = false
    private var listening = false
    private var best: Location? = null
    private val timeout = Runnable { finish(best) }
    private val permissions = registerPermissions()

    private fun registerPermissions() =
        activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            awaitingPermission = false
            if (!granted(Manifest.permission.ACCESS_COARSE_LOCATION)) finish(null, "denied")
            else resume()
        }

    private fun granted(permission: String) =
        activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    fun request(result: MethodChannel.Result) {
        if (reply != null || awaitingPermission) {
            result.error("busy", null, null)
            return
        }
        if (!locationEnabled()) {
            result.error("location_off", null, null)
            return
        }
        reply = result
        if (granted(Manifest.permission.ACCESS_COARSE_LOCATION)) resume()
        else {
            awaitingPermission = true
            permissions.launch(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION))
        }
    }

    private fun locationEnabled(): Boolean = if (Build.VERSION.SDK_INT >= 28) {
        manager.isLocationEnabled
    } else {
        manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
            manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
    }

    @SuppressLint("MissingPermission")
    fun resume() {
        if (reply == null || awaitingPermission || listening ||
            !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
        if (!locationEnabled()) {
            finish(null, "location_off")
            return
        }
        val providers = mutableListOf(LocationManager.NETWORK_PROVIDER)
        if (Build.VERSION.SDK_INT >= 31) providers.add(LocationManager.FUSED_PROVIDER)
        if (granted(Manifest.permission.ACCESS_FINE_LOCATION)) providers.add(LocationManager.GPS_PROVIDER)
        for (provider in providers) {
            try {
                if (!manager.isProviderEnabled(provider)) continue
                manager.requestLocationUpdates(provider, 0L, 0f, this, Looper.getMainLooper())
                listening = true
                manager.getLastKnownLocation(provider)?.let(::consider)
            } catch (_: SecurityException) {
                // Permission or provider availability can change during a request.
            } catch (_: IllegalArgumentException) {
                // Some devices have only one of the two providers.
            }
        }
        if (!listening || (best?.accuracy ?: Float.MAX_VALUE) <= 75f) finish(best)
        else handler.postDelayed(timeout, 10000)
    }

    private fun consider(location: Location) {
        val age = SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
        if (age !in 0L..30_000_000_000L || !location.hasAccuracy() ||
            !location.accuracy.isFinite() || location.accuracy < 0) return
        if (best == null || location.accuracy < best!!.accuracy) best = location
    }

    override fun onLocationChanged(location: Location) {
        if (!listening) return
        consider(location)
        if ((best?.accuracy ?: Float.MAX_VALUE) <= 75f) finish(best)
    }

    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {
        if (listening && !locationEnabled()) finish(null, "location_off")
    }

    fun pause() { if (listening) cancel() }
    fun cancel() = finish(null)

    private fun finish(location: Location?, error: String = "unavailable") {
        handler.removeCallbacks(timeout)
        if (listening) manager.removeUpdates(this)
        listening = false
        best = null
        val result = reply ?: return
        reply = null
        if (location == null) result.error(error, null, null)
        else result.success(mapOf("latitude" to location.latitude, "longitude" to location.longitude,
            "accuracy" to location.accuracy.toDouble(), "time" to location.time, "source" to "device"))
    }
}
