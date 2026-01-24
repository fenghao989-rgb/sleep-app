import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:vibration/vibration.dart';
import 'dart:io' as io;
import 'package:share_plus/share_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'background_service.dart';
import 'privacy_policy.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initBackgroundService();
  await EasyLocalization.ensureInitialized();
  runApp(
    EasyLocalization(
      supportedLocales: const [
        Locale('en'),
        Locale('zh'),
        Locale('zh', 'HK'),
        Locale('zh', 'TW'),
        Locale('es'),
        Locale('fr'),
        Locale('de'),
        Locale('ja'),
        Locale('ko'),
        Locale('ru'),
        Locale('pt'),
        Locale('th'),
        Locale('ar'),
      ],
      path: 'assets/translations',
      fallbackLocale: const Locale('en'),
      startLocale: const Locale('en'),
      child: const SafetyGuardApp(),
    ),
  );
}

class SafetyGuardApp extends StatelessWidget {
  const SafetyGuardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: context.locale,
      supportedLocales: context.supportedLocales,
      localizationsDelegates: context.localizationDelegates,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: const Color(0xFFE53935),
        scaffoldBackgroundColor: const Color(0xFF121212),
        // Allow system fallbacks so CJK/Arabic characters render correctly.
        fontFamily: null,
        fontFamilyFallback: const ['Roboto', 'Noto Sans', 'Noto Sans CJK SC', 'Noto Sans CJK TC', 'Noto Sans JP', 'Noto Sans KR', 'Noto Naskh Arabic'],
      ),
      home: const GuardDashboard(),
    );
  }
}

class GuardDashboard extends StatefulWidget {
  const GuardDashboard({super.key});

  @override
  State<GuardDashboard> createState() => _GuardDashboardState();
}

class _GuardDashboardState extends State<GuardDashboard> {
  bool _isActive = false;
  bool _isEmergency = false;
  int _secondsRemaining = 0;
  Timer? _timer;
  String _currentScenario = '';

  CameraController? _cameraController;
  List<CameraDescription>? _cameras;
  final AudioRecorder _recorder = AudioRecorder();
  bool _isRecording = false;
  String? _lastKnownLocation;
  String _localPoliceNumber = '110';
  bool _isCollectingEvidence = false;
  bool _isLocating = false;

  int _customMinutes = 10;
  int _graceSecondsRemaining = 0;
  Timer? _graceTimer;

  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _customMinutesController = TextEditingController(text: '10');
  String _emergencyPhone = '';

  static const MethodChannel _platform = MethodChannel('com.fengyaming.huanzaima/telephony');

  @override
  void initState() {
    super.initState();
    // 先确保语言偏好选择（默认英语），随后加载联系人。
    _ensureLanguagePreference().then((_) {
      _loadContact().then((_) {
        if (_emergencyPhone.isEmpty && mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _openContactDialog());
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _graceTimer?.cancel();
    _cameraController?.dispose();
    _phoneController.dispose();
    _customMinutesController.dispose();
    super.dispose();
  }

  Future<void> _loadContact() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _emergencyPhone = prefs.getString('emergency_phone') ?? '';
      _phoneController.text = _emergencyPhone;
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

  Future<void> _startGuard(String scenario, int baseMinutes) async {
    if (!_ensureContact()) return;
    await _beginRecordingForEvidence();
    if (Platform.isAndroid) {
      // Android 13+ 需要通知权限以展示前台服务通知
      Permission.notification.request();
    }

    _timer?.cancel();
    _graceTimer?.cancel();
    setState(() {
      _isActive = true;
      _isEmergency = false;
      _currentScenario = scenario;
      _secondsRemaining = baseMinutes * 60;
      _graceSecondsRemaining = 0;
    });

    // 异步获取定位，不阻塞倒计时启动
    unawaited(_getLocation());

    // 启动前台保活服务，确保后台不被系统杀掉
    startGuardService(
      title: 'app_name'.tr(),
      content: 'guard_running'.tr(args: [scenario]),
      heartbeat: 'guard_heartbeat'.tr(),
    );

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        _enterEmergencyMode();
      }
    });
  }

  void _enterEmergencyMode() {
    _timer?.cancel();
    _graceTimer?.cancel();
    setState(() {
      _isEmergency = true;
      _graceSecondsRemaining = 300; // 5 minutes to acknowledge
    });
    // 更新通知状态为紧急
    updateGuardService(
      title: 'guard_emergency_title'.tr(),
      content: 'guard_emergency_content'.tr(),
      heartbeat: 'guard_heartbeat'.tr(),
    );
    _vibrateAlert();
    _collectAndSaveEvidence();
    _graceTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_graceSecondsRemaining > 0) {
        setState(() => _graceSecondsRemaining--);
      } else {
        t.cancel();
        _callEmergencyContact();
      }
    });
  }

  void _cancelGuard() {
    _timer?.cancel();
    _graceTimer?.cancel();
    setState(() {
      _isActive = false;
      _isEmergency = false;
      _secondsRemaining = 0;
      _currentScenario = '';
      _graceSecondsRemaining = 0;
    });
    // 停止前台保活服务
    stopGuardService();
  }

  bool _ensureContact() {
    if (_emergencyPhone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('contact_required'.tr())),
      );
      _openContactDialog();
      return false;
    }
    return true;
  }

  String _formatCountdown() {
    final minutes = _secondsRemaining ~/ 60;
    final seconds = _secondsRemaining % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String _formatGraceCountdown() {
    final minutes = _graceSecondsRemaining ~/ 60;
    final seconds = _graceSecondsRemaining % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  void _handleLocaleChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: Directionality(
          textDirection: ui.TextDirection.ltr,
          child: AppBar(
            automaticallyImplyLeading: false,
            title: Text('app_name'.tr()),
            actions: [
              IconButton(
                icon: const Icon(Icons.settings),
                tooltip: 'set_contact'.tr(),
                onPressed: _openSettings,
              ),
              IconButton(
                icon: const Icon(Icons.folder_open),
                tooltip: '查看证据',
                onPressed: _openEvidenceViewer,
              ),
              IconButton(
                icon: const Icon(Icons.privacy_tip),
                tooltip: 'privacy_policy'.tr(),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PrivacyPolicyPage()),
                  );
                },
              ),
              _LanguageSwitcher(onLocaleChanged: _handleLocaleChanged),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: !_isActive ? _buildStartUI() : _buildMonitoringUI(),
                ),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, MediaQuery.of(context).viewPadding.bottom + 16),
        child: Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                icon: const Icon(Icons.phone),
                style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () async {
                  if (!_ensureContact()) return;
                  await _callEmergencyContact();
                },
                label: Text('call_emergency'.tr()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton.icon(
                icon: const Icon(Icons.local_police),
                style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: Colors.redAccent),
                onPressed: _callLocalPolice,
                label: Text('call_police'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 语言偏好：首次进入时选择语言（默认英语），持久化到 SharedPreferences。
  final Map<String, Locale> _localeMap = const {
    'English': Locale('en'),
    '中文（简体）': Locale('zh'),
    '中文（香港）': Locale('zh', 'HK'),
    '中文（繁體）': Locale('zh', 'TW'),
    'Español': Locale('es'),
    'Français': Locale('fr'),
    'Deutsch': Locale('de'),
    '日本語': Locale('ja'),
    '한국어': Locale('ko'),
    'Русский': Locale('ru'),
    'Português': Locale('pt'),
    'ไทย': Locale('th'),
    'العربية': Locale('ar'),
  };

  Future<void> _ensureLanguagePreference() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString('preferred_locale_code');
    if (code != null && code.isNotEmpty) {
      // 已设置过语言偏好，直接应用（若与当前不同）。
      try {
        final parsed = _parseLocaleCode(code);
        if (context.locale.languageCode != parsed.languageCode ||
            (context.locale.countryCode ?? '') != (parsed.countryCode ?? '')) {
          await context.setLocale(parsed);
        }
      } catch (_) {}
      return;
    }
    // 首次运行：弹出语言选择，默认英语
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      Locale selected = const Locale('en');
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          return AlertDialog(
            title: const Text('Choose Language'),
            content: SizedBox(
              width: 360,
              child: StatefulBuilder(
                builder: (ctx2, setState) {
                  return ListView(
                    shrinkWrap: true,
                    children: _localeMap.entries.map((e) {
                      return RadioListTile<Locale>(
                        title: Text(e.key),
                        value: e.value,
                        groupValue: selected,
                        onChanged: (v) => setState(() => selected = v ?? selected),
                      );
                    }).toList(),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await context.setLocale(selected);
                  await prefs.setString('preferred_locale_code', _localeCodeString(selected));
                  Navigator.of(ctx).pop();
                },
                child: const Text('OK'),
              )
            ],
          );
        },
      );
    });
  }

  Locale _parseLocaleCode(String code) {
    if (code.contains('_')) {
      final parts = code.split('_');
      return Locale(parts[0], parts.length > 1 ? parts[1] : null);
    }
    if (code.contains('-')) {
      final parts = code.split('-');
      return Locale(parts[0], parts.length > 1 ? parts[1] : null);
    }
    return Locale(code);
  }

  String _localeCodeString(Locale locale) {
    final country = locale.countryCode;
    if (country != null && country.isNotEmpty) {
      return '${locale.languageCode}_$country';
    }
    return locale.languageCode;
  }

  Widget _buildStartUI() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.shield_outlined, size: 80, color: Colors.redAccent),
        const SizedBox(height: 20),
        Text(
          'select_scenario'.tr(),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 16),
        if (_emergencyPhone.isEmpty)
          Text('contact_required'.tr(), style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 12),
        _scenarioButton('scenario_night_ride'.tr(args: ['30']), 30),
        _scenarioButton('scenario_walk_night'.tr(args: ['15']), 15),
        _scenarioButton('scenario_meeting_stranger'.tr(args: ['60']), 60),
        const SizedBox(height: 12),
        if (_emergencyPhone.isEmpty)
          ElevatedButton(
            onPressed: _openContactDialog,
            child: Text('set_contact'.tr()),
          ),
        const SizedBox(height: 12),
        _customDurationSection(),
        const SizedBox(height: 12),
        _evidenceAndLocationRow(),
      ],
    );
  }

  Widget _scenarioButton(String title, int mins) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, 60),
          backgroundColor: Colors.white10,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        ),
        onPressed: () => _startGuard(title, mins),
        child: Text(title),
      ),
    );
  }

  Widget _customDurationSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('custom_duration_label'.tr(), style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _customMinutesController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white10,
                  border: const OutlineInputBorder(),
                  hintText: 'minutes_hint'.tr(),
                ),
                onChanged: (v) {
                  final parsed = int.tryParse(v);
                  if (parsed != null && parsed > 0) {
                    setState(() => _customMinutes = parsed);
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton(
              onPressed: () => _startGuard('custom_guard'.tr(), _customMinutes),
              child: Text('start_guard'.tr()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _evidenceAndLocationRow() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.record_voice_over),
            onPressed: _isCollectingEvidence ? null : _collectAndSaveEvidence,
            label: Text(_isCollectingEvidence ? '处理中…' : 'record_evidence'.tr()),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.my_location),
            onPressed: _isLocating ? null : _getLocation,
            label: Text(_isLocating ? '获取中…' : 'last_location'.tr()),
          ),
        ),
      ],
    );
  }

  Widget _buildMonitoringUI() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _isEmergency ? 'status_emergency'.tr() : 'status_active'.tr(),
          style: TextStyle(
            color: _isEmergency ? Colors.red : Colors.green,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          _formatCountdown(),
          style: const TextStyle(fontSize: 70, fontWeight: FontWeight.w200),
        ),
        if (_isEmergency)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'auto_call_timer'.tr(args: [_formatGraceCountdown()]),
              style: const TextStyle(color: Colors.redAccent),
              textAlign: TextAlign.center,
            ),
          ),
        const SizedBox(height: 10),
        Text(
          '${'current_scenario'.tr()}: ${_currentScenario.isEmpty ? 'unknown_scenario'.tr() : _currentScenario}',
          style: const TextStyle(color: Colors.white54),
        ),
        const SizedBox(height: 12),
        if (_lastKnownLocation != null)
          Text('${'last_location'.tr()}: $_lastKnownLocation', style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 40),
        if (!_isEmergency)
          ElevatedButton(
            onPressed: _cancelGuard,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blueAccent,
              padding: const EdgeInsets.symmetric(horizontal: 50, vertical: 20),
              shape: const StadiumBorder(),
            ),
            child: Text('confirm_safe'.tr()),
          )
        else
          TextButton(
            onPressed: _cancelGuard,
            child: Text('reset_guard'.tr()),
          ),
      ],
    );
  }

  Future<void> _openContactDialog() async {
    _phoneController.text = _emergencyPhone;
    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text('set_contact'.tr()),
          content: TextField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: 'contact_phone'.tr()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('cancel'.tr()),
            ),
            TextButton(
              onPressed: () {
                final phone = _phoneController.text.trim();
                if (phone.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('contact_required'.tr())));
                  return;
                }
                _saveContact(phone: phone);
                Navigator.of(ctx).pop();
              },
              child: Text('save'.tr()),
            ),
          ],
        );
      },
    );
  }

  Future<void> _openSettings() async {
    _phoneController.text = _emergencyPhone;
    _customMinutesController.text = _customMinutes.toString();
    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('app_name'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text('set_contact'.tr(), style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: 'contact_phone'.tr()),
              ),
              const SizedBox(height: 16),
              Text('custom_duration_label'.tr(), style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextField(
                controller: _customMinutesController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: 'minutes_hint'.tr()),
                onChanged: (v) {
                  final parsed = int.tryParse(v);
                  if (parsed != null && parsed > 0) {
                    setState(() => _customMinutes = parsed);
                  }
                },
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  ElevatedButton(
                    onPressed: () {
                      final phone = _phoneController.text.trim();
                      if (phone.isNotEmpty) {
                        _saveContact(phone: phone);
                      }
                      final parsed = int.tryParse(_customMinutesController.text);
                      if (parsed != null && parsed > 0) {
                        setState(() => _customMinutes = parsed);
                      }
                      Navigator.of(ctx).pop();
                    },
                    child: Text('save'.tr()),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text('cancel'.tr()),
                  ),
                ],
              )
            ],
          ),
        );
      },
    );
  }

  Future<void> _collectAndSaveEvidence() async {
    if (_isCollectingEvidence) return;
    setState(() => _isCollectingEvidence = true);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('正在采集证据…')));
    try {
      await _getLocation();
      final audioPath = await _ensureRecordingStopped();
      final videoPath = await _captureShortVideo();
      debugPrint('[evidence] audio=$audioPath video=$videoPath loc=$_lastKnownLocation');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('evidence_saved'.tr())),
        );
      }
    } finally {
      if (mounted) setState(() => _isCollectingEvidence = false);
    }
  }

  Future<io.Directory> _ensureEvidenceDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = io.Directory('${base.path}/evidence');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _openEvidenceViewer() async {
    try {
      final dir = await _ensureEvidenceDir();
      List<io.File> files = dir.existsSync() ? dir.listSync().whereType<io.File>().toList() : <io.File>[];
      files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      final selected = <String>{};
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) {
        return StatefulBuilder(builder: (ctx, setState) {
          Future<void> deleteSelected() async {
            final targets = files.where((f) => selected.contains(f.path)).toList();
            for (final f in targets) {
              try { if (await f.exists()) await f.delete(); } catch (_) {}
            }
            files.removeWhere((f) => selected.contains(f.path));
            selected.clear();
            setState(() {});
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('已删除选中证据')));
          }
          Future<void> clearAll() async {
            final ok = await showDialog<bool>(
              context: ctx,
              builder: (dctx) => AlertDialog(
                title: const Text('确认清空'),
                content: const Text('确定删除所有证据文件？此操作不可恢复。'),
                actions: [
                  TextButton(onPressed: () => Navigator.of(dctx).pop(false), child: const Text('取消')),
                  TextButton(onPressed: () => Navigator.of(dctx).pop(true), child: const Text('清空')),
                ],
              ),
            );
            if (ok == true) {
              for (final f in List<io.File>.from(files)) {
                try { if (await f.exists()) await f.delete(); } catch (_) {}
              }
              files.clear();
              selected.clear();
              setState(() {});
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('已清空所有证据')));
            }
          }
          void toggleSelectAll() {
            if (selected.length == files.length) {
              selected.clear();
            } else {
              selected
                ..clear()
                ..addAll(files.map((f) => f.path));
            }
            setState(() {});
          }

          return Scaffold(
            appBar: AppBar(
              title: const Text('证据'),
              actions: [
                IconButton(onPressed: toggleSelectAll, icon: const Icon(Icons.select_all)),
                IconButton(
                  onPressed: selected.isNotEmpty ? deleteSelected : null,
                  icon: const Icon(Icons.delete),
                  tooltip: '删除选中',
                ),
                TextButton(onPressed: clearAll, child: const Text('清空')),
              ],
            ),
            body: files.isEmpty
                ? const Center(child: Text('暂无证据'))
                : ListView.builder(
                    itemCount: files.length,
                    itemBuilder: (ctx2, i) {
                      final f = files[i];
                      final name = f.path.split('/').last;
                      final selectedFlag = selected.contains(f.path);
                      final modified = f.lastModifiedSync();
                      return ListTile(
                        leading: Checkbox(
                          value: selectedFlag,
                          onChanged: (v) {
                            if (v == true) { selected.add(f.path); } else { selected.remove(f.path); }
                            setState(() {});
                          },
                        ),
                        title: Text(name),
                        subtitle: Text('修改: ${modified.toLocal()}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.open_in_new),
                          onPressed: () async {
                            try {
                              await Share.shareXFiles([XFile(f.path)], text: name);
                            } catch (_) {
                              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('无法打开该文件')));
                            }
                          },
                        ),
                        onTap: () {
                          if (selectedFlag) {
                            selected.remove(f.path);
                          } else {
                            selected.add(f.path);
                          }
                          setState(() {});
                        },
                      );
                    },
                  ),
          );
        });
      }));
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('该平台暂不支持证据目录')));
    }
  }

  Future<void> _beginRecordingForEvidence() async {
    try {
      if (_isRecording) return;
      if (!await _recorder.hasPermission()) return;
      final dir = await _ensureEvidenceDir();
      final path = '${dir.path}/evidence_${DateTime.now().millisecondsSinceEpoch}.m4a';
      const cfg = RecordConfig(encoder: AudioEncoder.aacLc, numChannels: 1);
      await _recorder.start(cfg, path: path);
      _isRecording = true;
    } catch (e) {
      debugPrint('[record] start error $e');
    }
  }

  Future<String?> _ensureRecordingStopped() async {
    try {
      if (await _recorder.isRecording()) {
        final path = await _recorder.stop();
        _isRecording = false;
        return path;
      }
    } catch (e) {
      debugPrint('[record] stop error $e');
    }
    return null;
  }

  Future<void> _initCamera() async {
    try {
      _cameras ??= await availableCameras();
      if (_cameras == null || _cameras!.isEmpty) return;
      // 优先使用前置摄像头，若无则回退第一个可用摄像头
      CameraDescription selected;
      try {
        selected = _cameras!.firstWhere((c) => c.lensDirection == CameraLensDirection.front);
      } catch (_) {
        selected = _cameras!.first;
      }
      _cameraController = CameraController(selected, ResolutionPreset.medium, enableAudio: true);
      await _cameraController!.initialize();
    } catch (e) {
      debugPrint('[camera] init error $e');
    }
  }

  Future<String?> _captureShortVideo() async {
    try {
      if (_cameraController == null || !(_cameraController?.value.isInitialized ?? false)) {
        await _initCamera();
      }
      if (!(_cameraController?.value.isInitialized ?? false)) return null;
      final dir = await _ensureEvidenceDir();
      final path = '${dir.path}/emergency_${DateTime.now().millisecondsSinceEpoch}.mp4';
      await _cameraController!.startVideoRecording();
      await Future.delayed(const Duration(seconds: 3));
      final file = await _cameraController!.stopVideoRecording();
      final saved = await File(file.path).copy(path);
      return saved.path;
    } catch (e) {
      debugPrint('[camera] capture error $e');
      return null;
    }
  }

  Future<void> _callEmergencyContact() async {
    try {
      if (_emergencyPhone.isEmpty) return;
      await _callNumber(_emergencyPhone);
    } catch (e) {
      debugPrint('[call] error $e');
    }
  }

  Future<void> _callNumber(String phone) async {
    try {
      final cleaned = _extractFirstPhone(phone);
      if (cleaned.isEmpty) return;
      if (Platform.isAndroid) {
        final status = await Permission.phone.request();
        if (status.isGranted) {
          try {
            await _platform.invokeMethod('call', {'phone': cleaned});
            return; // ACTION_CALL succeeded
          } catch (e) {
            debugPrint('[call] platform call error: $e');
          }
        }
      }
      final telUri = Uri(scheme: 'tel', path: cleaned);
      if (await canLaunchUrl(telUri)) {
        await launchUrl(telUri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('[call] dial error $e');
    }
  }

  String _extractFirstPhone(String raw) {
    if (raw.trim().isEmpty) return '';
    final parts = raw.split(RegExp(r'[;,\/\s]+'));
    for (final p in parts) {
      final s = p.replaceAll(RegExp(r'[^0-9+]'), '');
      if (s.length >= 3) return s;
    }
    return raw.replaceAll(RegExp(r'[^0-9+]'), '');
  }

  Future<void> _getLocation() async {
    try {
      setState(() => _isLocating = true);
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        setState(() => _isLocating = false);
        return;
      }
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      setState(() {
        _lastKnownLocation = '${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
        _isLocating = false;
      });
      unawaited(_updateLocalEmergencyNumber(pos));
      await _saveLocationToEvidence(pos);
    } catch (e) {
      debugPrint('[location] error $e');
      setState(() => _isLocating = false);
    }
  }

  Future<void> _updateLocalEmergencyNumber(Position pos) async {
    try {
      final placemarks = await placemarkFromCoordinates(pos.latitude, pos.longitude);
      if (placemarks.isEmpty) return;
      final code = placemarks.first.isoCountryCode?.toUpperCase();
      if (code == null || code.isEmpty) return;
      final mapped = _countryToPoliceNumber[code];
      if (mapped != null && mapped != _localPoliceNumber) {
        setState(() => _localPoliceNumber = mapped);
      } else {
        // Try device network/SIM ISO country as fallback when GPS-based mapping fails
        final deviceIso = await _getDeviceCountryIso();
        if (deviceIso != null) {
          final mapped2 = _countryToPoliceNumber[deviceIso];
          if (mapped2 != null && mapped2 != _localPoliceNumber) {
            setState(() => _localPoliceNumber = mapped2);
            return;
          }
        }
        final langFallback = _getLanguageFallbackPoliceNumber();
        if (langFallback != null && langFallback != _localPoliceNumber) {
          setState(() => _localPoliceNumber = langFallback);
        }
      }
    } catch (e) {
      debugPrint('[emergency] country lookup failed $e');
      // On reverse-geocoding failure, try device ISO before language fallback
      final deviceIso = await _getDeviceCountryIso();
      if (deviceIso != null) {
        final mapped2 = _countryToPoliceNumber[deviceIso];
        if (mapped2 != null && mapped2 != _localPoliceNumber) {
          setState(() => _localPoliceNumber = mapped2);
          return;
        }
      }
      final langFallback = _getLanguageFallbackPoliceNumber();
      if (langFallback != null && langFallback != _localPoliceNumber) {
        setState(() => _localPoliceNumber = langFallback);
      }
    }
  }

  Future<void> _callLocalPolice() async {
    await _refreshLocationForDial();
    final fallback = _getLanguageFallbackPoliceNumber();
    final number = _localPoliceNumber.isNotEmpty
        ? _localPoliceNumber
        : (fallback ?? '112');
    await _callNumber(number);
  }

  Future<void> _refreshLocationForDial() async {
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        // No location permission: try device ISO (network→SIM) then language
        final deviceIso = await _getDeviceCountryIso();
        if (deviceIso != null) {
          final mapped = _countryToPoliceNumber[deviceIso];
          if (mapped != null && mapped != _localPoliceNumber) {
            setState(() => _localPoliceNumber = mapped);
          }
        } else {
          final langFallback = _getLanguageFallbackPoliceNumber();
          if (langFallback != null && langFallback != _localPoliceNumber) {
            setState(() => _localPoliceNumber = langFallback);
          }
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      setState(() {
        _lastKnownLocation = '${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}';
      });
      await _updateLocalEmergencyNumber(pos);
    } catch (e) {
      debugPrint('[location] refresh for dial error $e');
      // On error: try device ISO (network→SIM) then language
      final deviceIso = await _getDeviceCountryIso();
      if (deviceIso != null) {
        final mapped = _countryToPoliceNumber[deviceIso];
        if (mapped != null && mapped != _localPoliceNumber) {
          setState(() => _localPoliceNumber = mapped);
          return;
        }
      }
      final langFallback = _getLanguageFallbackPoliceNumber();
      if (langFallback != null && langFallback != _localPoliceNumber) {
        setState(() => _localPoliceNumber = langFallback);
      }
    }
  }

  Future<String?> _getDeviceCountryIso() async {
    try {
      // Prefer network country (handles roaming), then SIM country
      final net = await _platform.invokeMethod<String>('getNetworkCountryIso');
      if (net != null && net.isNotEmpty) return net.toUpperCase();
      final sim = await _platform.invokeMethod<String>('getSimCountryIso');
      if (sim != null && sim.isNotEmpty) return sim.toUpperCase();
    } catch (e) {
      debugPrint('[country] device ISO error $e');
    }
    return null;
  }

  String? _getLanguageFallbackPoliceNumber() {
    try {
      final locale = context.locale;
      final country = locale.countryCode?.toUpperCase();
      if (country != null && country.isNotEmpty) {
        final byCountry = _countryToPoliceNumber[country];
        if (byCountry != null) return byCountry;
      }
      final lang = locale.languageCode.toLowerCase();
      return _languageToPoliceNumber[lang];
    } catch (_) {
      return null;
    }
  }

  static const Map<String, String> _countryToPoliceNumber = {
    'CN': '110',
    'US': '911',
    'CA': '911',
    'MX': '911',
    'GB': '999',
    'IE': '112',
    'FR': '112',
    'DE': '110',
    'ES': '112',
    'PT': '112',
    'IT': '112',
    'NL': '112',
    'BE': '112',
    'CH': '112',
    'AT': '112',
    'AU': '000',
    'NZ': '111',
    'JP': '110',
    'KR': '112',
    'HK': '999',
    'MO': '999',
    'TW': '110',
    'SG': '999',
    'TH': '191',
    'MY': '999',
    'PH': '911',
    'VN': '113',
    'IN': '112',
    'AE': '999',
    'SA': '999',
    'BR': '190',
    'AR': '911',
  };

  static const Map<String, String> _languageToPoliceNumber = {
    'zh': '110', // 中文（大陆常用）
    'en': '911', // 英语（北美常用）
    'es': '112', // 西语（欧盟常用）
    'fr': '112', // 法语（欧盟常用）
    'de': '110', // 德国
    'ja': '110', // 日本
    'ko': '112', // 韩国
    'ru': '112', // 俄罗斯（通用 112）
    'pt': '112', // 葡语（葡萄牙 112；巴西另有 190）
    'th': '191', // 泰国
    'ar': '999', // 阿语（海湾国家常用）
  };

  Future<void> _saveLocationToEvidence(Position pos) async {
    try {
      final dir = await _ensureEvidenceDir();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File('${dir.path}/location_$ts.txt');
      final content = 'timestamp: ${DateTime.now().toIso8601String()}\nlatitude: ${pos.latitude}\nlongitude: ${pos.longitude}\n';
      await file.writeAsString(content);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('定位已保存: ${pos.latitude.toStringAsFixed(5)}, ${pos.longitude.toStringAsFixed(5)}')));
      }
    } catch (e) {
      debugPrint('[location] save error $e');
    }
  }

  Future<void> _vibrateAlert() async {
    if (await Vibration.hasVibrator()) {
      Vibration.vibrate(pattern: [0, 500, 300, 500]);
    }
  }
}

class _LanguageSwitcher extends StatelessWidget {
  final VoidCallback onLocaleChanged;
  final Map<String, Locale> _localeMap = const {
    'English': Locale('en'),
    '中文（简体）': Locale('zh'),
    '中文（香港）': Locale('zh', 'HK'),
    '中文（繁體）': Locale('zh', 'TW'),
    'Español': Locale('es'),
    'Français': Locale('fr'),
    'Deutsch': Locale('de'),
    '日本語': Locale('ja'),
    '한국어': Locale('ko'),
    'Русский': Locale('ru'),
    'Português': Locale('pt'),
    'ไทย': Locale('th'),
    'العربية': Locale('ar'),
  };

  const _LanguageSwitcher({required this.onLocaleChanged});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<Locale>(
      icon: const Icon(Icons.language),
      tooltip: 'language'.tr(),
      onSelected: (locale) async {
        await context.setLocale(locale);
        onLocaleChanged();
      },
      itemBuilder: (context) {
        return _localeMap.entries
            .map(
              (e) => PopupMenuItem<Locale>(
                value: e.value,
                child: Text(e.key),
              ),
            )
            .toList();
      },
    );
  }
}
