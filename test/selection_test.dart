import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/home_screen.dart';
import 'package:jkh_app/models.dart';

Server _server(String key, {String? host = 'example.com'}) => Server(
  name: key,
  country: 'DE',
  host: host,
  port: host == null ? null : 443,
  outbound: const {},
  key: key,
);

void main() {
  test('сервер есть в обновлённом списке — берём свежий экземпляр', () {
    final old = _server('a');
    final fresh = _server('a');

    final picked = nextSelection([fresh], old, connected: false);

    expect(identical(picked, fresh), isTrue, reason: 'подсветка строки');
  });

  test('сервер убрали из подписки, туннель поднят — оставляем прежний', () {
    final old = _server('a');

    final picked = nextSelection([_server('b')], old, connected: true);

    expect(identical(picked, old), isTrue, reason: 'иначе нечем отключиться');
  });

  test('сервер убрали, туннель не поднят — берём первый настоящий', () {
    final stub = _server('stub', host: '0.0.0.0');
    final real = _server('b');

    final picked = nextSelection([stub, real], _server('a'), connected: false);

    expect(picked?.key, 'b');
  });

  test('выбирать нечего — null', () {
    expect(nextSelection(<Server>[], null, connected: false), isNull);
    expect(
      nextSelection([_server('stub', host: '0.0.0.0')], null, connected: false),
      isNull,
    );
  });

  test('ничего не выбрано, туннель поднят — выбор не навязываем', () {
    expect(nextSelection([_server('a')], null, connected: true), isNull);
  });
}
