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

  // 轻音乐：歌曲模型与播放器
  final AudioPlayer _player = AudioPlayer();
  int _selectedSong = 0;
  bool _isLoadingSong = false;
  final double _targetVolume = 0.6;

  // 定时停止
  bool _timerEnabled = true;
  int _sleepDurationMinutes = 30;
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
    // 使用“music”配置：iOS 设置为 playback，允许后台；Android 设置适合媒体播放的属性。
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _toggleStatus() {
    setState(() {
      _isAsleep = !_isAsleep;
    });
    // 后续可在此添加 API 调用，更新数据库状态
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
      // 如果音乐时长小于睡眠时长，循环单曲直到计时器结束再淡出
      await _player.setLoopMode(LoopMode.one);
      // 淡入：从 0 到目标音量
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
      // 恢复目标音量值，便于下一次淡入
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
      ),
    );
  }

  Widget _buildMusicSection() {
    return Container(
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '轻音乐',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: _isLoadingSong
                    ? null
                    : () async {
                        if (_isAsleep) {
                          if (_player.playing) {
                            await _player.pause();
                          } else {
                            await _player.play();
                          }
                          setState(() {});
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('先切换到“睡觉”以开始播放')),
                          );
                        }
                      },
                icon: _isLoadingSong
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _player.playing ? Icons.pause_circle : Icons.play_circle,
                        color: Colors.white,
                        size: 26,
                      ),
                tooltip: '播放/暂停',
              )
            ],
          ),
          const SizedBox(height: 8),
          Column(
            children: List.generate(_songs.length, (i) {
              final s = _songs[i];
              final bool selected = i == _selectedSong;
              return InkWell(
                onTap: () async {
                  setState(() => _selectedSong = i);
                  if (_isAsleep) {
                    await _playSelectedSong();
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: selected
                        ? const Color.fromRGBO(255, 255, 255, 0.10)
                        : const Color.fromRGBO(255, 255, 255, 0.04),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected
                          ? const Color(0xFFF1C40F)
                          : const Color.fromRGBO(255, 255, 255, 0.10),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(s.emoji, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.title,
                              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              s.artist,
                              style: const TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      if (selected && _player.playing)
                        const Icon(Icons.equalizer, color: Colors.white70),
                    ],
                  ),
                ),
              );
            }),
          )
        ],
      ),
    );
  }

  Widget _buildTimerSection() {
    final options = <int?>[null, 15, 30, 60];
    final labels = ['关闭', '15分钟', '30分钟', '60分钟'];
    return Container(
      decoration: BoxDecoration(
        color: const Color.fromRGBO(0, 0, 0, 0.10),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '定时停止',
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: List.generate(options.length, (i) {
              final int? mins = options[i];
              final bool selected = (mins == null && !_timerEnabled) || (mins != null && _timerEnabled && _sleepDurationMinutes == mins);
              return ChoiceChip(
                label: Text(labels[i]),
                selected: selected,
                labelStyle: const TextStyle(color: Colors.white),
                selectedColor: const Color(0xFF9B59B6),
                backgroundColor: const Color.fromRGBO(255, 255, 255, 0.08),
                onSelected: (val) {
                  if (!val) return;
                  setState(() {
                    if (mins == null) {
                      _timerEnabled = false;
                      _sleepTimer?.cancel();
                    } else {
                      _timerEnabled = true;
                      _sleepDurationMinutes = mins;
                      _startOrResetSleepTimer();
                    }
                  });
                },
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildFriendItem(Friend user) {
    final Color tagColor = user.isAsleep
        ? const Color(0xFF9B59B6)
        : const Color(0xFF2ECC71);
    final String tagText = user.isAsleep ? '已睡着' : '醒着';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Text(user.avatar, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 10),
          Text(
            user.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: tagColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              tagText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => _showFriendDetail(user),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: const Text('详情'),
          ),
        ],
      ),
    );
  }
}

class _Song {
  final String title;
  final String artist;
  final String emoji;
  final String url;

  const _Song({
    required this.title,
    required this.artist,
    required this.emoji,
    required this.url,
  });
}
