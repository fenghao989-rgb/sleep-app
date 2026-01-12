import 'dart:convert';
import 'package:http/http.dart' as http;

class BackendService {
  // TODO: set this after deploy
  static String baseUrl = const String.fromEnvironment('API_BASE_URL', defaultValue: 'http://localhost:3000');

  static Future<Map<String, dynamic>?> createInvite(String inviterId) async {
    try {
      final resp = await http.post(Uri.parse('$baseUrl/invites'), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'inviterId': inviterId}));
      if (resp.statusCode == 200) return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {}
    return null;
  }

  static Future<List<dynamic>> getFriends(String userId) async {
    try {
      final resp = await http.get(Uri.parse('$baseUrl/friends?userId=$userId'));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        return (data['friends'] as List<dynamic>? ?? []);
      }
    } catch (_) {}
    return [];
  }

  static Future<Map<String, dynamic>?> getFriend(String friendId) async {
    try {
      final resp = await http.get(Uri.parse('$baseUrl/friends/$friendId'));
      if (resp.statusCode == 200) return jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {}
    return null;
  }

  static Future<bool> updateStatus(String userId, bool isAsleep) async {
    try {
      final resp = await http.post(Uri.parse('$baseUrl/status'), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'userId': userId, 'isAsleep': isAsleep}));
      return resp.statusCode == 200;
    } catch (_) {}
    return false;
  }
}
