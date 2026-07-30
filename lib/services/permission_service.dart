import 'dart:io';
import 'package:permission_handler/permission_handler.dart';

class PermissionService {
  /// Checks and requests all required Bluetooth & Location permissions for BLE Peripheral advertising.
  static Future<bool> requestBlePermissions() async {
    if (Platform.isAndroid) {
      Map<Permission, PermissionStatus> statuses = await [
        Permission.bluetoothAdvertise,
        Permission.bluetoothConnect,
        Permission.bluetoothScan,
        Permission.locationWhenInUse,
      ].request();

      bool allGranted = statuses.values.every(
        (status) => status.isGranted || status.isLimited,
      );

      // Legacy Android fallback
      if (!allGranted) {
        PermissionStatus bluetoothStatus = await Permission.bluetooth.request();
        PermissionStatus locationStatus = await Permission.location.request();
        allGranted = bluetoothStatus.isGranted && locationStatus.isGranted;
      }

      return allGranted;
    } else if (Platform.isIOS) {
      PermissionStatus status = await Permission.bluetooth.request();
      return status.isGranted;
    }

    return true;
  }

  /// Checks whether Bluetooth permissions are granted without prompting
  static Future<bool> hasBlePermissions() async {
    if (Platform.isAndroid) {
      PermissionStatus advertise = await Permission.bluetoothAdvertise.status;
      PermissionStatus connect = await Permission.bluetoothConnect.status;
      return advertise.isGranted && connect.isGranted;
    } else if (Platform.isIOS) {
      PermissionStatus status = await Permission.bluetooth.status;
      return status.isGranted;
    }
    return true;
  }
}
