import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_cors_headers/shelf_cors_headers.dart';

class Invite { String code; String inviterId; String? inviteeId; String status; String? expiresAt; Invite(this.code, this.inviterId, {this.inviteeId, this.status='pending', this.expiresAt}); }
class Friendship { String userId; String friendId; Friendship(this.userId, this.friendId); }
class SleepStatus { String userId; bool isAsleep; String updatedAt; SleepStatus(this.userId, this.isAsleep, this.updatedAt); }
class User { String id; String name; String avatar; User(this.id, this.name, this.avatar); }

final invites = <String, Invite>{};
final friendships = <Friendship>[];
final sleepStatuses = <SleepStatus>[];
final users = <String, User>{
  'demo-user-1': User('demo-user-1', '张三', '🐱'),
  'demo-user-2': User('demo-user-2', '李四', '🦊'),
};

Response jsonOk(Object obj) => Response.ok(jsonEncode(obj), headers: {'content-type': 'application/json'});
Response jsonErr(int code, String msg) => Response(code, body: jsonEncode({'error': msg}), headers: {'content-type': 'application/json'});

void main(List<String> args) async {
  final router = Router();

  router.get('/', (Request req) => Response.ok('Sleep App backend is running.', headers: {'content-type': 'text/plain'}));

  router.get('/health', (Request req) => jsonOk({'ok': true}));

  router.post('/invites', (Request req) async {
    final body = jsonDecode(await req.readAsString()) as Map<String, dynamic>;
    final inviterId = (body['inviterId'] ?? 'demo-user-1').toString();
    final code = DateTime.now().microsecondsSinceEpoch.toString();
    final expires = DateTime.now().add(Duration(days: 1)).toIso8601String();
    invites[code] = Invite(code, inviterId, status: 'pending', expiresAt: expires);
    final base = Platform.environment['PUBLIC_BASE_URL'] ?? 'http://localhost:3000';
    final inviteUrl = '$base/invite?code=$code';
    return jsonOk({'code': code, 'inviteUrl': inviteUrl});
  });

  router.post('/invites/accept', (Request req) async {
    final body = jsonDecode(await req.readAsString()) as Map<String, dynamic>;
    final code = (body['code'] ?? '').toString();
    final inviteeId = (body['inviteeId'] ?? 'demo-user-2').toString();
    final inv = invites[code];
    if (inv == null || inv.status != 'pending') return jsonErr(400, 'invalid_invite');
    friendships.add(Friendship(inv.inviterId, inviteeId));
    inv.status = 'accepted';
    inv.inviteeId = inviteeId;
    return jsonOk({'ok': true});
  });

  router.get('/friends', (Request req) {
    final userId = (req.url.queryParameters['userId'] ?? 'demo-user-1').toString();
    final list = friendships.where((f) => f.userId == userId).map((f) {
      final u = users[f.friendId] ?? User(f.friendId, '好友', '🙂');
      final latest = sleepStatuses.where((s) => s.userId == f.friendId).toList()
        ..sort((a,b) => b.updatedAt.compareTo(a.updatedAt));
      final s = latest.isNotEmpty ? latest.first : null;
      return {
        'user_id': userId,
        'friend_id': u.id,
        'name': u.name,
        'avatar': u.avatar,
        'is_asleep': s?.isAsleep ?? false,
        'last_updated': s?.updatedAt,
      };
    }).toList();
    return jsonOk({'friends': list});
  });

  router.get('/friends/<id>', (Request req, String id) {
    final latest = sleepStatuses.where((s) => s.userId == id).toList()
      ..sort((a,b) => b.updatedAt.compareTo(a.updatedAt));
    final s = latest.isNotEmpty ? latest.first : null;
    return jsonOk({'userId': id, 'status': {'is_asleep': s?.isAsleep ?? false, 'updated_at': s?.updatedAt}});
  });

  router.post('/status', (Request req) async {
    final body = jsonDecode(await req.readAsString()) as Map<String, dynamic>;
    final userId = (body['userId'] ?? 'demo-user-1').toString();
    final isAsleep = (body['isAsleep'] ?? false) == true;
    final now = DateTime.now().toIso8601String();
    sleepStatuses.add(SleepStatus(userId, isAsleep, now));
    return jsonOk({'ok': true});
  });

  final handler = const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(corsHeaders())
      .addHandler(router.call);

  final port = int.tryParse(Platform.environment['PORT'] ?? '3000') ?? 3000;
  final server = await serve(handler, InternetAddress.anyIPv4, port);
  print('Dart API listening on :${server.port}');
}
