import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:dart_mavlink/mavlink.dart';
// import 'package:dart_mavlink/dialects/common.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart';
import '../data/app_data.dart';
import '../data/mavlink_data.dart';
import '../models/mav_parameter.dart';
import '../utils/app_utils.dart';
import '../utils/joystick.dart';
import 'mavlink_server_service.dart';
import 'mission_service.dart';
import 'notifier_service.dart';
import '../widgets/snackbar.dart';
import 'package:dart_mavlink/dialects/ardupilotmega.dart';

class MavlinkService {
  // MavlinkService._internal();

  factory MavlinkService() => instance;
  static final MavlinkService instance = MavlinkService._internal();
  MavlinkService._internal() {
    _initLocalServer();
  }

  void _initLocalServer() {
    MavlinkServerService.instance.startServer();
  }

  static RawDatagramSocket? udpSocket;
  late MavlinkParser _parser;

  static int sequence = 1;
  static bool isSending = false;
  static Timer? _gcsSchedulerTimer;
  static int _schedulerTicks = 0;
  static Timer? _linkStatsTimer;
  static int _pingSequence = 0;
  static final Map<int, int> _pendingPings = {};
  static Timer? _connectionMonitorTimer;

  static final Queue<MavlinkFrame> sendQueue = Queue<MavlinkFrame>();

  bool _lastConnectionSat = false;
  int? _lastTorpedoStatusValue;

  static const int torpedoTargetComponentId = 191;
  static const int cmdTorpedoMission = 31010;
  static const int cmdTorpedoLaunch = 31011;
  static const int cmdTorpedoReset = 31012;
  static const int cmdTorpedoGripper = 31013;
  static final List<bool> _torpedoSwitchState = List.filled(4, false);
  static bool _torpedoSwitchInitialized = false;
  static final Map<int, _PendingTorpedoLaunch> _pendingTorpedoLaunches = {};

  static Completer<bool>? _parameterWriteCompleter;
  static String? _waitingParameterName;
  static double? _waitingParameterValue;

  Future<void> connect({required String host, required int port}) async {
    try {
      debugPrint("Connecting to port $port");
      udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 14550);
      udpSocket!.send(Uint8List(0), InternetAddress(host), port);
      debugPrint("Connecting to $host:$port");
      debugPrint("Local Port : ${udpSocket!.port}");
      // debugPrint("Connected to port $port");
      _startLinkStatistics();
      MavlinkData.reset();
      NotifierService.triggerConnectionUpdate();

      // _parser = MavlinkParser(MavlinkDialectCommon());
      _parser = MavlinkParser(MavlinkDialectArdupilotmega());
      udpSocket?.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          Datagram? dg = udpSocket?.receive();
          if (dg != null) {
            MavlinkData.currentHost = dg.address.address;
            MavlinkData.currentPort = dg.port;
            _parser.parse(dg.data);
          }
        }
      });

      _parser.stream.listen((MavlinkFrame frame) {
        _handleIncomingFrame(frame);
      });

      _connectionMonitorTimer?.cancel();

      _connectionMonitorTimer = Timer.periodic(const Duration(seconds: 1), (
        timer,
      ) {
        if (udpSocket == null) {
          timer.cancel();
          _stopGcsScheduler();
          return;
        }

        final now = DateTime.now();
        final last = MavlinkData.lastPacketReceivedTime;
        final bool connected =
            last != null && now.difference(last).inSeconds <= 5;
        MavlinkData.isMavlinkConnected = connected;

        if (connected != _lastConnectionSat) {
          _lastConnectionSat = connected;
          if (connected) {
            debugPrint("Connected!");
            _startGcsScheduler();
            sendCommandLong(command: 183, param1: 7, param2: 1100);
            sendCommandLong(command: 183, param1: 8, param2: 1100);
            Snackbar.show("Mavlink Connected!");
            debugPrint(
              "Target = "
              "${MavlinkData.targetSystemId} "
              "${MavlinkData.targetComponentId}",
            );
            Future.delayed(const Duration(milliseconds: 500), () {
              MavlinkService.requestHomePosition();
              MavlinkService.configureTelemetry();
            });
          } else {
            debugPrint("Disconnected!");
            _stopGcsScheduler();
            Snackbar.show("Mavlink Disconnected!", isWarning: true);
          }
          NotifierService.triggerConnectionUpdate();
        }
      });
    } catch (e) {
      debugPrint("Error connecting to UDP socket: $e");
    }
  }

  void _handleIncomingFrame(MavlinkFrame frame) {
    MavlinkData.lastPacketReceivedTime = DateTime.now();
    MavlinkData.packetsThisSecond++;

    final message = frame.message;
    // debugPrint("MSG ${message.runtimeType} (${message.mavlinkMessageId})");

    if (message is Heartbeat) {
      if (frame.componentId != mavCompIdAutopilot1) {
        return;
      }

      if (message.customMode != MavlinkData.lastHeartbeat?.customMode) {
        NotifierService.triggerConnectionUpdate();
      }
      MavlinkData.lastHeartbeat = message;
      MavlinkData.targetSystemId = frame.systemId;
      MavlinkData.targetComponentId = frame.componentId;
      final bool isArmed = (message.baseMode & 128) != 0;
      if (MavlinkData.isArmed != isArmed) {
        MavlinkData.isArmed = isArmed;
        NotifierService.triggerConnectionUpdate();
      }

      if (!MavlinkData.isMavlinkConnected) {
        MavlinkData.isMavlinkConnected = true;
        NotifierService.triggerConnectionUpdate();
      }
    } else if (message is Attitude) {
      MavlinkData.lastAttitude = message;
      NotifierService.triggerAttitudeUpdate();
    } else if (message is GlobalPositionInt) {
      MavlinkData.lastGlobalPositionInt = message;
      _updateTopDistance();
      NotifierService.triggerPositionUpdate();
      if (MavlinkData.gotoTarget != null) {
        checkGotoArrival();
      }
      final double lat = message.lat / 1e7;
      final double lon = message.lon / 1e7;
      // Heading di GlobalPositionInt biasanya dalam centi-degrees (0 - 36000), ubah ke derajat (0 - 360)
      final double heading = (message.hdg != 65535) ? message.hdg / 100.0 : 0.0;
      MavlinkServerService.instance.broadcastVesselState(lat, lon, heading);
    } else if (message is SysStatus) {
      MavlinkData.lastSysStatus = message;
      NotifierService.triggerStatusUpdate();
    } else if (message is VfrHud) {
      MavlinkData.lastVfrHud = message;

      final speedMps = message.groundspeed;

      if (speedMps.isFinite && speedMps > MavlinkData.topSpeedMps) {
        MavlinkData.topSpeedMps = speedMps;
      }
      NotifierService.triggerVfrUpdate();
    } else if (message is GpsRawInt) {
      MavlinkData.lastGpsRawInt = message;
      NotifierService.triggerGpsUpdate();
    } else if (message is HomePosition) {
      MavlinkData.lastHomePosition = message;
      _updateTopDistance();
      NotifierService.triggerHomeUpdate();
    } else if (message is Ping) {
      debugPrint(
        "PING RX: "
        "seq=${message.seq}, "
        "time=${message.timeUsec}, "
        "targetSys=${message.targetSystem}, "
        "targetComp=${message.targetComponent}",
      );
    } else if (message is RcChannels) {
      MavlinkData.rcChannels[0] = message.chan1Raw;
      MavlinkData.rcChannels[1] = message.chan2Raw;
      MavlinkData.rcChannels[2] = message.chan3Raw;
      MavlinkData.rcChannels[3] = message.chan4Raw;
      MavlinkData.rcChannels[4] = message.chan5Raw;
      MavlinkData.rcChannels[5] = message.chan6Raw;
      MavlinkData.rcChannels[6] = message.chan7Raw;
      MavlinkData.rcChannels[7] = message.chan8Raw;
      MavlinkData.rcChannels[8] = message.chan9Raw;
      MavlinkData.rcChannels[9] = message.chan10Raw;
      MavlinkData.rcChannels[10] = message.chan11Raw;
      MavlinkData.rcChannels[11] = message.chan12Raw;
      MavlinkData.rcChannels[12] = message.chan13Raw;
      MavlinkData.rcChannels[13] = message.chan14Raw;
      MavlinkData.rcChannels[14] = message.chan15Raw;
      MavlinkData.rcChannels[15] = message.chan16Raw;
      NotifierService.triggerRcUpdate();
    } else if (message is ServoOutputRaw) {
      MavlinkData.pwmOutput[0] = message.servo1Raw;
      MavlinkData.pwmOutput[1] = message.servo2Raw;
      MavlinkData.pwmOutput[2] = message.servo3Raw;
      MavlinkData.pwmOutput[3] = message.servo4Raw;
      MavlinkData.pwmOutput[4] = message.servo5Raw;
      MavlinkData.pwmOutput[5] = message.servo6Raw;
      MavlinkData.pwmOutput[6] = message.servo7Raw;
      MavlinkData.pwmOutput[7] = message.servo8Raw;
      MavlinkData.pwmOutput[8] = message.servo9Raw;
      MavlinkData.pwmOutput[9] = message.servo10Raw;
      MavlinkData.pwmOutput[10] = message.servo11Raw;
      MavlinkData.pwmOutput[11] = message.servo12Raw;
      MavlinkData.pwmOutput[12] = message.servo13Raw;
      MavlinkData.pwmOutput[13] = message.servo14Raw;
      MavlinkData.pwmOutput[14] = message.servo15Raw;
      MavlinkData.pwmOutput[15] = message.servo16Raw;
      NotifierService.triggerPwmUpdate();
    } else if (message is ActuatorOutputStatus) {
      debugPrint("got data actuator");
    } else if (message is ParamValue) {
      final name = AppUtils.charListToString(message.paramId);

      MavlinkData.parameters[name] = MavParameter(
        name: name,
        value: message.paramValue,
        type: message.paramType,
      );

      MavlinkData.parameterLoaded = message.paramIndex + 1;
      MavlinkData.parameterCount = message.paramCount;

      if (message.paramIndex + 1 == message.paramCount) {
        MavlinkData.isLoadingParameters = false;
        NotifierService.triggerParameterUpdate();
        debugPrint(
          "Parameter loaded successfully (${MavlinkData.parameterCount} parameter)",
        );
      }
      NotifierService.triggerParameterUpdate();
      if (_parameterWriteCompleter != null) {
        if (name == _waitingParameterName &&
            message.paramValue == _waitingParameterValue) {
          _parameterWriteCompleter!.complete(true);
          _parameterWriteCompleter = null;
          _waitingParameterName = null;
          _waitingParameterValue = null;
        }
      }
    } else if (message is MissionCount) {
      MissionService.handleMissionCount(message);
    } else if (message is MissionItemInt) {
      MissionService.handleMissionItem(message);
    } else if (message is MissionRequest) {
      debugPrint("[RX] MissionRequestInt seq=${message.seq}");
      MissionService.handleMissionRequest(message);
    } else if (message is MissionAck) {
      MissionService.handleMissionAck(message);
    } else if (message is MissionCurrent) {
      MavlinkData.lastMissionCurrent = message;
      NotifierService.triggerMissionUpdate();
    } else if (message is Rpm) {
      MavlinkData.rpm.value = message;
      // MavlinkData.motor1Rpm = message.rpm1.toDouble();
      // MavlinkData.motor2Rpm = message.rpm2.toDouble();
      // NotifierService.triggerRpmUpdate();
    } else if (message is EscTelemetry1To4) {
      MavlinkData.escTelemetry1To4.value = message;
    } else if (message is NamedValueInt) {
      _handleNamedValueInt(message);
    } else if (message is NamedValueFloat) {
      _handleNamedValueFloat(message);
      // _handleEngineTelemetryFloat(message);
    } else if (message is McuStatus) {
      MavlinkData.lastMcuStatus = message;
      NotifierService.triggerStatusUpdate();
      // debugPrint("${message.mcuTemperature / 100}");
    } else if (message is Statustext) {
      _handleStatusText(message);
    }
  }

  void _updateTopDistance() {
    final pos = MavlinkData.lastGlobalPositionInt;
    final home = MavlinkData.lastHomePosition;

    if (pos == null || home == null) return;

    final distanceMeters = AppUtils.calculateDistance(
      pos.lat / 1e7,
      pos.lon / 1e7,
      home.latitude / 1e7,
      home.longitude / 1e7,
    );

    if (distanceMeters.isFinite &&
        distanceMeters > MavlinkData.topDistanceMeters) {
      MavlinkData.topDistanceMeters = distanceMeters;
    }
  }

  static void sendCommandLong({
    required int command,
    double param1 = 0,
    double param2 = 0,
    double param3 = 0,
    double param4 = 0,
    double param5 = 0,
    double param6 = 0,
    double param7 = 0,
    int confirmation = 0,
  }) {
    final targetSys = MavlinkData.targetSystemId ?? 1;
    final targetComp = MavlinkData.targetComponentId ?? 1;

    final msg = CommandLong(
      targetSystem: targetSys,
      targetComponent: targetComp,
      command: command,
      confirmation: confirmation,
      param1: param1,
      param2: param2,
      param3: param3,
      param4: param4,
      param5: param5,
      param6: param6,
      param7: param7,
    );
    _queueMessage(msg);
    debugPrint("CMD $command -> sys=$targetSys comp=$targetComp");
  }

  static void _queueMessage(MavlinkMessage message) {
    if (udpSocket == null) {
      debugPrint("Cant send command");
      return;
    }

    final frame = MavlinkFrame.v2(sequence, 255, mavTypeGcs, message);
    sequence = (sequence + 1) % 256;
    sendQueue.add(frame);
    processSendQueue();
  }

  static Future<void> processSendQueue() async {
    if (isSending || sendQueue.isEmpty) {
      return;
    }

    if (udpSocket == null) {
      return;
    }

    isSending = true;

    try {
      final frame = sendQueue.removeFirst();
      final dataToSend = frame.serialize();

      if (udpSocket != null) {
        try {
          udpSocket!.send(
            dataToSend,
            InternetAddress(MavlinkData.currentHost),
            MavlinkData.currentPort,
          );
        } catch (e) {
          debugPrint("Error: $e");
          sendQueue.clear();
        }
      }
    } catch (e) {
      debugPrint("Error queuing: $e");
    } finally {
      isSending = false;

      if (sendQueue.isNotEmpty) {
        Future.microtask(() => processSendQueue());
      }
    }
  }

  static void _startGcsScheduler() {
    _gcsSchedulerTimer?.cancel();
    _schedulerTicks = 0;
    debugPrint("gcsSchedule start");
    sendGcsHeartbeat();

    _gcsSchedulerTimer = Timer.periodic(const Duration(milliseconds: 250), (
      timer,
    ) {
      // debugPrint("Scheduler Tick");
      if (udpSocket == null) {
        _stopGcsScheduler();
        return;
      }

      if (AppData.joystickStatus.value == JoystickStatus.connected) {
        sendRcOverride();
        _checkTorpedoSwitches();
      }

      if (_schedulerTicks % 4 == 0) {
        sendGcsHeartbeat();
        // sendPingRequest();
        // sendTimesyncRequest;
      }

      _schedulerTicks = (_schedulerTicks + 1) % 4;
    });
  }

  static void _stopGcsScheduler() {
    _gcsSchedulerTimer?.cancel();
    _gcsSchedulerTimer = null;
  }

  static void _startLinkStatistics() {
    _linkStatsTimer?.cancel();

    _linkStatsTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      MavlinkData.packetsPerSecond = MavlinkData.packetsThisSecond;

      MavlinkData.packetsThisSecond = 0;

      NotifierService.triggerConnectionUpdate();
    });
  }

  Future<void> disconnect() async {
    debugPrint("Disconnecting...");

    _stopGcsScheduler();
    MavlinkServerService.instance.stopServer();

    udpSocket?.close();
    udpSocket = null;

    MavlinkData.reset();
    MavlinkData.isMavlinkConnected = false;
    _linkStatsTimer?.cancel();
    _linkStatsTimer = null;

    _lastConnectionSat = false;
    _connectionMonitorTimer?.cancel();
    _connectionMonitorTimer = null;
    NotifierService.triggerConnectionUpdate();

    Snackbar.show("Mavlink Disconnected!", isWarning: true);
  }

  // ==== === =====

  static void setMessageRate({required int messageId, required double rateHz}) {
    if (rateHz <= 0) return;

    sendCommandLong(
      command: mavCmdSetMessageInterval,
      param1: messageId.toDouble(),
      param2: 1000000.0 / rateHz,
    );
  }

  static void configureTelemetry() {
    debugPrint("Configuring message rate");

    setMessageRate(messageId: MavMessages.attitude, rateHz: 5);
    setMessageRate(messageId: MavMessages.globalPositionInt, rateHz: 5);
    setMessageRate(messageId: MavMessages.sysStatus, rateHz: 2);
    setMessageRate(messageId: MavMessages.vfrHud, rateHz: 2);
    setMessageRate(messageId: 375, rateHz: 2);
    setMessageRate(messageId: 226, rateHz: 2);
    setMessageRate(messageId: 225, rateHz: 2);
    setMessageRate(messageId: 11039, rateHz: 1);
    // setMessageRate(messageId: MavMessages.rawRpm, rateHz: 2);
    // setMessageRate(messageId: MavMessages.escTelemetry1To4, rateHz: 2);
  }

  static void sendGcsHeartbeat() {
    if (udpSocket == null) return;

    final msg = Heartbeat(
      type: mavTypeGcs,
      autopilot: 8, // MAV_AUTOPILOT_INVALID
      baseMode: 0,
      customMode: 0,
      systemStatus: 4, // MAV_STATE_ACTIVE
      mavlinkVersion: 2,
    );

    _queueMessage(msg);
  }

  static void sendTimesyncRequest() {
    if (udpSocket == null) return;

    final targetSys = MavlinkData.targetSystemId ?? 1;
    final targetComp = MavlinkData.targetComponentId ?? 1;

    final msg = Timesync(
      tc1: 0,
      ts1: DateTime.now().microsecondsSinceEpoch,
      targetSystem: targetSys,
      targetComponent: targetComp,
    );

    debugPrint(
      "TIMESYNC TX "
      "tc1=0 "
      "ts1=${msg.ts1}",
    );

    _queueMessage(msg);
  }

  static void requestHomePosition() {
    debugPrint("Requesting home position...");

    sendCommandLong(
      command: mavCmdRequestMessage, // MAV_CMD_REQUEST_MESSAGE
      param1: 242, // ID Paket MAVLink untuk HOME_POSITION
    );
  }

  static void setMode(int modeNum) {
    debugPrint("Sending setMode command to cmd id: $modeNum");

    sendCommandLong(
      command: mavCmdDoSetMode,
      param1: 1.0,
      param2: modeNum.toDouble(),
    );
  }

  static void sendRcOverride() {
    if (udpSocket == null) return;

    final targetSys = MavlinkData.targetSystemId ?? 1;
    final targetComp = MavlinkData.targetComponentId ?? 1;

    final channels = AppData.joystickChannels.value;

    // debugPrint("RC: ${channels.join(', ')}");
    final msg = RcChannelsOverride(
      targetSystem: targetSys,
      targetComponent: targetComp,
      chan1Raw: channels[0],
      chan2Raw: channels[1],
      chan3Raw: channels[2],
      chan4Raw: channels[3],
      chan5Raw: channels[4],
      chan6Raw: channels[5],
      chan7Raw: channels[6],
      chan8Raw: channels[7],
      chan9Raw: channels[8],
      chan10Raw: channels[9],
      chan11Raw: channels[10],
      chan12Raw: channels[11],
      chan13Raw: channels[12],
      chan14Raw: channels[13],
      chan15Raw: channels[14],
      chan16Raw: channels[15],
      chan17Raw: 0,
      chan18Raw: 0,
    );

    _queueMessage(msg);
  }

  static void requestParameterList() {
    if (udpSocket == null) {
      return;
    }

    debugPrint("Requesting Parameter list...");

    MavlinkData.parameters.clear();
    MavlinkData.parameterLoaded = 0;
    MavlinkData.parameterCount = 0;
    MavlinkData.isLoadingParameters = true;

    NotifierService.triggerParameterUpdate();

    final msg = ParamRequestList(
      targetSystem: MavlinkData.targetSystemId ?? 1,
      targetComponent: MavlinkData.targetComponentId ?? 1,
    );

    _queueMessage(msg);
  }

  static void requestParameter(String parameterName) {
    if (udpSocket == null) {
      return;
    }

    final msg = ParamRequestRead(
      paramIndex: -1,
      targetSystem: MavlinkData.targetSystemId ?? 1,
      targetComponent: MavlinkData.targetComponentId ?? 1,
      paramId: AppUtils.stringToCharList(parameterName),
    );

    _queueMessage(msg);

    debugPrint("Requesting parameter: $parameterName");
  }

  static Future<bool> setParameter(MavParameter parameter, double value) async {
    if (udpSocket == null) {
      return false;
    }

    if (_parameterWriteCompleter != null) {
      return false;
    }

    _parameterWriteCompleter = Completer<bool>();
    _waitingParameterName = parameter.name;
    _waitingParameterValue = value;

    final msg = ParamSet(
      paramValue: value,
      targetSystem: MavlinkData.targetSystemId ?? 1,
      targetComponent: MavlinkData.targetComponentId ?? 1,
      paramId: AppUtils.stringToCharList(parameter.name),
      paramType: mavParamTypeReal32,
    );

    debugPrint("TX Paramset: $parameter.name = $value");
    _queueMessage(msg);

    Future.delayed(const Duration(seconds: 2), () {
      if (_parameterWriteCompleter != null &&
          !_parameterWriteCompleter!.isCompleted) {
        _parameterWriteCompleter!.complete(false);
        _parameterWriteCompleter = null;
        _waitingParameterName = null;
        _waitingParameterValue = null;
      }
    });

    return _parameterWriteCompleter!.future;
  }

  static void requestMissionList() {
    final message = MissionRequestList(
      targetSystem: MavlinkData.targetSystemId ?? 1,
      targetComponent: MavlinkData.targetComponentId ?? 1,
      missionType: mavMissionTypeMission,
    );

    _queueMessage(message);
  }

  static void requestMissionItem(int sequence) {
    final message = MissionRequestInt(
      seq: sequence,
      targetSystem: MavlinkData.targetSystemId ?? 1,
      targetComponent: MavlinkData.targetComponentId ?? 1,
      missionType: mavMissionTypeMission,
    );

    _queueMessage(message);
    debugPrint("Request Mission Item $sequence");
  }

  static void sendMissionCount({
    required int targetSystem,
    required int targetComponent,
    required int count,
  }) {
    final packet = MissionCount(
      targetSystem: targetSystem,
      targetComponent: targetComponent,
      count: count,
      missionType: mavMissionTypeMission,
      opaqueId: 0,
    );

    _queueMessage(packet);
  }

  static void sendMissionitemInt({
    required MissionItem mission,
    required int targetSystem,
    required int targetComponent,
  }) {
    final packet = MissionItemInt(
      param1: mission.param1,
      param2: mission.param2,
      param3: mission.param3,
      param4: mission.param4,
      x: (mission.x * 1e7).round(),
      y: (mission.y * 1e7).round(),
      z: mission.z,
      seq: mission.seq,
      command: mission.command,
      targetSystem: targetSystem,
      targetComponent: targetComponent,
      frame: mission.frame,
      current: mission.current,
      autocontinue: mission.autocontinue,
      missionType: mission.missionType,
    );
    // debugPrint("[Mission] Sending item ${mission.seq}");
    debugPrint("[Mission] Sending item ${mission.seq}");
    debugPrint(
      "[Mission] Sending seq=${mission.seq}, "
      "cmd=${mission.command}, "
      "lat=${mission.x}, "
      "lon=${mission.y}",
    );

    _queueMessage(packet);
  }

  static void sendGoto({required double latitude, required double longitude}) {
    final guided = 15;

    if (MavlinkData.lastHeartbeat?.customMode != guided) {
      setMode(guided);
    }

    final message = CommandInt(
      param1: -1,
      param2: 0,
      param3: 0,
      param4: double.nan,
      x: (latitude * 1e7).round(),
      y: (longitude * 1e7).round(),
      z: 0,
      command: mavCmdDoReposition,
      targetSystem: MavlinkData.targetSystemId ?? 1,
      targetComponent: MavlinkData.targetComponentId ?? 1,
      frame: mavFrameGlobalRelativeAltInt,
      current: 0,
      autocontinue: 0,
    );

    _queueMessage(message);
  }

  void checkGotoArrival() {
    final loiter = 5;
    final circle = 9;
    final hold = 4;
    final distance = AppUtils.calculateDistance(
      MavlinkData.lastGlobalPositionInt!.lat / 1e7,
      MavlinkData.lastGlobalPositionInt!.lon / 1e7,
      MavlinkData.gotoTarget!.latitude,
      MavlinkData.gotoTarget!.longitude,
    );

    if (distance < 7) {
      MavlinkData.gotoTarget = null;

      if (AppData.gotoAction == GotoMenuAction.circleHere) {
        MavlinkService.setMode(circle);
      } else if (AppData.gotoAction == GotoMenuAction.goHere) {
        MavlinkService.setMode(hold);
      }
    }
  }

  void _handleNamedValueInt(NamedValueInt message) {
    const torpedoName = [
      84,
      79,
      82,
      80,
      69,
      68,
      79,
    ]; // translate "TORPEDO" ke ASCII *ndak lali

    if (message.name.length < torpedoName.length) {
      return;
    }

    for (int i = 0; i < torpedoName.length; i++) {
      if ((message.name[i] & 0xFF) != torpedoName[i]) {
        return;
      }
    }

    final status = message.value;

    final ledStates = <bool>[];

    for (int i = 0; i < 4; i++) {
      final state = (status >> (i * 2)) & 0x03;

      ledStates.add(state == 1 || state == 2);
    }

    Joystick.sendTorpedoLedStatus(states: ledStates);

    if (_lastTorpedoStatusValue == status) return;

    _lastTorpedoStatusValue = status;
    MavlinkData.torpedoStatus = message;

    bool changed = false;

    // for (int i = 0; i < 4; i++) {
    //   final state = (status >> (i * 2)) & 0x03;

    //   final TorpedoStatus newStatus;

    //   switch (state) {
    //     case 0:
    //       newStatus = TorpedoStatus.released;
    //       break;

    //     case 1:
    //       newStatus = TorpedoStatus.standby;
    //       break;

    //     case 2:
    //       newStatus = TorpedoStatus.ready;
    //       break;

    //     default:
    //       newStatus = TorpedoStatus.released;
    //       break;
    //   }

    //   _checkPendingtorpedoLaunches(MavlinkData.torpedoStatuses);

    //   if (MavlinkData.torpedoStatuses[i] != newStatus) {
    //     if (MavlinkData.torpedoStatuses[i] == TorpedoStatus.ready &&
    //         newStatus == TorpedoStatus.released) {
    //       Snackbar.show("TORPEDO ${1 + i} RELEASED");
    //     }
    //     MavlinkData.torpedoStatuses[i] = newStatus;
    //     changed = true;
    //   }
    // }

    // if (changed) NotifierService.triggerTorpedoUpdate();

    for (int i = 0; i < 4; i++) {
      final state = (status >> (i * 2)) & 0x03;

      final TorpedoStatus newStatus;

      switch (state) {
        case 0:
          newStatus = TorpedoStatus.released;
          break;

        case 1:
          newStatus = TorpedoStatus.standby;
          break;

        case 2:
          newStatus = TorpedoStatus.ready;
          break;

        default:
          newStatus = TorpedoStatus.released;
          break;
      }

      if (MavlinkData.torpedoStatuses[i] != newStatus) {
        if (MavlinkData.torpedoStatuses[i] == TorpedoStatus.ready &&
            newStatus == TorpedoStatus.released) {
          Snackbar.show("TORPEDO ${1 + i} RELEASED");
        }

        MavlinkData.torpedoStatuses[i] = newStatus;
        changed = true;
      }
    }

    // Periksa pending launch setelah semua status diperbarui.
    _checkPendingtorpedoLaunches(MavlinkData.torpedoStatuses);

    if (changed) NotifierService.triggerTorpedoUpdate();
  }

  void _handleNamedValueFloat(NamedValueFloat message) {
    try {
      final nameBytes = message.name;

      final name = String.fromCharCodes(
        nameBytes.takeWhile((byte) => byte != 0),
      ).trim();
      // debugPrint("Got $name Value: ${message.value}");

      final value = message.value.toDouble();
      final current = MavlinkData.boatEngineTelemetry.value;

      if (name == 'T21' || name == 'T22' || name == 'T23' || name == 'T24') {
        final torpedoId = int.parse(name.substring(1));
        final voltage = message.value;

        final current = MavlinkData.torpedoVoltage.value;

        final values = Map<int, double>.from(current.values);
        values[torpedoId] = voltage;
        MavlinkData.torpedoVoltage.value = TorpedoVoltage(values: values);
      }

      switch (name) {
        case 'TEMP_C':
          MavlinkData.temperatureC.value = message.value;
          break;

        case 'RPML':
          MavlinkData.boatEngineTelemetry.value = current.copyWith(
            motor1Rpm: value >= 0 ? value * 28.061 : value,
          );
          break;

        case 'RPMR':
          MavlinkData.boatEngineTelemetry.value = current.copyWith(
            motor2Rpm: value >= 0 ? value * 28.061 : value,
          );
          break;

        case 'FL':
          MavlinkData.boatEngineTelemetry.value = current.copyWith(
            motor1FuelPercent: value,
          );
          break;

        case 'FR':
          MavlinkData.boatEngineTelemetry.value = current.copyWith(
            motor2FuelPercent: value,
          );
          break;

        case 'GEARL':
          MavlinkData.boatEngineTelemetry.value = current.copyWith(
            motor1GearPos: value,
          );
          break;

        case 'GEARR':
          MavlinkData.boatEngineTelemetry.value = current.copyWith(
            motor2GearPos: value,
          );
          break;

        default:
          break;
      }
    } catch (e) {
      // debugPrint('Error handling NAMED_VALUE_FLOAT: $e');
      // debugPrint('$stackTrace');
    }
  }

  static _handleStatusText(Statustext message) {
    // final bytes = message.text
    //     .map((byte) => byte & 0xFF)
    //     .takeWhile((byte) => byte != 0)
    //     .toList();
    // final text = utf8.decode(bytes, allowMalformed: true).trim();

    final List<int> rawBytes = List<int>.from(
      message.text.map((byte) => (byte as int) & 0xFF),
    );

    final endIndex = rawBytes.indexOf(0);
    final bytes = endIndex >= 0 ? rawBytes.sublist(0, endIndex) : rawBytes;

    final cleanBytes = bytes
        .where((byte) => byte >= 0x20 && byte != 0x7F)
        .toList();

    final text = utf8
        .decode(cleanBytes, allowMalformed: true)
        .replaceAll('\uFFFD', '')
        .trim();

    if (text.isEmpty) return;

    MavlinkData.addStatusTextMessage(message);

    final severity = message.severity;

    if (severity == mavSeverityWarning) {
      Snackbar.show(text);
    } else if (severity < mavSeverityWarning) {
      Snackbar.show(text, isWarning: true);
    }
  }

  static void sendCommandLongTorpedo({
    required int command,
    double param1 = 0,
    double param2 = 0,
    double param3 = 0,
    double param4 = 0,
    double param5 = 0,
    double param6 = 0,
    double param7 = 0,
    int confirmation = 0,
  }) {
    final targetSys = MavlinkData.targetSystemId ?? 1;

    final msg = CommandLong(
      param1: param1,
      param2: param2,
      param3: param3,
      param4: param4,
      param5: param5,
      param6: param6,
      param7: param7,
      command: command,
      targetSystem: targetSys,
      targetComponent: torpedoTargetComponentId,
      confirmation: confirmation,
    );

    _queueMessage(msg);
  }

  static void sendTorpedoMission({
    required int torpedoId,
    required double heading,
    required double depth,
    required double power,
  }) {
    debugPrint(
      "[TORPEDO] Mission "
      "T=$torpedoId "
      "Heading=$heading "
      "Depth=$depth "
      "Power=$power",
    );

    sendCommandLongTorpedo(
      command: cmdTorpedoMission,
      param1: torpedoId.toDouble(),
      param2: heading,
      param3: depth,
      param4: power,
    );
  }

  static void sendTorpedoLaunch({
    required int torpedoId,
    double startDelay = 0,
    double duration = -1,
  }) {
    debugPrint(
      "[TORPEDO] Launch "
      "T=$torpedoId "
      "DelayStart=$startDelay "
      "Duration=$duration ",
    );

    sendCommandLongTorpedo(
      command: cmdTorpedoLaunch,
      param1: torpedoId.toDouble(),
      param2: startDelay,
      param3: duration,
    );
  }

  static void sendTorpedoReset({required int torpedoId}) {
    debugPrint("[TORPEDO] Reset T=$torpedoId");

    sendCommandLongTorpedo(
      command: cmdTorpedoReset,
      param1: torpedoId.toDouble(),
    );
  }

  static void sendTorpedoGripper({required int torpedoId, required bool open}) {
    sendCommandLongTorpedo(
      command: cmdTorpedoGripper,
      param1: torpedoId.toDouble(),
      param2: open ? 1.0 : 0.0,
    );
  }

  static void _checkTorpedoSwitches() {
    if (AppData.joystickStatus.value != JoystickStatus.connected) return;

    final channels = AppData.joystickChannels.value;
    const switchChannels = [6, 7, 8, 9];

    const int onThreshold = 1800;

    if (!_torpedoSwitchInitialized) {
      for (int i = 0; i < 4; i++) {
        _torpedoSwitchState[i] = channels[switchChannels[i]] >= onThreshold;
      }

      _torpedoSwitchInitialized = true;
      return;
    }

    for (int i = 0; i < 4; i++) {
      final bool currentState = channels[switchChannels[i]] >= onThreshold;

      final bool previousState = _torpedoSwitchState[i];

      if (!previousState && currentState) {
        final torpedoId = i + 21;

        debugPrint(
          "[TORPEDO] Switch CH${switchChannels[i] + 1} "
          "triggered T$torpedoId",
        );

        final mission = MavlinkData.torpedo;

        final double missionHeading;

        if (mission.autoTargetHeading) {
          if (!MavlinkData.isObjectValid) {
            Snackbar.show("Torpedo target is not valid.", isWarning: true);

            _torpedoSwitchState[i] = currentState;
            continue;
          }

          missionHeading = AppData.headingToTarget.value;
        } else {
          missionHeading = mission.heading;
        }

        sendTorpedoMission(
          torpedoId: torpedoId,
          heading: missionHeading,
          depth: mission.depth,
          power: mission.power,
        );

        sendTorpedoLaunchWhenReady(
          torpedoId: torpedoId,
          startDelay: mission.startDelay,
          duration: mission.duration,
        );
      }

      _torpedoSwitchState[i] = currentState;
    }
  }

  static void sendTorpedoLaunchWhenReady({
    required int torpedoId,
    double startDelay = 0,
    double duration = -1,
  }) {
    final index = torpedoId - 21;

    if (index < 0 || index >= MavlinkData.torpedoStatuses.length) return;

    final currentStatus = MavlinkData.torpedoStatuses[index];

    if (currentStatus == TorpedoStatus.ready) {
      sendTorpedoLaunch(
        torpedoId: torpedoId,
        startDelay: startDelay,
        duration: duration,
      );
      return;
    }

    _pendingTorpedoLaunches[torpedoId] = _PendingTorpedoLaunch(
      torpedoId: torpedoId,
      startDelay: startDelay,
      duration: duration,
    );
  }

  static void _checkPendingtorpedoLaunches(List<TorpedoStatus> statuses) {
    if (_pendingTorpedoLaunches.isEmpty) return;

    final pendingIds = List<int>.from(_pendingTorpedoLaunches.keys);

    for (final torpedoId in pendingIds) {
      final index = torpedoId - 21;

      if (index < 0 || index >= statuses.length) continue;

      if (statuses[index] != TorpedoStatus.ready) continue;

      final pending = _pendingTorpedoLaunches[torpedoId];

      if (pending == null) continue;

      sendTorpedoLaunch(
        torpedoId: pending.torpedoId,
        startDelay: pending.startDelay,
        duration: pending.duration,
      );

      _pendingTorpedoLaunches.remove(torpedoId);
    }
  }

  void _handleEngineTelemetryFloat(NamedValueFloat message) {
    final name = String.fromCharCodes(
      message.name.takeWhile((code) => code != 0).map((code) => code & 0xFF),
    ).trim();

    // debugPrint("got Float: $name");

    if (name != "RPM_R" &&
        name != "RPM_L" &&
        name != "FUEL_L" &&
        name != "FUEL_R") {
      return;
    }

    final value = message.value.toDouble();
    final current = MavlinkData.boatEngineTelemetry.value;

    switch (name) {
      case "RPM_L":
        MavlinkData.boatEngineTelemetry.value = current.copyWith(
          motor1Rpm: value * 27.5,
        );
        break;

      case "RPM_R":
        MavlinkData.boatEngineTelemetry.value = current.copyWith(
          motor2Rpm: value * 27.5,
        );
        break;
      case "FUEL_L":
        MavlinkData.boatEngineTelemetry.value = current.copyWith(
          motor1FuelPercent: value,
        );
        break;
      case "FUEL_R":
        MavlinkData.boatEngineTelemetry.value = current.copyWith(
          motor2FuelPercent: value,
        );
        break;

      default:
        break;
    }
  }
}

class _PendingTorpedoLaunch {
  final int torpedoId;
  final double startDelay;
  final double duration;

  const _PendingTorpedoLaunch({
    required this.torpedoId,
    required this.startDelay,
    required this.duration,
  });
}
