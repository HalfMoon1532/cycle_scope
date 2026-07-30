import 'dart:typed_data';

/// Bluetooth SIG Cycling Speed and Cadence (CSC) Profile Calculator
/// CSC Service UUID: 0x1816
/// CSC Measurement Characteristic UUID: 0x2A5B
class CscDataCalculator {
  /// 累计轮转圈数 (Uint32, 0 ~ 4294967295)
  int _cumulativeWheelRevolutions = 0;

  /// 最后一次轮转时间戳 (Uint16, 单位 1/1024秒, 0 ~ 65535)
  int _lastWheelEventTime = 0;

  /// 轮周长（单位：米，默认 2.096m 对应 700x25C）
  double wheelCircumference;

  /// 未凑满 1 圈的浮点距离残余量 (单位: 米)
  double _distanceRemainderMeters = 0.0;

  CscDataCalculator({this.wheelCircumference = 2.096});

  int get cumulativeWheelRevolutions => _cumulativeWheelRevolutions & 0xFFFFFFFF;
  int get lastWheelEventTime => _lastWheelEventTime & 0xFFFF;

  /// 根据速度 (km/h) 和真实经过的时间 (秒) 更新圈数与时间戳
  /// 返回标准的 7 字节 CSC Measurement Payload [Uint8List]
  Uint8List updateAndEncodePayload({
    required double speedKmh,
    required double elapsedSeconds,
  }) {
    if (speedKmh > 0.1 && elapsedSeconds > 0) {
      // 1. 将速度转化为 m/s
      final double speedMs = speedKmh / 3.6;

      // 2. 计算本次 Tick 内行驶的总距离 (包含上次没凑满一圈的残余距离)
      final double totalDistanceMeters = (speedMs * elapsedSeconds) + _distanceRemainderMeters;

      // 3. 计算本次新增的完整圈数
      final int newRevolutions = (totalDistanceMeters / wheelCircumference).floor();

      // 4. 保存剩余不够 1 圈的残余距离，留给下一次 Tick 叠加
      _distanceRemainderMeters = totalDistanceMeters - (newRevolutions * wheelCircumference);

      // 5. 如果有新增圈数，更新圈数与时间戳
      if (newRevolutions > 0) {
        _cumulativeWheelRevolutions = (_cumulativeWheelRevolutions + newRevolutions) % 4294967296;

        // 时间戳增加: 真实秒数 * 1024
        final int deltaTicks = (elapsedSeconds * 1024.0).round();
        _lastWheelEventTime = (_lastWheelEventTime + deltaTicks) % 65536;
      }
    } else {
      // 速度为 0 时重置残余距离，不增加圈数与时间戳
      _distanceRemainderMeters = 0.0;
    }

    return encodeCscMeasurementPayload(
      wheelRevolutions: _cumulativeWheelRevolutions,
      eventTime1024s: _lastWheelEventTime,
    );
  }

  /// 编码为标准的 7 字节 BLE CSC Measurement (0x2A5B) 数据包
  /// Byte 0: Flags (0x01 = Wheel Revolution Data Present Only)
  /// Bytes 1-4: Cumulative Wheel Revolutions (Uint32, Little-Endian)
  /// Bytes 5-6: Last Wheel Event Time (Uint16, Little-Endian, unit 1/1024s)
  static Uint8List encodeCscMeasurementPayload({
    required int wheelRevolutions,
    required int eventTime1024s,
  }) {
    final ByteData byteData = ByteData(7);

    // Flag: 0x01 = 仅包含轮速数据 (Wheel Rev Data Present)
    byteData.setUint8(0, 0x01);

    // 累计圈数: Uint32 小端序
    byteData.setUint32(1, wheelRevolutions & 0xFFFFFFFF, Endian.little);

    // 最后事件时间戳: Uint16 小端序
    byteData.setUint16(5, eventTime1024s & 0xFFFF, Endian.little);

    return byteData.buffer.asUint8List();
  }

  static String payloadToHexString(Uint8List payload) {
    return payload
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join('-');
  }

  void reset() {
    _cumulativeWheelRevolutions = 0;
    _lastWheelEventTime = 0;
    _distanceRemainderMeters = 0.0;
  }
}