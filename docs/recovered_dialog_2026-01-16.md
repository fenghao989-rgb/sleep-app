# Recovered Conversation (2026-01-16)

Below is the content you attached for recovery:

```
flutter create safety_app
import 'package:flutter/material.dart';
import 'dart:async';

void main() => runApp(SafetyGuardPro());

class SafetyGuardPro extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,        cd ~
        brew list --cask | grep -i temurin
                storePassword=fenghao989
        keyPassword=fenghao989
        keyAlias=upload
        storeFile=android/app/release.keystore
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

  // 1. 启动守护：模拟根据场景计算时间 (ETA + Buffer)
  void _startGuard(String scenario, int baseMinutes) {
    setState(() {
      _isActive = true;
      _currentScenario = scenario;
      // 模拟公式: T = ETA + 10min 缓冲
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

  // 2. 紧急模式：倒计时结束未确认
  void _enterEmergencyMode() {
    _timer?.cancel();
    setState(() {
      _isEmergency = true;
    });
    // TODO: 这里触发后台静默拍照、开启录音、发送GPS到云端
    print("【系统干预】正在向紧急联系人发送实时轨迹链接...");
  }

  // 3. 安全撤销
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
      body: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: 30),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!_isActive) _buildStartUI() else _buildMonitoringUI(),
          ],
        ),
      ),
    );
  }

  // 初始界面：选择场景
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

  // 守护中/预警界面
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
```
