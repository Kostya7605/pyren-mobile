package com.pyrenmobile.pyren_mobile

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Bluetooth Classic (SPP / RFCOMM) link for ELM327 adapters such as Vgate iCar2.
 * Android only: iOS does not allow SPP for non-MFi accessories.
 *
 * MethodChannel "pyren/spp": bonded() -> [{name, address}], connect(address), write(bytes), close()
 * EventChannel  "pyren/spp/data": byte arrays received from the adapter; error on disconnect.
 */
class MainActivity : FlutterActivity() {
    private val sppUuid: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var socket: BluetoothSocket? = null
    private var sink: EventChannel.EventSink? = null
    private var reader: Thread? = null

    private fun adapter(): BluetoothAdapter? =
        (getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?)?.adapter

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, "pyren/spp/data").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { sink = events }
            override fun onCancel(arguments: Any?) { sink = null }
        })

        MethodChannel(messenger, "pyren/spp").setMethodCallHandler { call, result ->
            when (call.method) {
                "bonded" -> bonded(result)
                "connect" -> connect(call.argument<String>("address") ?: "", result)
                "write" -> write(call.argument<ByteArray>("data") ?: ByteArray(0), result)
                "close" -> { close(); result.success(true) }
                else -> result.notImplemented()
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun bonded(result: MethodChannel.Result) {
        try {
            val list = adapter()?.bondedDevices?.map {
                mapOf("name" to (it.name ?: it.address), "address" to it.address)
            } ?: emptyList()
            result.success(list)
        } catch (e: SecurityException) {
            result.error("permission", e.message, null)
        }
    }

    @SuppressLint("MissingPermission")
    private fun connect(address: String, result: MethodChannel.Result) {
        io.execute {
            close()
            try {
                val ad = adapter() ?: throw IOException("Bluetooth is not available")
                ad.cancelDiscovery()
                val dev = ad.getRemoteDevice(address)
                var s: BluetoothSocket = dev.createRfcommSocketToServiceRecord(sppUuid)
                try {
                    s.connect()
                } catch (e: IOException) {
                    // Many cheap ELM327 clones only accept an insecure socket
                    try { s.close() } catch (_: IOException) {}
                    s = dev.createInsecureRfcommSocketToServiceRecord(sppUuid)
                    s.connect()
                }
                socket = s
                startReader(s)
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { result.error("connect", e.message, null) }
            }
        }
    }

    private fun startReader(s: BluetoothSocket) {
        reader = Thread {
            val buf = ByteArray(1024)
            try {
                val input = s.inputStream
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    if (n > 0) {
                        val chunk = buf.copyOf(n)
                        main.post { sink?.success(chunk) }
                    }
                }
            } catch (_: IOException) {
            }
            main.post { sink?.error("disconnected", "Adapter disconnected", null) }
        }.also { it.isDaemon = true; it.start() }
    }

    private fun write(data: ByteArray, result: MethodChannel.Result) {
        io.execute {
            try {
                val s = socket ?: throw IOException("Not connected")
                s.outputStream.write(data)
                s.outputStream.flush()
                main.post { result.success(true) }
            } catch (e: Exception) {
                main.post { result.error("write", e.message, null) }
            }
        }
    }

    private fun close() {
        try { socket?.close() } catch (_: IOException) {}
        socket = null
    }

    override fun onDestroy() {
        close()
        super.onDestroy()
    }
}
