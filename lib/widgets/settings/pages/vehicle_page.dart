import 'package:flutter/material.dart';
import '../../../data/app_data.dart';
import '../../../data/mavlink_data.dart';
import '../../../services/mavlink_service.dart';
import '../widgets/action_button.dart';
import '../widgets/setting_page_header.dart';
import '../widgets/settings_group.dart';
import '../widgets/settings_tile.dart';
import '../windows/fc_radio_monitor.dart';
import '../windows/parameter_manager.dart';
import '../../../services/notifier_service.dart';

class VehiclePage extends StatefulWidget {
  const VehiclePage({super.key});

  @override
  State<VehiclePage> createState() => _VehiclePageState();
}

class _VehiclePageState extends State<VehiclePage> {
  void _resetTopSpeed() {
    MavlinkData.topSpeedMps = 0.0;
    NotifierService.triggerVfrUpdate();
  }

  void _resetTopDistance() {
    MavlinkData.topDistanceMeters = 0.0;
    NotifierService.triggerPositionUpdate();
  }

  String _formatSpeed(double mps) {
    final knots = mps * 1.943844;
    return "${mps.toStringAsFixed(1)} m/s • "
        "${knots.toStringAsFixed(1)} kn";
  }

  String _formatDistance(double meters) {
    final distance = meters >= 1000
        ? "${(meters / 1000).toStringAsFixed(2)} km"
        : "${meters.toStringAsFixed(0)} m";

    final nauticalMiles = meters / 1852;

    return "$distance • ${nauticalMiles.toStringAsFixed(2)} NM";
  }

  void _setServoOutput(int output, bool enabled) {
    if (!MavlinkData.isMavlinkConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("MAVLink is not connected.")),
      );
      return;
    }

    final int pwm = enabled ? 1100 : 1900;

    MavlinkService.sendCommandLong(
      command: 183, // MAV_CMD_DO_SET_SERVO
      param1: output.toDouble(),
      param2: pwm.toDouble(),
    );

    debugPrint("[SERVO] Output $output -> $pwm PWM");
  }

  void _onServo7Changed(bool value) {
    _setServoOutput(7, value);
    if (!MavlinkData.isMavlinkConnected) return;

    setState(() {
      AppData.servo7Enabled = value;
    });
  }

  void _onServo8Changed(bool value) {
    _setServoOutput(8, value);
    if (!MavlinkData.isMavlinkConnected) return;

    setState(() {
      AppData.servo8Enabled = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingPageHeader(
              title: "Vehicle",
              subtitle:
                  "Configure flight controller tools and vehicle diagnostics.",
            ),

            const SizedBox(height: 4),

            SettingsGroup(
              title: "RC",
              child: SettingsTile(
                title: "Ship Radio Monitor",
                trailing: ActionButton(
                  text: "Open Radio Monitor",
                  color: Colors.orange,
                  onTap: () {
                    showDialog(
                      context: context,
                      builder: (_) => const FcRadioMonitor(),
                    );
                  },
                ),
              ),
            ),

            const SizedBox(height: 6),
            const Divider(),
            const SizedBox(height: 6),

            SettingsGroup(
              title: "Camera Power",
              child: Column(
                children: [
                  SettingsTile(
                    title: "Main Camera",
                    trailing: Switch.adaptive(
                      value: AppData.servo7Enabled,
                      onChanged: _onServo7Changed,
                      activeThumbColor: Colors.blueAccent,
                    ),
                  ),
                  SettingsTile(
                    title: "Side Camera",
                    trailing: Switch.adaptive(
                      value: AppData.servo8Enabled,
                      onChanged: _onServo8Changed,
                      activeThumbColor: Colors.blueAccent,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 6),
            const Divider(),
            const SizedBox(height: 6),

            AnimatedBuilder(
              animation: Listenable.merge([
                NotifierService.vfrTrigger,
                NotifierService.positionTrigger,
                NotifierService.homeTrigger,
              ]),
              builder: (context, _) {
                return SettingsGroup(
                  title: "Performance",
                  child: Column(
                    children: [
                      SettingsTile(
                        title: "Top Speed",
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_formatSpeed(MavlinkData.topSpeedMps)),
                            IconButton(
                              icon: const Icon(Icons.refresh, size: 18),
                              tooltip: "Reset Top Speed",
                              onPressed: _resetTopSpeed,
                            ),
                          ],
                        ),
                      ),
                      SettingsTile(
                        title: "Top Distance",
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _formatDistance(MavlinkData.topDistanceMeters),
                            ),
                            IconButton(
                              icon: const Icon(Icons.refresh, size: 18),
                              tooltip: "Reset Top Distance",
                              onPressed: _resetTopDistance,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            const SizedBox(height: 6),
            const Divider(),
            const SizedBox(height: 6),

            SettingsGroup(
              title: "Parameters List",
              child: SettingsTile(
                title: "Parameter",
                trailing: ActionButton(
                  text: "Open Parameter List",
                  color: Colors.orange,
                  onTap: () {
                    showDialog(
                      context: context,
                      builder: (_) => const ParameterManager(),
                    );
                  },
                ),
              ),
            ),

            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}
