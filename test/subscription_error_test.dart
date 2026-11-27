import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/home_screen.dart';

/// Ошибка подписки должна объяснять причину, а не только код ответа:
/// Pasarguard пишет её в `detail`.
void main() {
  test('лимит устройств показывается по-человечески', () {
    final text = subscriptionFailure(403, '{"detail":"Device limit reached"}');

    expect(text, contains('устройство'));
    expect(text, contains('отвяжите'));
    expect(text, isNot(contains('HTTP 403')));
  });

  test('прочие причины — код и текст провайдера', () {
    expect(
      subscriptionFailure(403, '{"detail":"HWID header required"}'),
      'HTTP 403 · HWID header required',
    );
  });

  test('не-JSON тело не ломает разбор', () {
    expect(subscriptionFailure(502, '<html>Bad Gateway</html>'), 'HTTP 502');
    expect(subscriptionFailure(500, ''), 'HTTP 500');
  });
}
