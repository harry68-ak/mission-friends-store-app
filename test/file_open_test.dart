// 대화방 파일(2026-12-27 C) — 웹에서 온 openFile 읽기, 고르기 종류, 같은 쿠키로 받기(가짜 서버).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:missionfriends/net/api.dart';
import 'package:missionfriends/web/bridge.dart';
import 'package:missionfriends/web/web_view.dart';

class FakeCookies implements CookieStore {
  @override
  Future<String> cookieHeader(Uri url) async => 'sb=zz';
  @override
  Future<void> saveSetCookies(Uri url, List<String> setCookies) async {}
  @override
  Future<void> flush() async {}
}

const id = '11111111-1111-4111-8111-111111111111';

void main() {
  group('openFile 읽기', () {
    test('번호·형식이 맞을 때만, 이름은 다시 거른다', () {
      final m = parseWebMessage(jsonEncode({'v': 1, 'type': 'openFile', 'messageId': id.toUpperCase(), 'fileName': '../숙제:1.PDF', 'fileType': 'pdf'}));
      expect(m, isA<OpenFileMessage>());
      final f = m as OpenFileMessage;
      expect(f.messageId, id);
      expect(f.fileName, '숙제1.pdf'); // 경로 글자·앞 점·원래 확장자를 빼고 판정된 형식으로
      expect(f.fileType, 'pdf');
      expect(parseWebMessage(jsonEncode({'v': 1, 'type': 'openFile', 'messageId': 'x', 'fileName': 'a.pdf', 'fileType': 'pdf'})), isNull);
      expect(parseWebMessage(jsonEncode({'v': 1, 'type': 'openFile', 'messageId': id, 'fileName': 'a.exe', 'fileType': 'exe'})), isNull);
    });
    test('이름 — 비면 file, 길면 120자, 끝은 형식', () {
      expect(safeFileNameOf('', 'xlsx'), 'file.xlsx');
      expect(safeFileNameOf(null, 'pdf'), 'file.pdf');
      expect(safeFileNameOf('보고서.docx', 'docx'), '보고서.docx');
      final long = safeFileNameOf('가' * 300, 'pptx');
      expect(long.runes.length, 120);
      expect(long.endsWith('.pptx'), isTrue);
    });
    test('열기 실패 알림의 모양(웹 AppEvent fileOpenFailed)', () {
      expect(fileOpenFailedEvent(id), {'type': 'fileOpenFailed', 'messageId': id});
    });
  });

  group('고르기 종류(안드로이드)', () {
    test('사진 입력칸은 갤러리, 우리 네 형식은 문서 고르기, 그 밖은 고르지 않음', () {
      expect(pickKindOf(['image/*']), PickKind.image);
      expect(pickKindOf([]), PickKind.image); // 예전 동작 그대로
      expect(pickKindOf(['.pdf', '.docx', 'application/pdf']), PickKind.document);
      expect(pickKindOf(['application/zip']), PickKind.none);
    });
    test('문서 고르기에 넘기는 형식 — 적힌 것만, 없으면 네 형식', () {
      expect(documentMimesOf(['.pdf']), ['application/pdf']);
      expect(documentMimesOf(['.xlsx', fileMimes['xlsx']!]), [fileMimes['xlsx']]);
      expect(documentMimesOf(['text/plain']).toSet(), fileMimes.values.toSet());
    });
    test('상한은 웹과 같은 10MB', () => expect(messageFileMaxBytes, 10 * 1024 * 1024));
  });

  group('같은 쿠키로 받기', () {
    late HttpServer server;
    late Api api;
    late Directory tmp;
    String? cookieSeen;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('mf_file_test');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        cookieSeen = req.headers.value('cookie');
        switch (req.uri.queryParameters['messageId']) {
          case 'ok':
            req.response.add(utf8.encode('%PDF-1.7 zz'));
          case 'big':
            req.response.add(List.filled(2000, 1));
          default:
            req.response.statusCode = 410;
        }
        await req.response.close();
      });
      api = Api(cookies: FakeCookies(), origin: Uri.parse('http://localhost:${server.port}'));
    });
    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    test('200이면 파일에 다 받고 로그인 쿠키를 붙인다', () async {
      final r = await api.downloadTo('/api/messages/file?messageId=ok', File('${tmp.path}/a/b.pdf'), maxBytes: 1000);
      expect(r.ok, isTrue);
      expect(await r.file!.readAsString(), '%PDF-1.7 zz');
      expect(cookieSeen, 'sb=zz');
    });
    test('지워진 파일(410)은 받지 않는다', () async {
      final target = File('${tmp.path}/c.pdf');
      final r = await api.downloadTo('/api/messages/file?messageId=gone', target, maxBytes: 1000);
      expect(r.status, 410);
      expect(r.ok, isFalse);
      expect(await target.exists(), isFalse);
    });
    test('상한을 넘으면 멈추고 받던 파일을 지운다', () async {
      final target = File('${tmp.path}/d.pdf');
      final r = await api.downloadTo('/api/messages/file?messageId=big', target, maxBytes: 1000);
      expect(r.ok, isFalse);
      expect(await target.exists(), isFalse);
    });
  });
}
