package cloud.kitasaitamablues.cycle_scope

import android.Manifest
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager
import android.os.BatteryManager
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val TAG = "CycleScopeGatt"
    private val CHANNEL = "cloud.kitasaitamablues.cycle_scope/ble_gatt"

    private var bluetoothManager: BluetoothManager? = null
    private var bluetoothAdapter: BluetoothAdapter? = null
    private var bluetoothLeAdvertiser: BluetoothLeAdvertiser? = null
    private var gattServer: BluetoothGattServer? = null
    private var methodChannel: MethodChannel? = null

    private val connectedDevices = mutableSetOf<BluetoothDevice>()
    private val pendingServices = mutableListOf<BluetoothGattService>()

    // Standard Bluetooth SIG UUIDs
    private val CSC_SERVICE_UUID = UUID.fromString("00001816-0000-1000-8000-00805f9b34fb")
    private val CSC_MEASUREMENT_UUID = UUID.fromString("00002a5b-0000-1000-8000-00805f9b34fb")
    private val CSC_FEATURE_UUID = UUID.fromString("00002a5c-0000-1000-8000-00805f9b34fb")
    private val CSC_LOCATION_UUID = UUID.fromString("00002a5d-0000-1000-8000-00805f9b34fb")
    private val SC_CONTROL_POINT_UUID = UUID.fromString("00002a55-0000-1000-8000-00805f9b34fb")
    private val CCCD_UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    // Battery Service (0x180F)
    private val BATTERY_SERVICE_UUID = UUID.fromString("0000180f-0000-1000-8000-00805f9b34fb")
    private val BATTERY_LEVEL_UUID = UUID.fromString("00002a19-0000-1000-8000-00805f9b34fb")

    // Device Information Service (0x180A)
    private val DEVICE_INFO_SERVICE_UUID = UUID.fromString("0000180a-0000-1000-8000-00805f9b34fb")
    private val MANUFACTURER_NAME_UUID = UUID.fromString("00002a29-0000-1000-8000-00805f9b34fb")
    private val MODEL_NUMBER_UUID = UUID.fromString("00002a24-0000-1000-8000-00805f9b34fb")
    private val FIRMWARE_REVISION_UUID = UUID.fromString("00002a26-0000-1000-8000-00805f9b34fb")
    private val SOFTWARE_REVISION_UUID = UUID.fromString("00002a28-0000-1000-8000-00805f9b34fb")

    private var measurementCharacteristic: BluetoothGattCharacteristic? = null

    private fun ByteArray.toHexString(): String {
        return joinToString("-") { "%02X".format(it) }
    }

    private fun sendNativeLog(message: String) {
        Log.d(TAG, message)
        runOnUiThread {
            methodChannel?.invokeMethod("onNativeLog", message)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startGattServer" -> {
                    val deviceName = call.argument<String>("deviceName") ?: "CSC Speed"
                    val success = startGattServer(deviceName)
                    result.success(success)
                }
                "stopGattServer" -> {
                    stopGattServer()
                    result.success(true)
                }
                "updateMeasurement" -> {
                    val payload = call.argument<ByteArray>("payload")
                    if (payload != null) {
                        notifyMeasurement(payload)
                        result.success(true)
                    } else {
                        result.error("INVALID_ARG", "Payload is null", null)
                    }
                }
                "getConnectedDeviceCount" -> {
                    result.success(connectedDevices.size)
                }
                "getPhoneBatteryLevel" -> {
                    result.success(getPhoneBatteryLevel())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun getPhoneBatteryLevel(): Int {
        return try {
            val batteryManager = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).coerceIn(0, 100)
        } catch (e: Exception) {
            100
        }
    }

    private fun hasBlePermissions(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val adv = ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_ADVERTISE)
            val conn = ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT)
            return adv == PackageManager.PERMISSION_GRANTED && conn == PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun addNextService() {
        if (pendingServices.isNotEmpty()) {
            val service = pendingServices.removeAt(0)
            sendNativeLog("Adding GATT Service: ${service.uuid}")
            val result = gattServer?.addService(service)
            sendNativeLog("addService call returned: $result for ${service.uuid}")
        } else {
            sendNativeLog("All GATT Services successfully registered!")
        }
    }

    private fun startGattServer(deviceName: String): Boolean {
        if (!hasBlePermissions()) {
            sendNativeLog("Error: Missing Android BLE Permissions")
            return false
        }

        bluetoothManager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        bluetoothAdapter = bluetoothManager?.adapter ?: return false

        if (!bluetoothAdapter!!.isEnabled) {
            sendNativeLog("Error: Bluetooth Adapter is disabled")
            return false
        }

        bluetoothLeAdvertiser = bluetoothAdapter?.bluetoothLeAdvertiser
        if (bluetoothLeAdvertiser == null) {
            sendNativeLog("Error: Device hardware does not support BLE Advertiser")
            return false
        }

        try {
            // 1. Open GATT Server
            gattServer = bluetoothManager?.openGattServer(this, gattServerCallback)
            if (gattServer == null) {
                sendNativeLog("Error: openGattServer returned null")
                return false
            }
            sendNativeLog("GATT Server opened successfully")

            pendingServices.clear()

            // 2. CSC Primary Service (0x1816)
            val cscService = BluetoothGattService(CSC_SERVICE_UUID, BluetoothGattService.SERVICE_TYPE_PRIMARY)

            // CSC Measurement Characteristic (0x2A5B) - NOTIFY property
            measurementCharacteristic = BluetoothGattCharacteristic(
                CSC_MEASUREMENT_UUID,
                BluetoothGattCharacteristic.PROPERTY_NOTIFY,
                BluetoothGattCharacteristic.PERMISSION_READ
            )
            val cscCccd = BluetoothGattDescriptor(
                CCCD_UUID,
                BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
            )
            measurementCharacteristic?.addDescriptor(cscCccd)
            cscService.addCharacteristic(measurementCharacteristic)

            // CSC Feature Characteristic (0x2A5C) - READ property (Value: 0x0003 = Wheel + Crank Rev Supported)
            val featureChar = BluetoothGattCharacteristic(
                CSC_FEATURE_UUID,
                BluetoothGattCharacteristic.PROPERTY_READ,
                BluetoothGattCharacteristic.PERMISSION_READ
            )
            featureChar.value = byteArrayOf(0x03, 0x00)
            cscService.addCharacteristic(featureChar)

            // Sensor Location Characteristic (0x2A5D) - READ property (Value: 0x0C = Rear Hub)
            val locationChar = BluetoothGattCharacteristic(
                CSC_LOCATION_UUID,
                BluetoothGattCharacteristic.PROPERTY_READ,
                BluetoothGattCharacteristic.PERMISSION_READ
            )
            locationChar.value = byteArrayOf(0x0C)
            cscService.addCharacteristic(locationChar)

            // SC Control Point Characteristic (0x2A55) - WRITE and INDICATE property
            val scControlPointChar = BluetoothGattCharacteristic(
                SC_CONTROL_POINT_UUID,
                BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_INDICATE,
                BluetoothGattCharacteristic.PERMISSION_WRITE
            )
            val scControlCccd = BluetoothGattDescriptor(
                CCCD_UUID,
                BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
            )
            scControlPointChar.addDescriptor(scControlCccd)
            cscService.addCharacteristic(scControlPointChar)

            pendingServices.add(cscService)

            // 3. Battery Service (0x180F)
            val batteryService = BluetoothGattService(BATTERY_SERVICE_UUID, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            val batteryLevelChar = BluetoothGattCharacteristic(
                BATTERY_LEVEL_UUID,
                BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
                BluetoothGattCharacteristic.PERMISSION_READ
            )
            batteryLevelChar.value = byteArrayOf(getPhoneBatteryLevel().toByte())
            val batteryCccd = BluetoothGattDescriptor(
                CCCD_UUID,
                BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE
            )
            batteryLevelChar.addDescriptor(batteryCccd)
            batteryService.addCharacteristic(batteryLevelChar)

            pendingServices.add(batteryService)

            // 4. Device Information Service (0x180A)
            val devInfoService = BluetoothGattService(DEVICE_INFO_SERVICE_UUID, BluetoothGattService.SERVICE_TYPE_PRIMARY)

            val mfgChar = BluetoothGattCharacteristic(MANUFACTURER_NAME_UUID, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
            mfgChar.value = "CycleScope Tech".toByteArray(Charsets.UTF_8)
            devInfoService.addCharacteristic(mfgChar)

            val modelChar = BluetoothGattCharacteristic(MODEL_NUMBER_UUID, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
            modelChar.value = "CycleScope Speed S1".toByteArray(Charsets.UTF_8)
            devInfoService.addCharacteristic(modelChar)

            val fwChar = BluetoothGattCharacteristic(FIRMWARE_REVISION_UUID, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
            fwChar.value = "v1.0.0".toByteArray(Charsets.UTF_8)
            devInfoService.addCharacteristic(fwChar)

            val swChar = BluetoothGattCharacteristic(SOFTWARE_REVISION_UUID, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
            swChar.value = "v1.0.0".toByteArray(Charsets.UTF_8)
            devInfoService.addCharacteristic(swChar)

            pendingServices.add(devInfoService)

            // Queue sequential addition of services
            addNextService()

            // 5. Set Bluetooth Adapter Name
            try {
                bluetoothAdapter?.name = deviceName
            } catch (e: Exception) {
                // Ignore if platform restricts name change
            }

            // 6. Start BLE Advertising with Scan Response
            val settings = AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                .setConnectable(true)
                .setTimeout(0)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
                .build()

            val data = AdvertiseData.Builder()
                .setIncludeDeviceName(true)
                .addServiceUuid(ParcelUuid(CSC_SERVICE_UUID))
                .addServiceData(ParcelUuid(CSC_SERVICE_UUID), byteArrayOf(0x03, 0x00))
                .build()

            val scanResponse = AdvertiseData.Builder()
                .setIncludeTxPowerLevel(true)
                .setIncludeDeviceName(true)
                .build()

            bluetoothLeAdvertiser?.startAdvertising(settings, data, scanResponse, advertiseCallback)
            return true
        } catch (e: Exception) {
            sendNativeLog("Error starting GATT server: ${e.message}")
            e.printStackTrace()
            return false
        }
    }

    private fun stopGattServer() {
        try {
            if (hasBlePermissions()) {
                bluetoothLeAdvertiser?.stopAdvertising(advertiseCallback)
                gattServer?.close()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        } finally {
            gattServer = null
            pendingServices.clear()
            connectedDevices.clear()
            sendNativeLog("GATT Server stopped")
        }
    }

    private fun notifyMeasurement(payload: ByteArray) {
        val char = measurementCharacteristic ?: return
        if (connectedDevices.isEmpty()) return
        char.value = payload

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                for (device in connectedDevices) {
                    gattServer?.notifyCharacteristicChanged(device, char, false, payload)
                }
            } else {
                for (device in connectedDevices) {
                    gattServer?.notifyCharacteristicChanged(device, char, false)
                }
            }
        } catch (e: Exception) {
            sendNativeLog("Error sending GATT notification: ${e.message}")
        }
    }

    private val gattServerCallback = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            super.onServiceAdded(status, service)
            sendNativeLog("onServiceAdded status=$status serviceUuid=${service.uuid}")
            if (status != BluetoothGatt.GATT_SUCCESS) {
                sendNativeLog("ERROR: Failed to add service ${service.uuid}, status=$status")
            }
            addNextService()
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            super.onConnectionStateChange(device, status, newState)
            val address = device.address
            val name = device.name ?: "Smartwatch"
            sendNativeLog("onConnectionStateChange device=$name [$address] status=$status newState=$newState")

            if (newState == BluetoothProfile.STATE_CONNECTED) {
                connectedDevices.add(device)
                sendNativeLog("GATT Watch Connected: $name [$address]")
                runOnUiThread {
                    methodChannel?.invokeMethod("onDeviceConnected", mapOf("name" to name, "address" to address))
                }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                connectedDevices.remove(device)
                sendNativeLog("GATT Watch Disconnected: [$address]")
                runOnUiThread {
                    methodChannel?.invokeMethod("onDeviceDisconnected", mapOf("address" to address))
                }
            }
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            characteristic: BluetoothGattCharacteristic
        ) {
            super.onCharacteristicReadRequest(device, requestId, offset, characteristic)
            if (!hasBlePermissions()) return

            sendNativeLog("onCharacteristicReadRequest device=${device.address} uuid=${characteristic.uuid} offset=$offset")

            val responseValue = when (characteristic.uuid) {
                CSC_FEATURE_UUID -> byteArrayOf(0x01, 0x00)
                CSC_LOCATION_UUID -> byteArrayOf(0x0C) // Rear Hub
                BATTERY_LEVEL_UUID -> byteArrayOf(getPhoneBatteryLevel().toByte())
                MANUFACTURER_NAME_UUID -> "CycleScope Tech".toByteArray(Charsets.UTF_8)
                MODEL_NUMBER_UUID -> "CycleScope Speed S1".toByteArray(Charsets.UTF_8)
                FIRMWARE_REVISION_UUID -> "v1.0.0".toByteArray(Charsets.UTF_8)
                SOFTWARE_REVISION_UUID -> "v1.0.0".toByteArray(Charsets.UTF_8)
                else -> characteristic.value
            }

            val slicedValue = if (responseValue != null && offset < responseValue.size) {
                responseValue.copyOfRange(offset, responseValue.size)
            } else {
                byteArrayOf()
            }

            val resStatus = gattServer?.sendResponse(
                device,
                requestId,
                BluetoothGatt.GATT_SUCCESS,
                offset,
                slicedValue
            )
            sendNativeLog("sendResponse for Read UUID=${characteristic.uuid} result=$resStatus data=${slicedValue.toHexString()}")
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray
        ) {
            super.onCharacteristicWriteRequest(device, requestId, characteristic, preparedWrite, responseNeeded, offset, value)
            if (!hasBlePermissions()) return

            sendNativeLog("onCharacteristicWriteRequest device=${device.address} uuid=${characteristic.uuid} value=${value.toHexString()}")
            characteristic.value = value
            if (responseNeeded) {
                val resStatus = gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
                sendNativeLog("sendResponse for Write UUID=${characteristic.uuid} result=$resStatus")
            }

            if (characteristic.uuid == SC_CONTROL_POINT_UUID && value.isNotEmpty()) {
                val opCode = value[0]
                sendNativeLog("SC Control Point Request: OpCode $opCode")
                
                // 0x20 = Response Code, opCode = Requested OpCode, 0x01 = Success
                val responsePayload = byteArrayOf(0x20.toByte(), opCode, 0x01.toByte())
                characteristic.value = responsePayload
                try {
                    val notifyRes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        gattServer?.notifyCharacteristicChanged(device, characteristic, true, responsePayload)
                    } else {
                        gattServer?.notifyCharacteristicChanged(device, characteristic, true)
                    }
                    sendNativeLog("Sent SC Control Point Indication (Success) result=$notifyRes")
                } catch (e: Exception) {
                    sendNativeLog("Error sending SC Control Point Indication: ${e.message}")
                }
            }
        }

        override fun onDescriptorReadRequest(
            device: BluetoothDevice,
            requestId: Int,
            offset: Int,
            descriptor: BluetoothGattDescriptor
        ) {
            super.onDescriptorReadRequest(device, requestId, offset, descriptor)
            if (!hasBlePermissions()) return

            sendNativeLog("onDescriptorReadRequest device=${device.address} descUuid=${descriptor.uuid} charUuid=${descriptor.characteristic?.uuid} offset=$offset")
            val valToReturn = descriptor.value ?: byteArrayOf(0x00, 0x00)
            val slicedValue = if (offset < valToReturn.size) {
                valToReturn.copyOfRange(offset, valToReturn.size)
            } else {
                byteArrayOf()
            }

            val resStatus = gattServer?.sendResponse(
                device,
                requestId,
                BluetoothGatt.GATT_SUCCESS,
                offset,
                slicedValue
            )
            sendNativeLog("sendResponse for Desc Read UUID=${descriptor.uuid} result=$resStatus")
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice,
            requestId: Int,
            descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean,
            responseNeeded: Boolean,
            offset: Int,
            value: ByteArray
        ) {
            super.onDescriptorWriteRequest(device, requestId, descriptor, preparedWrite, responseNeeded, offset, value)
            if (!hasBlePermissions()) return

            sendNativeLog("onDescriptorWriteRequest device=${device.address} descUuid=${descriptor.uuid} charUuid=${descriptor.characteristic?.uuid} value=${value.toHexString()}")
            descriptor.value = value
            if (responseNeeded) {
                val resStatus = gattServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value)
                sendNativeLog("sendResponse for Desc Write UUID=${descriptor.uuid} result=$resStatus")
            }

            if (descriptor.uuid == CCCD_UUID) {
                connectedDevices.add(device)
                sendNativeLog("Watch Subscribed to Notifications/Indications on char: ${descriptor.characteristic?.uuid} device: ${device.address}")
                runOnUiThread {
                    methodChannel?.invokeMethod("onSubscribed", mapOf("address" to device.address))
                }
            }
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) {
            super.onNotificationSent(device, status)
            sendNativeLog("onNotificationSent device=${device.address} status=$status")
        }

        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) {
            super.onMtuChanged(device, mtu)
            sendNativeLog("onMtuChanged device=${device.address} mtu=$mtu")
        }

        override fun onExecuteWrite(device: BluetoothDevice, requestId: Int, execute: Boolean) {
            super.onExecuteWrite(device, requestId, execute)
            sendNativeLog("onExecuteWrite device=${device.address} execute=$execute")
        }

        override fun onPhyUpdate(device: BluetoothDevice, txPhy: Int, rxPhy: Int, status: Int) {
            super.onPhyUpdate(device, txPhy, rxPhy, status)
            sendNativeLog("onPhyUpdate device=${device.address} txPhy=$txPhy rxPhy=$rxPhy status=$status")
        }
    }

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings?) {
            super.onStartSuccess(settingsInEffect)
            sendNativeLog("BLE Advertising Started Successfully")
            runOnUiThread {
                methodChannel?.invokeMethod("onAdvertiseStarted", true)
            }
        }

        override fun onStartFailure(errorCode: Int) {
            super.onStartFailure(errorCode)
            sendNativeLog("BLE Advertising Start Failed with Error: $errorCode")
            runOnUiThread {
                methodChannel?.invokeMethod("onAdvertiseStarted", false)
            }
        }
    }
}
