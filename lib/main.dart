import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vibration/vibration.dart';
import 'package:flutter/services.dart';
import 'background_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initBackgroundService();
  runApp(HuanzaiMaApp());
}

class HuanzaiMaApp extends StatelessWidget {
  const HuanzaiMaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Safe5',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: Color(0xFF1976D2),
        scaffoldBackgroundColor: Color(0xFF000000),
      ),
      home: GuardDashboard(),
    );
  }
}

class GuardDashboard extends StatefulWidget {
  const GuardDashboard({super.key});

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
  final AudioRecorder _recorder = AudioRecorder();
  static const MethodChannel _platform = MethodChannel('com.fengyaming.huanzaima/telephony');
  static const MethodChannel _debugChannel = MethodChannel('com.fengyaming.huanzaima/debug');
  bool _isCameraRecording = false;
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _backendController = TextEditingController();
  final TextEditingController _customDurationController = TextEditingController();
  String _emergencyPhone = '';
  String _emergencyEmail = '';
  String _backendUrl = '';
  String? _lastKnownLocation;
  String? _lastRecordedPath;
  Timer? _followUpTimer;
  bool _isRecording = false;
  bool _isLocating = false;

  @override
  void initState() {
    super.initState();
    _loadContact();
    // 调试通道：允许原生通过 method call 触发紧急流程（用于自动化测试/调试）
    _debugChannel.setMethodCallHandler((call) async {
      if (call.method == 'triggerEmergency') {
        if (mounted) {
          _enterEmergencyMode();
        }
        return true;
      }
      return null;
    });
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

  @override
  void dispose() {
    _timer?.cancel();
    _followUpTimer?.cancel();
    _cameraController?.dispose();
    _phoneController.dispose();
    _customDurationController.dispose();
    super.dispose();
  }

  Future<void> _loadContact() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _emergencyPhone = prefs.getString('emergency_phone') ?? '';
      _phoneController.text = _emergencyPhone;
      _emergencyEmail = prefs.getString('emergency_email') ?? '';
      _emailController.text = _emergencyEmail;
      _backendUrl = prefs.getString('backend_url') ?? '';
      _backendController.text = _backendUrl;
    });
  }

  Future<void> _saveContact({required String phone}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('emergency_phone', phone);
    setState(() {
      _emergencyPhone = phone;
      _phoneController.text = phone;
    });
  }

  Future<void> _saveEmailAndBackend({required String email, required String backend}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('emergency_email', email);
    await prefs.setString('backend_url', backend);
    setState(() {
      _emergencyEmail = email;
      _emailController.text = email;
      _backendUrl = backend;
      _backendController.text = backend;
    });
  }

  void _startGuard(String scenario, int baseMinutes) {
    if (_emergencyPhone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('请先设置紧急联系人电话')),
      );
      _openContactDialog();
      return;
    }
    setState(() {
      _isActive = true;
      _currentScenario = scenario;
      _secondsRemaining = baseMinutes * 60;
    });
    if (Platform.isAndroid) {
      // Android 13+ 需要通知权限以显示前台服务通知
      Permission.notification.request();
    }
    // 启动前台保活服务，防止退到后台后被系统回收
    startGuardService(
      title: 'Safe5 守护',
      content: '后台守护进行中：$scenario',
    );
    _beginRecordingForEvidence();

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
    _followUpTimer?.cancel();
    setState(() {
      _isEmergency = true;
    });
    // 更新通知文案，提示紧急处理
    updateGuardService(title: 'Safe5 紧急', content: '紧急模式中：准备上报并拨号');
    _vibrateAlert();
    // 显示对话框并在 5 分钟后执行上报与拨号/短信（用户可在对话框中确认安全以取消）
    _showEmergencyDialog();
    _followUpTimer = Timer(Duration(minutes: 5), () {
      if (mounted && _isEmergency) {
        _enterEmergencyAsync();
      }
    });
  }

  Future<void> _enterEmergencyAsync() async {
    await _getLocation();
    // 先采集本地证据并保存
    await _collectAndSendEvidence();

    // 若配置了后端与邮箱，则尝试将证据与通知通过后端代发
    final loc = _lastKnownLocation ?? '未知位置';
    final msg = '您的好友有危险，目前定位为 $loc ，请尽快联系！';
    try {
      await _postAlerts(subject: '紧急通知：可能的危险', message: msg);
    } catch (e) {
      print('[debug] post alerts error: $e');
    }

    // 继续短信与拨号回退行为
    await _sendSmsToEmergency(message: msg);
    await _callEmergencyContact();
    _showEmergencyDialog();
  }
  void _startFollowUpActions() {
    // 保留占位，原先5分钟上报逻辑改为立即拨号与短信
    _followUpTimer = Timer(Duration(minutes: 5), () {});
  }

  Future<void> _collectAndSendEvidence() async {
    // 仍采集本地证据（录音/视频）供本地/服务器后续使用
    final audioPath = await _ensureRecordingStopped();
    String? videoPath;
    if (_isCameraRecording) {
      // stop camera recording and save
      try {
        final file = await _cameraController?.stopVideoRecording();
        _isCameraRecording = false;
        if (file != null) {
          final dir = await getTemporaryDirectory();
          final path = '${dir.path}/emergency_${DateTime.now().millisecondsSinceEpoch}.mp4';
          final saved = await File(file.path).copy(path);
          videoPath = saved.path;
        }
      } catch (e) {
        print('[debug] stop camera recording error: $e');
      }
    } else {
      videoPath = await _captureShortVideo();
    }
    print('[debug] collected evidence audio=$audioPath video=$videoPath');
    // 保存到持久目录，供用户查看/分享
    await _saveEvidenceToDevice(audioPath: audioPath, videoPath: videoPath);
  }

  Future<void> _vibrateAlert() async {
    if (await Vibration.hasVibrator() ?? false) {
      Vibration.vibrate(pattern: [0, 700, 300, 700]);
    }
  }

  Future<void> _showEmergencyDialog() async {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        title: Text('紧急提醒'),
        content: Text('已进入紧急模式，我们将在5分钟内上报录音/视频并拨打联系人电话。'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              _cancelGuard();
            },
            child: Text('我安全了'),
          ),
        ],
      ),
    );
  }

  // 不再通过邮件发送紧急证据；提供发送短信的接口
  Future<void> _sendSmsToEmergency({required String message}) async {
    if (_emergencyPhone.isEmpty) return;
    try {
      if (Platform.isAndroid) {
        try {
          await _platform.invokeMethod('sendSms', {'phone': _emergencyPhone, 'message': message});
          return;
        } catch (e) {
          print('[debug] platform sendSms error: $e');
          // 继续到回退方案
        }
      }
      // 回退：使用 sms: URI 打开短信应用（非静默）
      final uri = Uri(scheme: 'sms', path: _emergencyPhone, queryParameters: {'body': message});
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (e) {
      print('[debug] send sms error: $e');
    }
  }

  Future<void> _callEmergencyContact() async {
    try {
      if (Platform.isAndroid) {
        final status = await Permission.phone.request();
        if (status.isGranted) {
          try {
            await _platform.invokeMethod('call', {'phone': _emergencyPhone});
            return;
          } catch (e) {
            print('[debug] platform call error: $e');
          }
        }
      }
      final telUri = Uri(scheme: 'tel', path: _emergencyPhone);
      if (await canLaunchUrl(telUri)) await launchUrl(telUri);
    } catch (e) {
      print('[debug] call error: $e');
    }
  }

  // 直接拨号任意号码（用于底部 110 按钮）
  Future<void> _callNumber(String phone) async {
    try {
      // 先清理并提取第一个有效号码，避免传入多个号码导致系统弹出选择
      final cleaned = _extractFirstPhone(phone);
      if (cleaned.isEmpty) return;
      if (Platform.isAndroid) {
        final status = await Permission.phone.request();
        if (status.isGranted) {
          try {
            print('[debug] dialing via platform: $cleaned');
            await _platform.invokeMethod('call', {'phone': cleaned});
            return;
          } catch (e) {
            print('[debug] platform call error: $e');
          }
        }
      }
      print('[debug] dialing via tel: $cleaned');
      final telUri = Uri(scheme: 'tel', path: cleaned);
      if (await canLaunchUrl(telUri)) await launchUrl(telUri);
    } catch (e) {
      print('[debug] call error: $e');
    }
  }

  String _extractFirstPhone(String raw) {
    if (raw.trim().isEmpty) return '';
    // 常见分隔符：逗号、分号、斜杠、空格
    final parts = raw.split(RegExp(r'[;,/\s]+'));
    for (final p in parts) {
      final s = p.replaceAll(RegExp(r'[^0-9+]'), '');
      if (s.length >= 5) return s; // 简单阈值，排除短号
    }
    // 回退：移除非数字并返回
    final fallback = raw.replaceAll(RegExp(r'[^0-9+]'), '');
    return fallback;
  }

  Future<String?> _ensureRecordingStopped() async {
    try {
      final isRec = await _recorder.isRecording();
      if (isRec) {
        _lastRecordedPath = await _recorder.stop();
        _isRecording = false;
      }
      return _lastRecordedPath;
    } catch (_) {
      return _lastRecordedPath;
    }
  }

  Future<void> _beginRecordingForEvidence() async {
    try {
      if (_isRecording) return;
      if (!await _recorder.hasPermission()) return;
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/evidence_${DateTime.now().millisecondsSinceEpoch}.m4a';
      const cfg = RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1);
      await _recorder.start(cfg, path: path);
      _lastRecordedPath = path;
      _isRecording = true;
      print('[debug] evidence recording started -> $path');
    } catch (e) {
      print('[debug] begin recording error: $e');
    }
  }

  Future<String?> _captureShortVideo() async {
    try {
      if (_cameraController == null || !_cameraController!.value.isInitialized) {
        await _initCamera();
      }
      if (!(_cameraController?.value.isInitialized ?? false)) return null;
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/emergency_${DateTime.now().millisecondsSinceEpoch}.mp4';
      await _cameraController!.startVideoRecording();
      await Future.delayed(Duration(seconds: 10));
      final file = await _cameraController!.stopVideoRecording();
      final saved = await File(file.path).copy(path);
      return saved.path;
    } catch (_) {
      return null;
    }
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
        // 优先选择前置摄像头，如无则回退到第一个可用摄像头
        CameraDescription selected;
        try {
          selected = _cameras!.firstWhere((c) => c.lensDirection == CameraLensDirection.front);
        } catch (e) {
          selected = _cameras!.first;
        }
        _cameraController = CameraController(selected, ResolutionPreset.low);
        await _cameraController!.initialize();
        print('[debug] camera initialized: ${selected.name}');
      } else {
        print('[debug] no cameras found');
      }
    } catch (e) {
      print('[debug] camera init error: $e');
    }
  }

  Future<void> _toggleCameraRecording() async {
    try {
      if (_cameraController == null || !(_cameraController?.value.isInitialized ?? false)) {
        await _initCamera();
      }
      if (!(_cameraController?.value.isInitialized ?? false)) return;
      if (!_isCameraRecording) {
        await _cameraController!.startVideoRecording();
        setState(() {
          _isCameraRecording = true;
        });
        print('[debug] camera recording started');
      } else {
        final file = await _cameraController!.stopVideoRecording();
        setState(() {
          _isCameraRecording = false;
        });
        final dir = await getTemporaryDirectory();
        final path = '${dir.path}/emergency_${DateTime.now().millisecondsSinceEpoch}.mp4';
        final saved = await File(file.path).copy(path);
        await _saveEvidenceToDevice(videoPath: saved.path);
        print('[debug] camera recording stopped & saved: ${saved.path}');
            }
    } catch (e) {
      print('[debug] toggle camera error: $e');
    }
  }

  Future<void> _toggleRecording() async {
    try {
      if (!_isRecording) {
        await _startRecording();
        setState(() {
          _isRecording = true;
        });
        print('[debug] recording toggled: started');
      } else {
        await _stopRecording();
        setState(() {
          _isRecording = false;
        });
        print('[debug] recording toggled: stopped');
      }
    } catch (e) {
      print('[debug] toggle recording error: $e');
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
      const cfg = RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1);
      await _recorder.start(cfg, path: path);
      print('[debug] recording started -> $path');
    } catch (e) {
      print('[debug] start recording error: $e');
    }
  }

  Future<void> _stopRecording() async {
    try {
      final String? path = await _recorder.stop();
      print('[debug] recording stopped, file: $path');
      if (path != null && path.isNotEmpty) {
        await _saveEvidenceToDevice(audioPath: path);
      }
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
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('定位权限被永久拒绝，请到设置中允许定位')));
        }
        return;
      }

      // 尽快显示缓存的定位（若有），然后并行获取最新定位（带超时）并更新
      setState(() {
        _isLocating = true;
      });

      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          final cached = '${last.latitude.toStringAsFixed(6)},${last.longitude.toStringAsFixed(6)}';
          setState(() {
            _lastKnownLocation = cached;
          });
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('快速定位(缓存)：$cached')));
        }
      } catch (e) {
        print('[debug] getLastKnownPosition error: $e');
      }

      // 尝试获取实时定位，若超时则保留缓存显示
      try {
        final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.best)
            .timeout(Duration(seconds: 5));
        final locText = '${pos.latitude.toStringAsFixed(6)},${pos.longitude.toStringAsFixed(6)}';
        setState(() {
          _lastKnownLocation = locText;
        });
        print('[debug] location: $locText');
        await _saveLocationToEvidence(pos);
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('定位已保存：$locText')));
      } on TimeoutException catch (_) {
        print('[debug] get location timed out, keeping cached location');
      }
    } catch (e) {
      print('[debug] get location error: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('获取定位失败: $e')));
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  Future<void> _saveLocationToEvidence(Position pos) async {
    try {
      final dir = await _getSavedEvidenceDir();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File('${dir.path}/location_$ts.txt');
      final content = 'timestamp: ${DateTime.now().toIso8601String()}\nlatitude: ${pos.latitude}\nlongitude: ${pos.longitude}\n';
      await file.writeAsString(content);
      print('[debug] saved location to ${file.path}');
    } catch (e) {
      print('[debug] save location error: $e');
    }
  }

  Future<Directory> _getSavedEvidenceDir() async {
    Directory base;
    if (Platform.isAndroid) {
      final dirs = await getExternalStorageDirectories(type: StorageDirectory.documents);
      base = (dirs != null && dirs.isNotEmpty) ? dirs.first : await getApplicationDocumentsDirectory();
    } else {
      base = await getApplicationDocumentsDirectory();
    }
    final dir = Directory('${base.path}/HuanzaiMaEvidence');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _saveEvidenceToDevice({String? audioPath, String? videoPath}) async {
    try {
      final dir = await _getSavedEvidenceDir();
      final saved = <String>[];
      if (audioPath != null && audioPath.isNotEmpty) {
        final src = File(audioPath);
        if (await src.exists()) {
          final dest = File('${dir.path}/audio_${DateTime.now().millisecondsSinceEpoch}${_extension(audioPath)}');
          await src.copy(dest.path);
          saved.add(dest.path);
        }
      }
      if (videoPath != null && videoPath.isNotEmpty) {
        final src = File(videoPath);
        if (await src.exists()) {
          final dest = File('${dir.path}/video_${DateTime.now().millisecondsSinceEpoch}${_extension(videoPath)}');
          await src.copy(dest.path);
          saved.add(dest.path);
        }
      }
      if (saved.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('证据已保存: ${saved.length} 个文件')));
      }
    } catch (e) {
      print('[debug] save evidence error: $e');
    }
  }

  Future<void> _postAlerts({required String subject, required String message}) async {
    if (_backendUrl.trim().isEmpty) {
      print('[debug] no backend configured, skipping postAlerts');
      return;
    }
    if (_emergencyEmail.trim().isEmpty) {
      print('[debug] no emergency email configured, skipping postAlerts');
      return;
    }
    try {
      final dir = await _getSavedEvidenceDir();
      final files = dir.existsSync() ? dir.listSync().whereType<File>().toList() : <File>[];
      // sort by modified time desc
      files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      final pick = files.take(6).toList();
      final attachments = <Map<String, dynamic>>[];
      for (final f in pick) {
        try {
          final bytes = await f.readAsBytes();
          final content = base64Encode(bytes);
          final name = f.path.split('/').last;
          String mime = 'application/octet-stream';
          final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
          if (ext == 'mp4') mime = 'video/mp4';
          if (ext == 'm4a' || ext == 'mp3') mime = 'audio/m4a';
          if (ext == 'txt') mime = 'text/plain';
          attachments.add({'filename': name, 'content': content, 'mimetype': mime});
        } catch (e) {
          print('[debug] read attachment error: $e');
        }
      }

      final uri = Uri.parse(_backendUrl.endsWith('/') ? '${_backendUrl}alerts' : '$_backendUrl/alerts');
      final body = jsonEncode({
        'to': _emergencyEmail,
        'subject': subject,
        'message': message,
        'attachments': attachments,
      });
      final resp = await http.post(uri, headers: {'Content-Type': 'application/json'}, body: body).timeout(Duration(seconds: 15));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        print('[debug] postAlerts success: ${resp.body}');
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已通过后端发送紧急通知')));
      } else {
        print('[debug] postAlerts failed: ${resp.statusCode} ${resp.body}');
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('后端通知失败: ${resp.statusCode}')));
      }
    } catch (e) {
      print('[debug] postAlerts exception: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('后端通知异常')));
    }
  }

  String _extension(String path) {
    final idx = path.lastIndexOf('.');
    return idx >= 0 ? path.substring(idx) : '';
  }

  Future<void> _openSavedEvidencePage() async {
    final dir = await _getSavedEvidenceDir();
    List<File> files = dir.existsSync() ? dir.listSync().whereType<File>().toList() : <File>[];
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) {
      return StatefulBuilder(builder: (ctx, setState) {
        return Scaffold(
          appBar: AppBar(
            title: Text('已保存证据'),
            actions: [
              if (files.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: ctx,
                      builder: (dctx) => AlertDialog(
                        title: Text('确认清空'),
                        content: Text('确定要删除所有证据文件吗？此操作不可恢复。'),
                        actions: [
                          TextButton(onPressed: () => Navigator.of(dctx).pop(false), child: Text('取消')),
                          TextButton(onPressed: () => Navigator.of(dctx).pop(true), child: Text('清空')),
                        ],
                      ),
                    );
                    if (ok == true) {
                      try {
                        for (final f in List<File>.from(files)) {
                          if (await f.exists()) await f.delete();
                        }
                        files.clear();
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已清空所有证据')));
                      } catch (e) {
                        print('[debug] clear evidence error: $e');
                      }
                    }
                  },
                  child: Text('一键清除', style: TextStyle(color: Colors.white)),
                ),
            ],
          ),
          body: files.isEmpty
              ? Center(child: Text('暂无已保存的证据'))
              : ListView.builder(
                  itemCount: files.length,
                  itemBuilder: (ctx2, i) {
                    final f = files[i];
                    final name = f.path.split('/').last;
                    return ListTile(
                      title: Text(name),
                      subtitle: Text('${(f.lengthSync() / 1024).toStringAsFixed(1)} KB'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          icon: Icon(Icons.delete),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: ctx2,
                              builder: (dctx) => AlertDialog(
                                title: Text('删除证据'),
                                content: Text('确定删除 $name ?'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.of(dctx).pop(false), child: Text('取消')),
                                  TextButton(onPressed: () => Navigator.of(dctx).pop(true), child: Text('删除')),
                                ],
                              ),
                            );
                            if (confirm == true) {
                              try {
                                if (await f.exists()) await f.delete();
                                files.removeAt(i);
                                setState(() {});
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已删除 $name')));
                              } catch (e) {
                                print('[debug] delete file error: $e');
                              }
                            }
                          },
                        ),
                        IconButton(
                          icon: Icon(Icons.share),
                          onPressed: () async {
                            try {
                              await Share.shareXFiles([XFile(f.path)], text: '紧急证据');
                            } catch (e) {
                              print('[debug] share file error: $e');
                            }
                          },
                        ),
                      ]),
                      onTap: () async {
                        try {
                          await Share.shareXFiles([XFile(f.path)], text: '查看/保存证据');
                        } catch (e) {
                          print('[debug] open file error: $e');
                        }
                      },
                    );
                  },
                ),
        );
      });
    }));
  }

  void _cancelGuard() {
    _timer?.cancel();
    _followUpTimer?.cancel();
    setState(() {
      _isActive = false;
      _isEmergency = false;
    });
    // 停止前台服务
    stopGuardService();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("还在吗"),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.folder_open, color: Colors.white),
            onPressed: _openSavedEvidencePage,
            tooltip: '查看已保存记录',
          ),
          IconButton(
            icon: const Icon(Icons.settings, color: Colors.white),
            onPressed: _openContactDialog,
            tooltip: '设置紧急联系人',
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 30, vertical: 12),
          child: LayoutBuilder(builder: (context, constraints) {
            final availHeight = constraints.maxHeight;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: availHeight),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(height: 6),
                    // 将原本的 Expanded 改为在父约束下自适应显示，
                    // 当内容高度小于可用高度时填满；当内容超出时允许滚动。
                    _isActive ? _buildMonitoringUI() : _buildStartUI(),
                    // 留出与底部按钮相同的高度，避免底部按钮遮挡页面内容
                    // bottom bar 的实际占用 = top padding(16) + button height(60) + bottom internal padding(16) + viewPadding.bottom => 92 + viewPadding.bottom
                    SizedBox(height: MediaQuery.of(context).viewPadding.bottom + 92),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
      bottomNavigationBar: Container(
        color: Colors.transparent,
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewPadding.bottom + 16),
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: Colors.redAccent,
            minimumSize: Size(double.infinity, 60),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: () async {
            if (_emergencyPhone.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('未设置紧急联系人，请先设置')));
              _openContactDialog();
              return;
            }
            // iOS: 通过短信通知紧急联系人（系统会打开 Messages，无法静默发送）
            // Android: 直接拨打电话
            if (Platform.isIOS) {
              final loc = _lastKnownLocation ?? '未知位置';
              final msg = '我的好友处于紧急情况，请尽快联系。位置：$loc';
              await _sendSmsToEmergency(message: msg);
            } else {
              await _callNumber(_emergencyPhone);
            }
          },
          child: Text('拨打紧急联系人电话', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }

  Widget _buildStartUI() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.shield_outlined, size: 80, color: Colors.redAccent),
        SizedBox(height: 12),
        Text("选择守护场景", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        SizedBox(height: 12),
        if (_emergencyPhone.isEmpty)
          Text(
            '请先设置紧急联系人电话',
            style: TextStyle(color: Colors.white70, fontSize: 14),
            textAlign: TextAlign.center,
          ),
        SizedBox(height: 12),
        if (_emergencyPhone.isEmpty) _contactSummaryCard(),
        if (_lastKnownLocation != null)
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Row(
              children: [
                Expanded(child: Text('上次定位：$_lastKnownLocation', style: TextStyle(color: Colors.white70))),
                if (_isLocating) SizedBox(width: 8),
                if (_isLocating) SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
          )
        else if (_isLocating)
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Row(
              children: [
                Expanded(child: Text('正在定位...', style: TextStyle(color: Colors.white70))),
                SizedBox(width: 8),
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ],
            ),
          ),
        SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _customDurationController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  hintText: '自定义时长（分钟）',
                  filled: true,
                  fillColor: Colors.white12,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),
            SizedBox(width: 10),
            ElevatedButton(
              onPressed: () {
                final text = _customDurationController.text.trim();
                if (text.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('请输入分钟数')));
                  return;
                }
                final mins = int.tryParse(text);
                if (mins == null || mins <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('请输入有效的正整数分钟数')));
                  return;
                }
                _startGuard('自定义守护', mins);
              },
              child: Text('开始'),
            ),
          ],
        ),
        SizedBox(height: 12),
        _scenarioButton("深夜打车 (预估20min)", 20),
        _scenarioButton("独自走夜路 (预估10min)", 10),
        _scenarioButton("陌生人会面 (预估60min)", 60),
        if (kDebugMode)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          minimumSize: Size(double.infinity, 64),
                          backgroundColor: Colors.white12,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async { await _toggleCameraRecording(); },
                        child: Text(_isCameraRecording ? '关闭摄像头' : '启动摄像头'),
                      ),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          minimumSize: Size(double.infinity, 64),
                          backgroundColor: Colors.white12,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async { await _toggleRecording(); },
                        child: Text(_isRecording ? '停止录音' : '开始录音'),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          minimumSize: Size(double.infinity, 64),
                          backgroundColor: Colors.white12,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _getLocation,
                        child: Text('获取定位'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _scenarioButton(String title, int mins) {
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: ElevatedButton(
            style: ElevatedButton.styleFrom(
            minimumSize: Size(double.infinity, 64),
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
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(_isEmergency ? "⚠️ 紧急干预中" : "⚡ 智能守护中", 
             style: TextStyle(color: _isEmergency ? Colors.red : Colors.green, fontSize: 18)),
        SizedBox(height: 16),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: 140),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text("${(_secondsRemaining ~/ 60)}:${(_secondsRemaining % 60).toString().padLeft(2, '0')}",
                 style: TextStyle(fontSize: 64, fontWeight: FontWeight.w200)),
          ),
        ),
        SizedBox(height: 8),
        Text("当前场景: $_currentScenario", style: TextStyle(color: Colors.white70)),
        SizedBox(height: 24),
        _contactSummaryCard(),
        SizedBox(height: 32),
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

  Widget _contactSummaryCard() {
    return Container(
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('紧急联系人', style: TextStyle(fontWeight: FontWeight.bold)),
              TextButton(
                onPressed: _openContactDialog,
                child: Text('设置'),
              ),
            ],
          ),
          Text('电话: ${_emergencyPhone.isEmpty ? '未设置' : _emergencyPhone}'),
        ],
      ),
    );
  }

  Future<void> _openContactDialog() async {
    _phoneController.text = _emergencyPhone;
    _emailController.text = _emergencyEmail;
    _backendController.text = _backendUrl;
    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text('设置紧急联系人'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: '手机号'),
              ),
              SizedBox(height: 8),
              TextField(
                controller: _emailController,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(labelText: '紧急联系人邮箱 (用于后端代发)'),
              ),
              SizedBox(height: 8),
              TextField(
                controller: _backendController,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(labelText: '后端地址 (例如 https://api.example.com)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('取消'),
            ),
            TextButton(
              onPressed: () {
                _confirmContact();
                // 保存 email 和 backend
                _saveEmailAndBackend(email: _emailController.text.trim(), backend: _backendController.text.trim());
                Navigator.of(ctx).pop();
              },
              child: Text('保存'),
            ),
          ],
        );
      },
    );
  }

  void _confirmContact() {
    final phone = _phoneController.text.trim();
    if (phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('请填写紧急联系人电话')),
      );
      return;
    }
    _saveContact(phone: phone);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('紧急联系人已保存')),
    );
  }
}
