// Api — WebView와 같은 쿠키 저장소를 쓰는지(보낼 때 쿠키를 붙이고, 받은 Set-Cookie를 저장소에 다시 넣는지) 가짜 서버로 확인.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/net/api.dart';

class FakeCookies implements CookieStore {
  String header = '';
  final saved = <List<String>>[];
  final savedUrls = <Uri>[];

  @override
  Future<String> cookieHeader(Uri url) async => header;

  @override
  Future<void> saveSetCookies(Uri url, List<String> setCookies) async {
    if (setCookies.isEmpty) return;
    saved.add(setCookies);
    savedUrls.add(url);
  }

  @override
  Future<void> flush() async {}
}

void main() {
  late HttpServer server;
  late Uri origin;
  final seen = <Map<String, Object?>>[];

  setUp(() async {
    seen.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    origin = Uri.parse('http://localhost:${server.port}');
    server.listen((req) async {
      final body = await utf8.decodeStream(req);
      seen.add({'path': req.uri.path, 'cookie': req.headers.value('cookie'), 'type': req.headers.contentType?.mimeType, 'body': body});
      switch (req.uri.path) {
        case '/refresh':
          req.response.headers.add('set-cookie', 'sb-x-auth-token=new1; Path=/; SameSite=Lax');
          req.response.headers.add('set-cookie', 'sb-x-auth-token.1=new2; Path=/');
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': true}));
        case '/denied':
          req.response.statusCode = 403;
          req.response.write(jsonEncode({'error': 'denied', 'reason': 'on_hold'}));
        case '/text':
          req.response.statusCode = 500;
          req.response.write('<html>oops</html>');
        case '/redirect':
          req.response.statusCode = 307;
          req.response.headers.set('location', 'https://elsewhere.example/');
        default:
          req.response.statusCode = 404;
      }
      await req.response.close();
    });
  });

  tearDown(() async => server.close(force: true));

  test('쿠키를 붙여 JSON으로 보내고, Set-Cookie를 저장소에 넣는다', () async {
    final cookies = FakeCookies()..header = 'sb-x-auth-token=old';
    final api = Api(cookies: cookies, origin: origin);
    final r = await api.post('/refresh', {'classSessionId': 'a'});
    expect(r.status, 200);
    expect(r.body, {'ok': true});
    expect(seen.single['cookie'], 'sb-x-auth-token=old');
    expect(seen.single['type'], 'application/json');
    expect(jsonDecode(seen.single['body'] as String), {'classSessionId': 'a'});
    expect(cookies.saved.single, ['sb-x-auth-token=new1; Path=/; SameSite=Lax', 'sb-x-auth-token.1=new2; Path=/']);
    expect(cookies.savedUrls.single.path, '/refresh');
  });

  test('쿠키가 없으면 cookie 머리를 보내지 않는다', () async {
    final api = Api(cookies: FakeCookies(), origin: origin);
    await api.post('/denied', {});
    expect(seen.single['cookie'], isNull);
  });

  test('403 이유 · JSON 아닌 본문 · 리디렉트는 따라가지 않음', () async {
    final api = Api(cookies: FakeCookies(), origin: origin);
    final d = await api.post('/denied', {});
    expect(d.deniedReason, 'on_hold');
    final t = await api.post('/text', {});
    expect(t.status, 500);
    expect(t.body, isNull);
    final rd = await api.post('/redirect', {});
    expect(rd.status, 307);
    expect(seen.length, 3);
  });

  test('서버에 닿지 못하면 status 0', () async {
    final port = server.port;
    await server.close(force: true);
    final api = Api(cookies: FakeCookies(), origin: Uri.parse('http://localhost:$port'));
    final r = await api.post('/x', {});
    expect(r.network, isTrue);
  });

  test('주소 설정이 없으면 보내지 않고 status 0', () async {
    final api = Api(cookies: FakeCookies(), origin: null);
    expect((await api.post('/x', {})).network, isTrue);
    expect(seen, isEmpty);
  });
}
