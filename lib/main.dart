import 'package:flutter/material.dart';

import 'services/ble_csc_service.dart';
import 'ui/widgets/speed_gauge_widget.dart';
import 'ui/widgets/telemetry_card.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CycleScopeApp());
}

class CycleScopeApp extends StatelessWidget {
  const CycleScopeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CycleScope - BLE Speed Sensor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0F172A),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00F2FE),
          secondary: Color(0xFF4FACFE),
          surface: Color(0xFF1E293B),
        ),
        fontFamily: 'Roboto',
        useMaterial3: true,
      ),
      home: const CycleScopeHomePage(),
    );
  }
}

class CycleScopeHomePage extends StatefulWidget {
  const CycleScopeHomePage({super.key});

  @override
  State<CycleScopeHomePage> createState() => _CycleScopeHomePageState();
}

class _CycleScopeHomePageState extends State<CycleScopeHomePage> {
  late final BleCscService _bleService;

  @override
  void initState() {
    super.initState();
    _bleService = BleCscService();
  }

  @override
  void dispose() {
    _bleService.dispose();
    super.dispose();
  }

  void _showWheelSettingsDialog() {
    final TextEditingController customController = TextEditingController(
      text: (_bleService.wheelCircumference * 1000).toInt().toString(),
    );

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.settings, color: Color(0xFF00F2FE)),
              SizedBox(width: 10),
              Text('Wheel Circumference', style: TextStyle(color: Colors.white)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Select preset tire size or input custom circumference in mm:',
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
              ),
              const SizedBox(height: 16),
              _buildPresetTile('700 x 23C', 2096, customController),
              _buildPresetTile('700 x 25C (Standard)', 2105, customController),
              _buildPresetTile('700 x 28C', 2136, customController),
              _buildPresetTile('29" x 2.25 MTB', 2288, customController),
              const SizedBox(height: 12),
              TextField(
                controller: customController,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Custom Circumference (mm)',
                  labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                  suffixText: 'mm',
                  filled: true,
                  fillColor: const Color(0xFF0F172A),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Color(0xFF334155)),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF00F2FE),
                foregroundColor: Colors.black,
              ),
              onPressed: () {
                final double? mm = double.tryParse(customController.text);
                if (mm != null && mm > 500 && mm < 3500) {
                  _bleService.setWheelCircumference(mm / 1000.0);
                }
                Navigator.pop(context);
              },
              child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildPresetTile(String label, int mm, TextEditingController controller) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(color: Colors.white, fontSize: 14)),
      trailing: Text('$mm mm', style: const TextStyle(color: Color(0xFF00F2FE), fontWeight: FontWeight.bold)),
      onTap: () {
        controller.text = mm.toString();
        _bleService.setWheelCircumference(mm / 1000.0);
        Navigator.pop(context);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'CycleScope',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
            ),
            Text(
              'BLE Cycling Speed Sensor Peripheral',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 11,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined, color: Color(0xFF00F2FE)),
            onPressed: _showWheelSettingsDialog,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _bleService,
        builder: (context, _) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // BLE Broadcast Control Banner
                _buildBleControlCard(),
                const SizedBox(height: 16),

                // Speed Gauge Widget
                SpeedGaugeWidget(
                  speedKmh: _bleService.currentSpeedKmh,
                  isAutoSimulating: _bleService.isAutoSimulating,
                ),
                const SizedBox(height: 16),

                // Simulation Controls Card
                _buildSimulationControlCard(),
                const SizedBox(height: 16),

                // Telemetry & HEX Card
                TelemetryCard(
                  cumulativeRevs: _bleService.cumulativeRevs,
                  lastEventTime: _bleService.lastEventTime,
                  payloadHex: _bleService.lastPayloadHex,
                  wheelCircumference: _bleService.wheelCircumference,
                ),
                const SizedBox(height: 16),

                // Live Event Logs
                _buildLogsCard(),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildBleControlCard() {
    final bool isAdv = _bleService.isAdvertising;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isAdv ? const Color(0xFF10B981) : const Color(0xFF334155),
          width: 1.5,
        ),
        boxShadow: [
          if (isAdv)
            BoxShadow(
              color: const Color(0xFF10B981).withValues(alpha: 0.15),
              blurRadius: 20,
              spreadRadius: 2,
            )
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isAdv
                  ? const Color(0xFF10B981).withValues(alpha: 0.2)
                  : const Color(0xFF64748B).withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isAdv ? Icons.bluetooth_audio : Icons.bluetooth_disabled,
              color: isAdv ? const Color(0xFF10B981) : const Color(0xFF64748B),
              size: 28,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isAdv ? 'BLE BROADCASTING ACTIVE' : 'BLE BROADCAST IDLE',
                  style: TextStyle(
                    color: isAdv ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _bleService.statusMessage,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: isAdv,
            activeTrackColor: const Color(0xFF10B981).withValues(alpha: 0.3),
            onChanged: (_) => _bleService.toggleAdvertising(),
          ),
        ],
      ),
    );
  }

  Widget _buildSimulationControlCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF334155), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.tune, color: Color(0xFF00F2FE), size: 20),
                  SizedBox(width: 10),
                  Text(
                    'Speed Simulation',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const Text(
                    'Auto 1-10 km/h',
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                  const SizedBox(width: 6),
                  Switch(
                    value: _bleService.isAutoSimulating,
                    onChanged: (val) => _bleService.setAutoSimulation(val),
                  ),
                ],
              ),
            ],
          ),
          if (!_bleService.isAutoSimulating) ...[
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Manual Speed Slider:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                Text(
                  '${_bleService.currentSpeedKmh.toStringAsFixed(1)} km/h',
                  style: const TextStyle(color: Color(0xFF00F2FE), fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ],
            ),
            Slider(
              value: _bleService.currentSpeedKmh,
              min: 0.0,
              max: 50.0,
              divisions: 500,
              activeColor: const Color(0xFF00F2FE),
              inactiveColor: const Color(0xFF334155),
              onChanged: (val) => _bleService.setManualSpeed(val),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLogsCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF334155), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.terminal, color: Color(0xFF64748B), size: 20),
              SizedBox(width: 10),
              Text(
                'Activity Log',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 120,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF334155)),
            ),
            child: ListView.builder(
              itemCount: _bleService.logs.length,
              itemBuilder: (context, index) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2.0),
                  child: Text(
                    _bleService.logs[index],
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
