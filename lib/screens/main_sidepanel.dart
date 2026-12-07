import 'package:flutter/material.dart';
import 'package:path/path.dart';
import 'dart:math' as math;
import '../services/notifier_service.dart';
import '../data/app_data.dart';
import '../services/mavlink_service.dart';
import '../data/mavlink_data.dart';
import '../utils/app_utils.dart';
import 'torpedo_window.dart';
import 'message_window.dart';
import 'system_check_window.dart';

class MainSidePanel extends StatelessWidget {
  const MainSidePanel({super.key});

  @override
  Widget build(BuildContext context) {
    double screenX = MediaQuery.of(context).size.width;
    double screenY = MediaQuery.of(context).size.height;
    return Container(
      width: 0.4 * screenX,
      padding: const EdgeInsets.all(16.0),
      decoration: const BoxDecoration(
        color: Color(0xFF141419),
        border: Border(left: BorderSide(color: Colors.white12, width: 1.0)),
      ),
      child: Stack(
        children: [
          ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: ListView(
              children: [
                _buildPanelMainHeader(context, "COMMAND & STATUS"),
                const SizedBox(height: 16),

                _buildArmingWidget(),
                const SizedBox(height: 12),

                _buildModeWidget(),
                const SizedBox(height: 12),

                _buildArtificialHorizon(),
                const SizedBox(height: 12),

                _buildBasicDataWidget(),
                const SizedBox(height: 8),

                _buildEngineTelemetryWidget(),
                const SizedBox(height: 16),

                _buildPanelHeader("TORPEDO SYSTEMS"),
                const SizedBox(height: 12),
                _buildTorpedoStatusWidget(context),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArmingWidget() {
    return ValueListenableBuilder<int>(
      valueListenable: NotifierService.connectionTrigger,
      builder: (context, _, child) {
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: MavlinkData.isArmed
                ? Colors.green.withAlpha(20)
                : Colors.red.withAlpha(20),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: MavlinkData.isArmed ? Colors.green : Colors.red,
              width: 2.0,
            ),
            boxShadow: [
              BoxShadow(
                color: (MavlinkData.isArmed ? Colors.green : Colors.red)
                    .withAlpha(30),
                blurRadius: 10,
              ),
            ],
          ),
          child: Center(
            child: Text(
              MavlinkData.isArmed ? "READY" : "NOT READY",
              style: TextStyle(
                color: MavlinkData.isArmed ? Colors.green : Colors.red,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                letterSpacing: 4.0,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPanelHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 18,
        fontWeight: FontWeight.w900,
        letterSpacing: 2.0,
      ),
    );
  }

  Widget _buildModeWidget() {
    return ValueListenableBuilder<int>(
      valueListenable: NotifierService.connectionTrigger,
      builder: (context, _, child) {
        final hb = MavlinkData.lastHeartbeat;
        final int modeNum = hb?.customMode ?? 0;

        String modeName = _getModeName(modeNum);

        return Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                Row(
                  spacing: 8,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Text(
                      "MODE:",
                      style: TextStyle(
                        color: Colors.yellow,
                        fontSize: 20,
                        // fontWeight: FontWeight.bold,
                      ),
                    ),
                    PopupMenuButton(
                      color: const Color(0xFF1A1A20),
                      elevation: 4,
                      tooltip: "Change Mode",
                      offset: const Offset(0, 24),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                        side: BorderSide(color: Colors.white, width: 0.5),
                      ),
                      onSelected: (int selectedModeNum) {
                        debugPrint(
                          "change mode to ${_getModeName(selectedModeNum)}",
                        );

                        MavlinkService.setMode(selectedModeNum);
                      },
                      itemBuilder: (BuildContext context) {
                        final List<int> availableModes = [
                          0,
                          4,
                          5,
                          9,
                          10,
                          11,
                          15,
                        ];

                        return availableModes.map((int mode) {
                          return PopupMenuItem<int>(
                            value: mode,
                            height: 34,
                            child: Text(
                              _getModeName(mode),
                              style: TextStyle(
                                color: mode == modeNum
                                    ? Colors.yellow
                                    : Colors.white,
                                fontSize: 14,
                                fontWeight: mode == modeNum
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                fontFamily: 'Courier',
                              ),
                            ),
                          );
                        }).toList();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          shape: BoxShape.rectangle,
                          border: Border.all(color: Colors.orange, width: 0.5),
                          color: Colors.orangeAccent.withAlpha(20),
                          borderRadius: BorderRadius.circular(2),
                        ),
                        child: Text(
                          modeName,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _getModeName(int mode) {
    switch (mode) {
      case 0:
        return "MANUAL";
      case 1:
        return "ACRO";
      case 3:
        return "STEERING";
      case 4:
        return "HOLD";
      case 5:
        return "LOITER";
      case 8:
        return "DOCK";
      case 9:
        return "CIRCLE";
      case 10:
        return "AUTO";
      case 11:
        return "RTL";
      case 15:
        return "GUIDED";
      default:
        return "$mode";
    }
  }

  Widget _buildArtificialHorizon() {
    return ValueListenableBuilder<int>(
      valueListenable: NotifierService.attitudeTrigger,
      builder: (context, _, child) {
        final attitude = MavlinkData.lastAttitude;

        double roll = attitude?.roll ?? 0.0;
        double pitch = attitude?.pitch ?? 0.0;

        double pitchDeg = pitch * (180.0 / math.pi);

        double pitchOffset = pitchDeg * 2.0;

        return Align(
          alignment: Alignment.center,
          child: Container(
            height: 120,
            width: 120,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white24, width: 2),
              color: Colors.black,
            ),
            child: ClipOval(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 600,
                    height: 600,
                    child: Transform.rotate(
                      angle: -roll,
                      child: Transform.translate(
                        offset: Offset(0, pitchOffset),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Column(
                              children: [
                                Expanded(
                                  child: Container(color: Colors.blue[900]),
                                ),
                                Container(height: 1.5, color: Colors.white),
                                Expanded(
                                  child: Container(color: Colors.brown[800]),
                                ),
                              ],
                            ),

                            ..._buildPitchLadder(),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const Icon(
                    Icons.add,
                    color: Colors.deepOrangeAccent,
                    size: 32,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  List<Widget> _buildPitchLadder() {
    List<Widget> lines = [];

    for (int i = -40; i <= 40; i += 10) {
      if (i == 0) continue;

      double yPosition = i * 2.0;

      double lineWidth = (i.abs() % 20 == 0) ? 40.0 : 20.0;

      lines.add(
        Transform.translate(
          offset: Offset(0, -yPosition),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                i.abs().toString(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 4),
              Container(width: lineWidth, height: 1.0, color: Colors.white70),
              const SizedBox(width: 4),
              Text(
                i.abs().toString(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return lines;
  }

  Widget _buildBasicDataWidget() {
    return ValueListenableBuilder<int>(
      valueListenable: NotifierService.attitudeTrigger,
      builder: (context, _, child) {
        final attitude = MavlinkData.lastAttitude;
        final pos = MavlinkData.lastGlobalPositionInt;
        final home = MavlinkData.lastHomePosition;

        double headingDeg = 0.0;

        if (pos != null && pos.hdg != 65535) {
          headingDeg = pos.hdg / 100.0;
        } else if (attitude != null) {
          headingDeg = attitude.yaw * (180.0 / math.pi);
          if (headingDeg < 0) headingDeg += 360.0;
        }
        final (utmZone, utmX, utmY) = AppUtils.latLonToUtm(
          (MavlinkData.lastGlobalPositionInt?.lat ?? 0) / 1e7,
          (MavlinkData.lastGlobalPositionInt?.lon ?? 0) / 1e7,
        );

        double rawDistToHome = 0.0;
        if (pos != null && home != null) {
          double currentLat = pos.lat / 1e7;
          double currentLon = pos.lon / 1e7;
          double homeLat = home.latitude / 1e7;
          double homeLon = home.longitude / 1e7;

          rawDistToHome = AppUtils.calculateDistance(
            currentLat,
            currentLon,
            homeLat,
            homeLon,
          );
        }

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A20),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: Colors.white.withAlpha(30)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                spacing: 4,
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _buildDataItem(
                    title: "HEADING",
                    value: "${headingDeg.toStringAsFixed(1)}°",
                  ),
                  _buildDataItem(
                    title: "SPEED",
                    value: (AppData.selectedSpeedUnit.value == SpeedUnit.metric)
                        ? "${(MavlinkData.lastVfrHud?.groundspeed ?? 0).toStringAsFixed(1)} m/s"
                        : "${((MavlinkData.lastVfrHud?.groundspeed ?? 0) * 1.94384).toStringAsFixed(1)} kn",
                  ),
                  ValueListenableBuilder(
                    valueListenable: NotifierService.connectionTrigger,
                    builder: (_, connection, _) {
                      return _buildDataItem(
                        title: "FAILSAFE Status",
                        value: MavlinkData.isMavlinkConnected ? "OFF" : "ON",
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 3),
              _buildDataDivider(),
              const SizedBox(height: 3),
              _buildDataDivider(),
              const SizedBox(height: 3),
              Row(
                spacing: 4,
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _buildDataItem(
                    title: "SATELLITE",
                    value:
                        "${(MavlinkData.lastGpsRawInt?.satellitesVisible) ?? 0}",
                  ),
                  _buildDataItem(
                    title: "NEXT WP DIST",
                    value: ((MavlinkData.lastHeartbeat?.customMode ?? 0) != 10)
                        ? "--"
                        : ((MavlinkData.lastMissionCurrent!.seq <
                                  MavlinkData.missionItems.length)
                              ? "${AppUtils.calculateDistance(MavlinkData.lastGlobalPositionInt!.lat / 1e7, MavlinkData.lastGlobalPositionInt!.lon / 1e7, MavlinkData.missionItems[MavlinkData.lastMissionCurrent!.seq - 1].x, MavlinkData.missionItems[MavlinkData.lastMissionCurrent!.seq - 1].y).toStringAsFixed(0)} m"
                              : "--"),
                  ),
                  _buildDataItem(
                    title: "HOME",
                    value: (AppData.selectedSpeedUnit.value == SpeedUnit.metric)
                        ? "${rawDistToHome.toStringAsFixed(0)} m"
                        : "${(rawDistToHome / 1852).toStringAsFixed(2)} NM",
                  ),
                ],
              ),
              const SizedBox(height: 3),
              _buildDataDivider(),
              const SizedBox(height: 6),
              _buildDataDivider(),
              const SizedBox(height: 3),
              // const Divider(
              //   thickness: 0.05,
              //   height: 0.5,
              //   indent: 12,
              //   endIndent: 12,
              //   color: Colors.white,
              // ),
              // const SizedBox(height: 5),
              Column(
                spacing: 4,
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Padding(
                    padding: EdgeInsetsGeometry.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          (AppData.selectedPosUnit.value == PositionUnit.utm)
                              ? "$utmZone, ${(utmX).toStringAsFixed(2)}, ${(utmY).toStringAsFixed(2)}"
                              : (AppData.selectedPosUnit.value ==
                                        PositionUnit.dms
                                    ? "${AppUtils.latLonToDms((MavlinkData.lastGlobalPositionInt?.lat ?? 0) / 1e7, isLatitude: true)}, ${AppUtils.latLonToDms((MavlinkData.lastGlobalPositionInt?.lon ?? 0) / 1e7, isLatitude: false)}"
                                    : "${(MavlinkData.lastGlobalPositionInt?.lat ?? 0) / 1e7}, ${(MavlinkData.lastGlobalPositionInt?.lon ?? 0) / 1e7}"),
                          style: TextStyle(
                            color: Colors.orange,
                            fontSize:
                                AppData.selectedPosUnit.value ==
                                    PositionUnit.dms
                                ? 28
                                : 32,
                            // fontWeight: FontWeight.w900,
                            fontFamily: 'Courier',
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    "CURRENT SHIP POSITION",
                    style: const TextStyle(
                      color: Colors.white38,
                      fontSize: 14,
                      letterSpacing: 2.0,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              if (MavlinkData.isObjectValid)
                Column(
                  spacing: 4,
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Padding(
                      padding: EdgeInsetsGeometry.symmetric(horizontal: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          ValueListenableBuilder(
                            valueListenable: AppData.objectCoord,
                            builder: (context, objPos, _) {
                              final (
                                oUtmZone,
                                oUtmX,
                                oUtmY,
                              ) = AppUtils.latLonToUtm(
                                (AppData.objectCoord.value.latitude),
                                (AppData.objectCoord.value.longitude),
                              );
                              return Text(
                                (!MavlinkData.isObjectValid)
                                    ? "--"
                                    : ((AppData.selectedPosUnit.value ==
                                              PositionUnit.utm)
                                          ? "$oUtmZone, ${(oUtmX).toStringAsFixed(2)}, ${(oUtmY).toStringAsFixed(2)}"
                                          : "${(AppData.objectCoord.value.latitude).toStringAsFixed(7)}, ${(AppData.objectCoord.value.longitude).toStringAsFixed(7)}"),
                                style: const TextStyle(
                                  color: Colors.deepOrange,
                                  fontSize: 32,
                                  // fontWeight: FontWeight.w900,
                                  fontFamily: 'Courier',
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    Text(
                      "OBJECT POSITION ESTIMATE",
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 14,
                        letterSpacing: 2.0,
                      ),
                    ),
                    SizedBox(height: 8),
                    Row(
                      spacing: 4,
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ValueListenableBuilder<double>(
                          valueListenable: AppData.headingToTarget,
                          builder: (context, headingVal, _) {
                            return _buildDataItem(
                              title: "HEADING TO OBJECT",
                              value: MavlinkData.isObjectValid
                                  ? "${headingVal.toStringAsFixed(1)}°"
                                  : "--",
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPanelMainHeader(BuildContext context, String title) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w900,
            letterSpacing: 2.0,
          ),
        ),

        Row(
          children: [
            IconButton(
              icon: const Icon(
                Icons.health_and_safety_outlined,
                color: Colors.white30,
                size: 28,
              ),
              tooltip: 'System Check',
              constraints: const BoxConstraints(),
              padding: EdgeInsets.zero,
              onPressed: () {
                showDialog<void>(
                  context: context,
                  builder: (_) => const SystemCheckWindow(),
                );
              },
            ),
            SizedBox(width: 24),
            IconButton(
              icon: const Icon(
                Icons.article_outlined,
                color: Colors.white30,
                size: 28,
              ),
              tooltip: 'Open MAVLink Messages Window',
              constraints: const BoxConstraints(),
              padding: EdgeInsets.zero,
              onPressed: () {
                showDialog<void>(
                  context: context,
                  builder: (_) => const MessageWindow(),
                );
              },
            ),
            SizedBox(width: 24),
            IconButton(
              icon: const Icon(Icons.settings, color: Colors.white30, size: 28),
              tooltip: "GCS Menu",
              constraints: const BoxConstraints(),
              padding: EdgeInsets.zero,
              onPressed: () {
                AppData.showSettings.value = true;
              },
            ),
            SizedBox(width: 24),
          ],
        ),
      ],
    );
  }

  Widget _buildDataItem({
    required String title,
    required String value,
    Color valueColor = Colors.orange,
    double valueSize = 32,
  }) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: valueColor,
              fontSize: valueSize,
              fontFamily: 'Courier',
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              letterSpacing: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDataDivider() {
    return const Padding(
      padding: EdgeInsetsGeometry.symmetric(vertical: 4),
      child: Divider(
        thickness: 0.2,
        height: 1,
        indent: 12,
        endIndent: 12,
        color: Colors.white12,
      ),
    );
  }

  // Widget _buildTorpedoStatusWidget() {
  //   return Row(
  //     mainAxisAlignment: MainAxisAlignment.spaceEvenly,
  //     children: [
  //       _buildSingleTorpedoIndicator(
  //         unitNumber: 1,
  //         notifier: NotifierService.torpedoTrigger,
  //       ),
  //       const SizedBox(width: 4),
  //       _buildSingleTorpedoIndicator(
  //         unitNumber: 2,
  //         notifier: NotifierService.torpedoTrigger,
  //       ),
  //       const SizedBox(width: 4),
  //       _buildSingleTorpedoIndicator(
  //         unitNumber: 3,
  //         notifier: NotifierService.torpedoTrigger,
  //       ),
  //       const SizedBox(width: 4),
  //       _buildSingleTorpedoIndicator(
  //         unitNumber: 4,
  //         notifier: NotifierService.torpedoTrigger,
  //       ),
  //     ],
  //   );
  // }

  Widget _buildTorpedoStatusWidget(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _buildSingleTorpedoIndicator(
              unitNumber: 1,
              notifier: NotifierService.torpedoTrigger,
            ),
            const SizedBox(width: 4),
            _buildSingleTorpedoIndicator(
              unitNumber: 2,
              notifier: NotifierService.torpedoTrigger,
            ),
            const SizedBox(width: 4),
            _buildSingleTorpedoIndicator(
              unitNumber: 3,
              notifier: NotifierService.torpedoTrigger,
            ),
            const SizedBox(width: 4),
            _buildSingleTorpedoIndicator(
              unitNumber: 4,
              notifier: NotifierService.torpedoTrigger,
            ),
          ],
        ),

        const SizedBox(height: 10),

        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () {
              showDialog(
                context: context,
                builder: (context) => const TorpedoWindow(),
              );
            },
            // icon: const Icon(Icons.menu, size: 16),
            label: const Text(
              "TORPEDO OPTION",
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSingleTorpedoIndicator({
    required int unitNumber,
    required ValueNotifier<int> notifier,
  }) {
    return Expanded(
      child: ValueListenableBuilder<int>(
        valueListenable: notifier,
        builder: (context, isReady, child) {
          final torpedoStatus = MavlinkData.torpedoStatuses[unitNumber - 1];
          late String statusText;
          late Color statusColor;

          switch (torpedoStatus) {
            case TorpedoStatus.ready:
              statusText = "READY";
              statusColor = Colors.green;
              break;

            case TorpedoStatus.standby:
              statusText = "STANDBY";
              statusColor = Colors.blue;
              break;

            case TorpedoStatus.released:
              statusText = "RELEASED";
              statusColor = Colors.red;
              break;
          }

          return Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            decoration: BoxDecoration(
              color: statusColor.withAlpha(20),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: statusColor, width: 1.0),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "T-$unitNumber",
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  statusText,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildEngineTelemetryWidget() {
    // return ValueListenableBuilder<BoatEngineTelemetry>(
    //   valueListenable: MavlinkData.boatEngineTelemetry,
    //   builder: (context, engine, child) {

    double? normalizeFuel(double? value) {
      if (value == null) return null;
      return value.clamp(0.0, 100.0);
    }

    Color fuelColor(double? value) {
      final percent = normalizeFuel(value);

      if (percent == null) {
        return Colors.red;
      } else if (percent <= 20) {
        return Colors.red;
      } else if (percent <= 40) {
        return Colors.deepOrange;
      } else if (percent <= 60) {
        return Colors.orange;
      } else if (percent <= 80) {
        return Colors.yellow;
      }

      return Colors.green;
    }

    Widget fuelItem(String title, double? rawValue) {
      final percent = normalizeFuel(rawValue);
      final color = fuelColor(rawValue);

      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white38,
                      fontSize: 14,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    percent == null ? "--" : "${percent.toStringAsFixed(0)}%",
                    style: TextStyle(
                      color: color,
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: percent == null ? 0 : percent / 100,
                  minHeight: 7,
                  backgroundColor: Colors.white12,
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A20),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.white.withAlpha(30)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            "SHIP ENGINE STATUS",
            style: TextStyle(
              color: Colors.white38,
              fontSize: 14,
              letterSpacing: 2.0,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),

          // RPM
          ValueListenableBuilder(
            valueListenable: MavlinkData.boatEngineTelemetry,
            builder: (context, engine, _) {
              final rpm1Text = (engine.motor1Rpm ?? 0).toStringAsFixed(0);
              final rpm2Text = (engine.motor2Rpm ?? 0).toStringAsFixed(0);

              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _buildDataItem(
                    title: "RPM 1",
                    value: rpm1Text,
                    valueColor: Colors.cyanAccent,
                    valueSize: 32,
                  ),
                  _buildDataItem(
                    title: "RPM 2",
                    value: rpm2Text,
                    valueColor: Colors.cyanAccent,
                    valueSize: 32,
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 10),
          Divider(height: 1, color: Colors.white.withAlpha(20)),
          const SizedBox(height: 8),

          ValueListenableBuilder(
            valueListenable: MavlinkData.boatEngineTelemetry,
            builder: (context, engine, _) {
              return Row(
                children: [
                  _buildDataItem(
                    title: "MOTOR 1 GEAR POS",
                    value: (engine.motor1GearPos ?? 0) < 1
                        ? "F"
                        : ((engine.motor1GearPos ?? 0) > 18
                              ? "R"
                              : (engine.motor1GearPos ?? 0) >= 9 &&
                                    (engine.motor1GearPos ?? 0) <= 11
                              ? "N"
                              : ""),
                    valueColor: Colors.blue,
                    valueSize: 32,
                  ),
                  _buildDataItem(
                    title: "MOTOR 2 GEAR POS",
                    value: (engine.motor2GearPos ?? 0) < 1
                        ? "F"
                        : ((engine.motor2GearPos ?? 0) > 18
                              ? "R"
                              : (engine.motor2GearPos ?? 0) >= 9 &&
                                    (engine.motor2GearPos ?? 0) <= 11
                              ? "N"
                              : "-"),
                    valueColor: Colors.blue,
                    valueSize: 32,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: Colors.white.withAlpha(20)),
          const SizedBox(height: 8),

          ValueListenableBuilder(
            valueListenable: MavlinkData.boatEngineTelemetry,
            builder: (context, engine, _) {
              return Row(
                children: [
                  fuelItem(
                    "MOTOR 1 FUEL",
                    (engine.motor1FuelPercent ?? 0).toDouble(),
                  ),
                  fuelItem(
                    "MOTOR 2 FUEL",
                    (engine.motor2FuelPercent ?? 0).toDouble(),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
    //   },
    // );
  }
  //   return ValueListenableBuilder<BoatEngineTelemetry>(
  //     valueListenable: MavlinkData.boatEngineTelemetry,
  //     builder: (context, engine, child) {
  //       final rpm1Text = engine.motor1Rpm?.toStringAsFixed(0) ?? "--";
  //       final rpm2Text = engine.motor2Rpm?.toStringAsFixed(0) ?? "--";
  //       double? normalizeFuel(double? value) {
  //         if (value == null) return null;
  //         return value.clamp(0.0, 100.0);
  //       }

  //       Color fuelColor(double? value) {
  //         final percent = normalizeFuel(value);

  //         if (percent == null) {
  //           return Colors.red;
  //         } else if (percent <= 30) {
  //           return Colors.deepOrange;
  //         } else if (percent <= 50) {
  //           return Colors.orange;
  //         } else if (percent <= 75) {
  //           return Colors.yellow;
  //         }

  //         return Colors.green;
  //       }

  //       Widget fuelItem(String title, double? rawValue) {
  //         final percent = normalizeFuel(rawValue);
  //         final color = fuelColor(rawValue);

  //         return Expanded(
  //           child: Padding(
  //             padding: const EdgeInsets.symmetric(horizontal: 10),
  //             child: Column(
  //               crossAxisAlignment: CrossAxisAlignment.start,
  //               children: [
  //                 Row(
  //                   mainAxisAlignment: MainAxisAlignment.spaceBetween,
  //                   children: [
  //                     Text(
  //                       title,
  //                       style: const TextStyle(
  //                         color: Colors.white38,
  //                         fontSize: 14,
  //                         letterSpacing: 1.2,
  //                         fontWeight: FontWeight.bold,
  //                       ),
  //                     ),
  //                     Text(
  //                       percent == null
  //                           ? "--"
  //                           : "${percent.toStringAsFixed(0)}%",
  //                       style: TextStyle(
  //                         color: color,
  //                         fontSize: 32,
  //                         fontWeight: FontWeight.bold,
  //                       ),
  //                     ),
  //                   ],
  //                 ),
  //                 const SizedBox(height: 6),
  //                 ClipRRect(
  //                   borderRadius: BorderRadius.circular(4),
  //                   child: LinearProgressIndicator(
  //                     value: percent == null ? 0 : percent / 100,
  //                     minHeight: 7,
  //                     backgroundColor: Colors.white12,
  //                     valueColor: AlwaysStoppedAnimation<Color>(color),
  //                   ),
  //                 ),
  //               ],
  //             ),
  //           ),
  //         );
  //       }

  //       return Container(
  //         width: double.infinity,
  //         padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
  //         decoration: BoxDecoration(
  //           color: const Color(0xFF1A1A20),
  //           borderRadius: BorderRadius.circular(4),
  //           border: Border.all(color: Colors.white.withAlpha(30)),
  //         ),
  //         child: Column(
  //           mainAxisSize: MainAxisSize.min,
  //           children: [
  //             const Text(
  //               "SHIP ENGINE STATUS",
  //               style: TextStyle(
  //                 color: Colors.white38,
  //                 fontSize: 14,
  //                 letterSpacing: 2.0,
  //                 fontWeight: FontWeight.bold,
  //               ),
  //             ),
  //             const SizedBox(height: 8),

  //             // RPM
  //             Row(
  //               mainAxisAlignment: MainAxisAlignment.spaceAround,
  //               children: [
  //                 _buildDataItem(
  //                   title: "RPM 1",
  //                   value: rpm1Text,
  //                   valueColor: Colors.cyanAccent,
  //                   valueSize: 32,
  //                 ),
  //                 _buildDataItem(
  //                   title: "RPM 2",
  //                   value: rpm2Text,
  //                   valueColor: Colors.cyanAccent,
  //                   valueSize: 32,
  //                 ),
  //               ],
  //             ),

  //             const SizedBox(height: 10),
  //             Divider(height: 1, color: Colors.white.withAlpha(20)),
  //             const SizedBox(height: 8),

  //             Row(
  //               children: [
  //                 fuelItem("MOTOR 1 FUEL", engine.motor1FuelPercent),
  //                 fuelItem("MOTOR 2 FUEL", engine.motor2FuelPercent),
  //               ],
  //             ),
  //           ],
  //         ),

  //       );
  //     },
  //   );
  // }
}
