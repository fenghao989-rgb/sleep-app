import 'dart:async';
import 'package:flutter_background_service/flutter_background_service.dart';

@pragma('vm:entry-point')
void _onStart(ServiceInstance service) async {
  String lastTitle = 'Safe5 Guard';
  String lastContent = 'Guarding in background';
  String heartbeatContent = 'Guarding in background · monitoring';

  if (service is AndroidServiceInstance) {
    service.setAsForegroundService();
    service.setForegroundNotificationInfo(
      title: lastTitle,
      content: lastContent,
    );
  }

  // 接收来自前台的通知内容更新
  service.on('update-notification').listen((event) {
    if (service is AndroidServiceInstance && event != null) {
      lastTitle = (event['title'] ?? lastTitle).toString();
      lastContent = (event['content'] ?? lastContent).toString();
      service.setForegroundNotificationInfo(title: lastTitle, content: lastContent);
    }
  });

  service.on('update-heartbeat').listen((event) {
    if (event != null) {
      heartbeatContent = (event['heartbeat'] ?? heartbeatContent).toString();
    }
  });

  // 保活心跳（可按需扩展定位/上报等）
  Timer.periodic(const Duration(minutes: 5), (_) async {
    if (service is AndroidServiceInstance) {
      // 轻量心跳以维持前台服务
      service.setForegroundNotificationInfo(
        title: lastTitle,
        content: heartbeatContent,
      );
    }
  });
}

Future<void> initBackgroundService() async {
  final service = FlutterBackgroundService();
  service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: _onStart,
      autoStart: false,
      isForegroundMode: true,
      notificationChannelId: 'safe5_guard_channel',
      initialNotificationTitle: 'Safe5 Guard',
      initialNotificationContent: 'Guard not started',
      foregroundServiceNotificationId: 911,
    ),
    iosConfiguration: IosConfiguration(),
  );
}

Future<void> startGuardService({String? title, String? content, String? heartbeat}) async {
  final service = FlutterBackgroundService();
  // 若服务未运行则启动
  service.startService();
  service.invoke('update-notification', {
    'title': title ?? 'Safe5 Guard',
    'content': content ?? 'Guarding in background',
  });
  if (heartbeat != null) {
    service.invoke('update-heartbeat', {'heartbeat': heartbeat});
  }
}

Future<void> stopGuardService() async {
  final service = FlutterBackgroundService();
  service.invoke('stopService');
}

Future<void> updateGuardService({String? title, String? content, String? heartbeat}) async {
  final service = FlutterBackgroundService();
  service.invoke('update-notification', {
    'title': title ?? 'Safe5 Guard',
    'content': content ?? 'Guarding in background',
  });
  if (heartbeat != null) {
    service.invoke('update-heartbeat', {'heartbeat': heartbeat});
  }
}
