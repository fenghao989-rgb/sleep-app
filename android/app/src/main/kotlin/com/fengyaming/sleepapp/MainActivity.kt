package com.fengyaming.huanzaima

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.telephony.SmsManager
import android.telephony.TelephonyManager
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build

class MainActivity : FlutterActivity() {
	private val CHANNEL = "com.fengyaming.huanzaima/telephony"

	override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
		super.configureFlutterEngine(flutterEngine)

		// Ensure notification channel exists for foreground service
		if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
			val channelId = "safe5_guard_channel"
			val name = "Safe5 守护"
			val importance = NotificationManager.IMPORTANCE_LOW
			val channel = NotificationChannel(channelId, name, importance)
			val nm = getSystemService(NotificationManager::class.java)
			nm?.createNotificationChannel(channel)
		}
		MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
			when (call.method) {
				"call" -> {
					val phone: String? = call.argument("phone")
					if (phone == null) {
						result.error("NO_PHONE", "No phone provided", null)
						return@setMethodCallHandler
					}
					if (ContextCompat.checkSelfPermission(this, Manifest.permission.CALL_PHONE) != PackageManager.PERMISSION_GRANTED) {
						ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CALL_PHONE), 1001)
						result.error("NO_PERMISSION", "CALL_PHONE permission not granted", null)
						return@setMethodCallHandler
					}
					val intent = Intent(Intent.ACTION_CALL)
					intent.data = Uri.parse("tel:$phone")
					startActivity(intent)
					result.success(true)
				}

				"sendSms" -> {
					val phone: String? = call.argument("phone")
					val message: String? = call.argument("message")
					if (phone == null || message == null) {
						result.error("NO_ARGS", "phone or message missing", null)
						return@setMethodCallHandler
					}
					if (ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
						ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.SEND_SMS), 1002)
						result.error("NO_PERMISSION", "SEND_SMS permission not granted", null)
						return@setMethodCallHandler
					}
					try {
						val sms = SmsManager.getDefault()
						sms.sendTextMessage(phone, null, message, null, null)
						result.success(true)
					} catch (e: Exception) {
						Log.e("MainActivity", "sendSms error", e)
						result.error("SEND_ERROR", e.message, null)
					}
				}

				"getSimCountryIso" -> {
					try {
						val tm = getSystemService(TELEPHONY_SERVICE) as TelephonyManager?
						val iso = tm?.simCountryIso
						result.success(iso?.lowercase())
					} catch (e: Exception) {
						result.error("SIM_ISO_ERROR", e.message, null)
					}
				}

				"getNetworkCountryIso" -> {
					try {
						val tm = getSystemService(TELEPHONY_SERVICE) as TelephonyManager?
						val iso = tm?.networkCountryIso
						result.success(iso?.lowercase())
					} catch (e: Exception) {
						result.error("NETWORK_ISO_ERROR", e.message, null)
					}
				}
				else -> result.notImplemented()
			}

			// 注册一个广播接收器，用于通过 adb 广播触发 Dart 端的调试方法
			val debugChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.fengyaming.huanzaima/debug")
			val filter = android.content.IntentFilter("com.fengyaming.huanzaima.TRIGGER_EMERGENCY")
			val receiver = object : android.content.BroadcastReceiver() {
				override fun onReceive(context: android.content.Context?, intent: android.content.Intent?) {
					try {
						debugChannel.invokeMethod("triggerEmergency", null)
					} catch (e: Exception) {
						// ignore
					}
				}
			}
			// 为兼容 Android 13+，在动态注册 Receiver 时指定非导出标志
			try {
				registerReceiver(receiver, filter, android.content.Context.RECEIVER_NOT_EXPORTED)
			} catch (ex: NoSuchMethodError) {
				// 若编译/运行环境不支持带 flags 的重载，回退到不带 flags 的注册
				registerReceiver(receiver, filter)
			}
		}
	}
}
