import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'sleep_page.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:camera/camera.dart';
import 'package:record/record.dart';
import 'package:geolocator/geolocator.dart';

void main() => runApp(SafetyGuardPro());

class SafetyGuardPro extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: Color(0xFFE53935),
        scaffoldBackgroundColor: Color(0xFF121212),
      ),
      home: GuardDashboard(),
    );
  }
}

class GuardDashboard extends StatefulWidget {
  @override
  _GuardDashboardState createState() => _GuardDashboardState();
}

class _GuardDashboardState extends State<GuardDashboard> {
  // 状态控制
  bool _isActive = false;
  bool _isEmergency = false;
  
  // 核心数据
  int _secondsRemaining = 0;
  Timer? _timer;
  String _currentScenario = "未知场景";
  CameraController? _cameraController;
  List<CameraDescription>? _cameras;
  final Record _recorder = Record();

  @override
  void initState() {
    super.initState();
    try {
      final String? auto = Platform.environment['AUTO_START_EMERGENCY'];
      if (auto == '1' && !kIsWeb) {
        Future.delayed(Duration(seconds: 2), () {
          if (mounted) {
            print('[debug] AUTO_START_EMERGENCY triggered');
            _enterEmergencyMode();
          }
        });
      }
    } catch (_) {}
  }

  void _startGuard(String scenario, int baseMinutes) {
    setState(() {
      _isActive = true;
      _currentScenario = scenario;
      _secondsRemaining = (baseMinutes + 10) * 60; 
    });

    _timer = Timer.periodic(Duration(seconds: 1), (timer) {
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        _enterEmergencyMode();
      }
    });
  }

  void _enterEmergencyMode() {
    _timer?.cancel();
    setState(() {
      _isEmergency = true;
    });
    print("【系统干预】正在向紧急联系人发送实时轨迹链接...");
  }

  // Debug helpers for native behaviors
  Future<void> _requestPermissions() async {
    try {
      final Map<Permission, PermissionStatus> statuses = await [
        Permission.camera,
        Permission.microphone,
        Permission.location,
      ].request();
      print('[debug] permission statuses: $statuses');
    } catch (e) {
      print('[debug] permission request error: $e');
    }
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras != null && _cameras!.isNotEmpty) {
        _cameraController = CameraController(_cameras!.first, ResolutionPreset.low);
        await _cameraController!.initialize();
        print('[debug] camera initialized: ${_cameras!.first.name}');
      } else {
        print('[debug] no cameras found');
      }
    } catch (e) {
      print('[debug] camera init error: $e');
    }
  }

  Future<void> _startRecording() async {
    try {
      final bool hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        print('[debug] recorder has no permission');
        return;
      }
      final String path = '${Directory.systemTemp.path}/flutter_emergency_record.m4a';
      await _recorder.start(path: path, encoder: AudioEncoder.aacLc);
      print('[debug] recording started -> $path');
    } catch (e) {
      print('[debug] start recording error: $e');
    }
  }

  Future<void> _stopRecording() async {
    try {
      final String? path = await _recorder.stop();
      print('[debug] recording stopped, file: $path');
    } catch (e) {
      print('[debug] stop recording error: $e');
    }
  }

  Future<void> _getLocation() async {
    try {
      LocationPermission p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (p == LocationPermission.deniedForever) {
        print('[debug] location denied forever');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.best);
      print('[debug] location: ${pos.latitude}, ${pos.longitude}');
    } catch (e) {
      print('[debug] get location error: $e');
    }
  }

  void _cancelGuard() {
    _timer?.cancel();
    setState(() {
      _isActive = false;
      _isEmergency = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("SafetyGuardPro"),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          TextButton.icon(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SleepPage()),
              );
            },
            icon: const Icon(Icons.nights_stay_outlined, color: Colors.white),
            label: const Text(
              '睡了吗',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
      body: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: 30),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!_isActive) _buildStartUI() else _buildMonitoringUI(),
            if (kDebugMode) SizedBox(height: 30),
            if (kDebugMode)
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  ElevatedButton(onPressed: _requestPermissions, child: Text('请求权限')),
                  ElevatedButton(onPressed: _initCamera, child: Text('初始化摄像头')),
                  ElevatedButton(onPressed: _startRecording, child: Text('开始录音')),
                  ElevatedButton(onPressed: _stopRecording, child: Text('停止录音')),
                  ElevatedButton(onPressed: _getLocation, child: Text('获取定位')),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStartUI() {
    return Column(
      children: [
        Icon(Icons.shield_outlined, size: 80, color: Colors.redAccent),
        SizedBox(height: 20),
        Text("选择守护场景", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        SizedBox(height: 40),
        _scenarioButton("深夜打车 (预估20min)", 20),
        _scenarioButton("独自走夜路 (预估10min)", 10),
        _scenarioButton("陌生人会面 (预估60min)", 60),
      ],
    );
  }

  Widget _scenarioButton(String title, int mins) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          minimumSize: Size(double.infinity, 60),
          backgroundColor: Colors.white10,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        ),
        onPressed: () => _startGuard(title, mins),
        child: Text(title),
      ),
    );
  }

  Widget _buildMonitoringUI() {
    return Column(
      children: [
        Text(_isEmergency ? "⚠️ 紧急干预中" : "⚡ 智能守护中", 
             style: TextStyle(color: _isEmergency ? Colors.red : Colors.green, fontSize: 18)),
        SizedBox(height: 20),
        Text("${(_secondsRemaining ~/ 60)}:${(_secondsRemaining % 60).toString().padLeft(2, '0')}",
             style: TextStyle(fontSize: 70, fontWeight: FontWeight.w200)),
        SizedBox(height: 10),
        Text("当前场景: $_currentScenario", style: TextStyle(color: Colors.white54)),
        SizedBox(height: 60),
        if (!_isEmergency)
          ElevatedButton(
            onPressed: _cancelGuard,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blueAccent,
              padding: EdgeInsets.symmetric(horizontal: 50, vertical: 20),
              shape: StadiumBorder()
            ),
            child: Text("确认安全", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ),
      ],
    );
  }
}
