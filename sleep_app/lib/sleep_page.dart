// Copied SleepPage (trimmed if necessary) from main workspace
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_session/audio_session.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import 'backend_service.dart';

class Friend {
  final String id;
  final String name;
  bool isAsleep;
  final String avatar;

  Friend({
    required this.id,
    required this.name,
    required this.isAsleep,
    required this.avatar,
  });
}

class SleepPage extends StatefulWidget {
  const SleepPage({super.key});

  @override
  State<SleepPage> createState() => _SleepPageState();
}

class _SleepPageState extends State<SleepPage> {
  bool _isAsleep = false;
  bool _pressed = false;

  final List<Friend> _friends = [
    Friend(id: '1', name: '张三', isAsleep: true, avatar: '🐱'),
    Friend(id: '2', name: '李四', isAsleep: false, avatar: '🦊'),
    Friend(id: '3', name: '王五', isAsleep: true, avatar: '🐻'),
  ];

  final AudioPlayer _player = AudioPlayer();
  final int _selectedSong = 0;
  bool _isLoadingSong = false;
  final double _targetVolume = 0.6;

  final bool _timerEnabled = true;
  final int _sleepDurationMinutes = 30;
  Timer? _sleepTimer;

  final List<_Song> _songs = const [
    _Song(
      title: '钢琴放松',
      artist: 'Peder B. Helland',
      emoji: '🎹',
      url: 'assets/music/piano_relax.mp3',
    ),
    _Song(
      title: '钢琴小品',
      artist: 'Relaxing Piano 132',
      emoji: '🎼',
      url: 'assets/music/piano_short.mp3',
    ),
    _Song(
      title: '睡眠30分钟',
      artist: 'Relaxing Sleep 105',
      emoji: '🌙',
      url: 'assets/music/sleep_30min.mp3',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _configureAudioSession();
    _loadFriendsFromBackend();
  }

  Future<void> _loadFriendsFromBackend() async {
    final data = await BackendService.getFriends('demo-user-1');
    if (data.isNotEmpty) {
      setState(() {
        _friends
          ..clear()
          ..addAll(data.map((e) => Friend(
                id: (e['friend_id'] ?? '').toString(),
                name: e['name'] ?? '好友',
                isAsleep: (e['is_asleep'] ?? false) == true,
                avatar: (e['avatar'] ?? '🙂').toString(),
              )));
      });
    }
  }

  Future<void> _configureAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _toggleStatus() {
    setState(() {
      _isAsleep = !_isAsleep;
    });
    BackendService.updateStatus('demo-user-1', _isAsleep);
    if (_isAsleep) {
      _playSelectedSong();
    } else {
      _player.stop();
    }
  }

  Future<void> _playSelectedSong() async {
    setState(() => _isLoadingSong = true);
    try {
      await _player.setAsset(_songs[_selectedSong].url);
      await _player.setLoopMode(LoopMode.one);
      await _player.setVolume(0.0);
      await _player.play();
      await _fadeVolumeTo(_targetVolume, durationMs: 1500);
      _startOrResetSleepTimer();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('音频播放失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoadingSong = false);
    }
  }

  Future<void> _fadeOutAndStop() async {
    try {
      await _fadeVolumeTo(0.0, durationMs: 1500);
      await _player.stop();
      await _player.setVolume(_targetVolume);
    } catch (_) {}
  }

  Future<void> _fadeVolumeTo(double to, {int durationMs = 1200, int steps = 24}) async {
    final double from = _player.volume;
    final double delta = to - from;
    if (durationMs <= 0 || steps <= 0 || delta.abs() < 0.001) {
      await _player.setVolume(to);
      return;
    }
    final int stepMs = (durationMs / steps).round();
    for (int i = 1; i <= steps; i++) {
      final double v = from + delta * (i / steps);
      await _player.setVolume(v.clamp(0.0, 1.0));
      await Future.delayed(Duration(milliseconds: stepMs));
    }
  }

  void _startOrResetSleepTimer() {
    _sleepTimer?.cancel();
    if (_timerEnabled && _isAsleep) {
      _sleepTimer = Timer(Duration(minutes: _sleepDurationMinutes), () async {
        await _fadeOutAndStop();
      });
    }
  }

  void _inviteFriend() {
    BackendService.createInvite('demo-user-1').then((resp) {
      final link = resp != null ? (resp['inviteUrl'] as String? ?? '') : '';
      final String message = link.isNotEmpty
          ? '和我一起睡眠打卡，点这里加入：$link'
          : '和我一起睡眠打卡，打开 App 加入我的好友';
      Share.share(message, subject: '睡眠邀请');
    });
  }

  void _showFriendDetail(Friend user) {
    BackendService.getFriend(user.id);
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) {
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${user.avatar}  ${user.name}',
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(user.isAsleep ? '状态：已睡着' : '状态：醒着',
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 6),
              const Text('最近动态：待接入真实数据', style: TextStyle(color: Colors.white54)),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  child: const Text('关闭'),
                ),
              )
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Gradient dayGradient = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFFF9A9E), Color(0xFFFAD0C4)],
    );

    final Gradient nightGradient = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF2C3E50), Color(0xFF000000)],
    );

    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: _isAsleep ? nightGradient : dayGradient,
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 30),
                      _buildHeader(),
                      const SizedBox(height: 20),
                      SizedBox(
                        height: 220,
                        child: Center(child: _buildSleepButton()),
                      ),
                      const SizedBox(height: 10),
                      _buildTimerSection(),
                      _buildMusicSection(),
                      _buildFriendsSection(),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Text(
          '睡了吗',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: 32,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _isAsleep ? '万籁俱寂，做个好梦' : '生活滚烫，还在修仙',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
          ),
        ),
      ],
    );
  }

  Widget _buildSleepButton() {
    final bool active = _isAsleep;
    return Listener(
      onPointerDown: (_) => setState(() => _pressed = true),
      onPointerUp: (_) => setState(() => _pressed = false),
      onPointerCancel: (_) => setState(() => _pressed = false),
      child: GestureDetector(
        onTap: _toggleStatus,
        child: AnimatedScale(
          scale: _pressed ? 0.95 : 1.0,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 180,
            height: 180,
            decoration: BoxDecoration(
              color: active
                  ? const Color.fromRGBO(255, 255, 255, 0.10)
                  : const Color.fromRGBO(255, 255, 255, 0.20),
              borderRadius: BorderRadius.circular(90),
              border: Border.all(
                color: active
                    ? const Color(0xFFF1C40F)
                    : const Color.fromRGBO(255, 255, 255, 0.30),
                width: 2,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.2),
                  blurRadius: 30,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  active ? '🌙' : '☀️',
                  style: const TextStyle(fontSize: 50),
                ),
                const SizedBox(height: 8),
                Text(
                  active ? '我醒了' : '我要睡了',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFriendsSection() {
    return Container(
      decoration: BoxDecoration(
        color: const Color.fromRGBO(0, 0, 0, 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '好友动态',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              SizedBox(
                height: 32,
                child: OutlinedButton.icon(
                  onPressed: _inviteFriend,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: const Icon(Icons.person_add_alt, size: 16),
                  label: const Text('邀请好友', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ..._friends.map(_buildFriendItem),
        ],
*** End File