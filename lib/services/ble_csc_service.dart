import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ble_peripheral/flutter_ble_peripheral.dart';
import 'csc_data_calculator.dart';
import 'permission_service.dart';

/// Standard Bluetooth SIG Cycling Speed and Cadence Service & Characteristic UUIDs
const String cscServiceUuid = '00001816-0000-1000-8000-00805f9b34fb';
const String cscMeasurementUuid = '00002a5b-0000-1000-8000-00805f9b34fb';
const String cscFeatureUuid = '00002a5c-0000-1000-8000-00805f9b34fb';
const String cscSensorLocationUuid = '00002a5d-0000-1000-8000-00805f9b34fb';

class BleCscService extends ChangeNotifier {
  static const MethodChannel _nativeChannel = MethodChannel('cloud.kitasaitamablues.cycle_scope/ble_gatt');
  final FlutterBlePeripheral _blePeripheral = FlutterBlePeripheral();
  final CscDataCalculator _calculator = CscDataCalculator();

  bool _isAdvertising = false;
  bool get isAdvertising => _isAdvertising;

  bool _isAutoSimulating = true;
  bool get isAutoSimulating => _isAutoSimulating;

  double _currentSpeedKmh = 1.0;
  double get currentSpeedKmh => _currentSpeedKmh;

  double _wheelCircumference = 2.096; // Default 700x25C
  double get wheelCircumference => _wheelCircumference;

  Uint8List _lastPayload = Uint8List(7);
  Uint8List get lastPayload => _lastPayload;

  String _lastPayloadHex = '01-00-00-00-00-00-00';
  String get lastPayloadHex => _lastPayloadHex;

  int get cumulativeRevs => _calculator.cumulativeWheelRevolutions;
  int get lastEventTime => _calculator.lastWheelEventTime;

  Timer? _simulationTimer;
  DateTime? _lastTickTime;

  String _statusMessage = 'Stopped';
  String get statusMessage => _statusMessage;

  int _connectedDeviceCount = 0;
  int get connectedDeviceCount => _connectedDeviceCount;

  final List<String> _logs = [];
  List<String> get logs => List.unmodifiable(_logs);

  BleCscService() {
    _initNativeCallbacks();
    _startSimulationTimer();
  }

  void _initNativeCallbacks() {
    _nativeChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onNativeLog':
          final String logMsg = call.arguments as String;
          _addLog('[Native] $logMsg');
          break;
        case 'onAdvertiseStarted':
          final bool success = call.arguments as bool;
          if (success) {
            _isAdvertising = true;
            _statusMessage = 'Broadcasting GATT Server (0x1816)';
            _addLog('BLE GATT Server active & Advertising started (0x1816)');
          } else {
            _isAdvertising = false;
            _statusMessage = 'Advertising Start Failed';
            _addLog('Error: Failed to start BLE advertising');
          }
          notifyListeners();
          break;
        case 'onDeviceConnected':
          final map = Map<String, dynamic>.from(call.arguments);
          final String name = map['name'] ?? 'Smartwatch';
          _connectedDeviceCount++;
          _statusMessage = 'Connected ($name)';
          _addLog('Handshake Success: Smartwatch connected ($name)');
          notifyListeners();
          break;
        case 'onDeviceDisconnected':
          if (_connectedDeviceCount > 0) _connectedDeviceCount--;
          _statusMessage = _connectedDeviceCount > 0
              ? 'Connected ($_connectedDeviceCount)'
              : 'Broadcasting GATT Server (0x1816)';
          _addLog('Smartwatch disconnected');
          notifyListeners();
          break;
        case 'onSubscribed':
          _addLog('Smartwatch subscribed to speed notifications (0x2A5B)');
          notifyListeners();
          break;
      }
    });
  }

  void _addLog(String msg) {
    final timestamp = DateTime.now().toIso8601String().substring(11, 19);
    _logs.insert(0, '[$timestamp] $msg');
    if (_logs.length > 50) _logs.removeLast();
    notifyListeners();
  }

  /// Sets wheel circumference in meters
  void setWheelCircumference(double circumferenceMeters) {
    _wheelCircumference = circumferenceMeters;
    _calculator.wheelCircumference = circumferenceMeters;
    _addLog('Wheel circumference set to ${(circumferenceMeters * 1000).toInt()} mm');
    notifyListeners();
  }

  /// Toggles auto speed simulation mode
  void toggleAutoSimulation(bool enabled) {
    _isAutoSimulating = enabled;
    if (enabled) {
      _addLog('Auto speed simulation enabled (15 - 35 km/h cycle)');
    } else {
      _addLog('Manual speed control enabled');
    }
    notifyListeners();
  }

  void setAutoSimulation(bool enabled) => toggleAutoSimulation(enabled);

  /// Manually sets speed in km/h
  void setManualSpeed(double speedKmh) {
    _currentSpeedKmh = speedKmh.clamp(0.0, 70.0);
    notifyListeners();
  }

  int _tickCounter = 0;

  /// Start simulation timer loop (ticks every 200ms for high-precision wheel revolution calculation)
  void _startSimulationTimer() {
    _lastTickTime = DateTime.now();
    _simulationTimer?.cancel();
    _simulationTimer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      _tick();
    });
  }

  void _tick() {
    final now = DateTime.now();
    final elapsedSeconds = _lastTickTime != null
        ? now.difference(_lastTickTime!).inMilliseconds / 1000.0
        : 0.2;
    _lastTickTime = now;

    _tickCounter++;
    if (_isAutoSimulating && _tickCounter % 5 == 0) {
      // Step speed from 15 to 35 km/h every 1 second (5 ticks of 200ms)
      _currentSpeedKmh += 2.0;
      if (_currentSpeedKmh > 35.0) {
        _currentSpeedKmh = 15.0;
      }
    }

    _lastPayload = _calculator.updateAndEncodePayload(
      speedKmh: _currentSpeedKmh,
      elapsedSeconds: elapsedSeconds,
    );
    _lastPayloadHex = CscDataCalculator.payloadToHexString(_lastPayload);

    if (_isAdvertising) {
      _sendBleNotification();
    }

    notifyListeners();
  }

  /// Toggle BLE Peripheral Advertising
  Future<void> toggleAdvertising() async {
    if (_isAdvertising) {
      await stopAdvertising();
    } else {
      await startAdvertising();
    }
  }

  /// Starts BLE Peripheral Advertising with standard CSC GATT Service (0x1816)
  Future<bool> startAdvertising() async {
    try {
      final hasPermission = await PermissionService.requestBlePermissions();
      if (!hasPermission) {
        _statusMessage = 'Permissions Denied';
        _addLog('Error: Bluetooth / Location permissions denied');
        notifyListeners();
        return false;
      }

      if (Platform.isAndroid) {
        final bool success = await _nativeChannel.invokeMethod('startGattServer', {'deviceName': 'CSC Speed'});
        if (success) {
          _isAdvertising = true;
          _statusMessage = 'Broadcasting GATT Server (0x1816)';
          _addLog('Full Native GATT Server & BLE Advertising started');
        } else {
          _statusMessage = 'GATT Server Start Failed';
          _addLog('Error: Could not open Native GATT Server');
        }
        notifyListeners();
        return success;
      } else {
        // Fallback for iOS
        final isSupported = await _blePeripheral.isSupported;
        if (!isSupported) {
          _statusMessage = 'BLE Peripheral Not Supported';
          notifyListeners();
          return false;
        }

        final AdvertiseData advertiseData = AdvertiseData(
          serviceUuid: cscServiceUuid,
          localName: 'CSC Speed',
          includeDeviceName: true,
        );

        await _blePeripheral.start(advertiseData: advertiseData);
        _isAdvertising = true;
        _statusMessage = 'Broadcasting (CSC Speed)';
        _addLog('BLE Advertising active');
        notifyListeners();
        return true;
      }
    } catch (e) {
      _statusMessage = 'Advertising Error';
      _addLog('Error starting GATT Server: $e');
      _isAdvertising = false;
      notifyListeners();
      return false;
    }
  }

  /// Stops BLE Peripheral Advertising
  Future<void> stopAdvertising() async {
    try {
      if (Platform.isAndroid) {
        await _nativeChannel.invokeMethod('stopGattServer');
      } else {
        await _blePeripheral.stop();
      }
      _isAdvertising = false;
      _connectedDeviceCount = 0;
      _statusMessage = 'Stopped';
      _addLog('BLE Advertising & GATT Server stopped');
      notifyListeners();
    } catch (e) {
      _addLog('Error stopping BLE: $e');
    }
  }

  /// Sends GATT notification with payload for 0x2A5B
  void _sendBleNotification() async {
    try {
      if (Platform.isAndroid) {
        await _nativeChannel.invokeMethod('updateMeasurement', {'payload': _lastPayload});
      }
    } catch (e) {
      // Ignore transient broadcast errors
    }
  }

  @override
  void dispose() {
    _simulationTimer?.cancel();
    stopAdvertising();
    super.dispose();
  }
}
