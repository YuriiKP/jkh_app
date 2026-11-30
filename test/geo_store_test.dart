import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/geo_store.dart';
import 'package:jkh_app/routing_profile.dart';

/// Геофайлы провайдера: скачивание, кэш, ошибки, отключение.
void main() {
  late Directory root;
  var downloads = <String>[];
  var failUrl = '';
  var version = 1;

  RoutingProfile profile({int? lastUpdated = 100}) => RoutingProfile(
    name: 'Smart Routes',
    geoipUrl: 'https://example.com/geoip.dat',
    geositeUrl: 'https://example.com/geosite.dat',
    lastUpdated: lastUpdated,
  );

  Future<List<int>> fakeDownload(String url) async {
    downloads.add(url);
    if (url == failUrl) throw Exception('HTTP 404');
    return utf8.encode('version $version: $url');
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('jkh-geo-test-');
    downloads = [];
    failUrl = '';
    version = 1;
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('первое применение скачивает оба файла и отдаёт каталог', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    final source = 'https://provider.example/sub/1';

    final state = await store.applyProfile(source, profile());

    expect(state.error, isNull);
    expect(downloads, hasLength(2));
    expect(state.ready, isTrue);
    final dir = Directory(state.dir!);
    expect(File('${dir.path}/geosite.dat').existsSync(), isTrue);
    expect(File('${dir.path}/geoip.dat').existsSync(), isTrue);
    expect(store.assetDirFor(source), dir.path);
    expect(store.profileFor(source)?.name, 'Smart Routes');
  });

  test('без нового LastUpdated повторно не качает', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';

    await store.applyProfile(source, profile());
    downloads = [];
    final state = await store.applyProfile(source, profile());

    expect(downloads, isEmpty);
    expect(state.error, isNull);
    expect(state.ready, isTrue);
  });

  test('новый LastUpdated — перекачивает', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';

    await store.applyProfile(source, profile(lastUpdated: 100));
    downloads = [];
    await store.applyProfile(source, profile(lastUpdated: 200));

    expect(downloads, hasLength(2));
  });

  test('ошибка скачивания не ломает прежние файлы', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';

    final first = await store.applyProfile(source, profile(lastUpdated: 100));
    final dir = first.dir!;

    failUrl = 'https://example.com/geoip.dat';
    final failed = await store.applyProfile(source, profile(lastUpdated: 200));

    expect(failed.error, contains('404'));
    expect(Directory(dir).listSync().any((f) => f.path.endsWith('geosite.dat')),
        isTrue);
    // Файлы остаются рабочими: ядро запускается на прежней версии.
    expect(store.assetDirFor(source), dir);
  });

  test('выключение провайдера убирает каталог из подключения', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';

    await store.applyProfile(source, profile());
    await store.setEnabled(source, false);

    expect(store.assetDirFor(source), isNull);
    expect(store.stateFor(source).status, 'Выключено');
  });

  test('профиль off от провайдера — не качаем', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';

    final state = await store.applyProfile(
      source,
      const RoutingProfile(enabled: false),
    );

    expect(downloads, isEmpty);
    expect(state.status, 'Отключено провайдером');
  });

  test('без ссылок на гео ничего не скачивается', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';

    final state = await store.applyProfile(
      source,
      const RoutingProfile(name: 'Only rules'),
    );

    expect(downloads, isEmpty);
    expect(state.status, 'Нет ссылок на геофайлы');
    expect(state.dir, isNull);
  });

  test('состояние переживает перезапуск приложения', () async {
    const source = 'https://provider.example/sub/1';
    final first = await GeoStore.openForTest(root, download: fakeDownload);
    await first.applyProfile(source, profile());

    final second = await GeoStore.openForTest(root, download: fakeDownload);
    expect(second.profileFor(source)?.name, 'Smart Routes');
    expect(second.assetDirFor(source), isNotNull);
  });

  test('удаление подписки убирает её гео', () async {
    const source = 'https://provider.example/sub/1';
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    final state = await store.applyProfile(source, profile());
    final dir = Directory(state.dir!);

    await store.prune({});

    expect(dir.existsSync(), isFalse);
    expect(store.profileFor(source), isNull);
  });
  test('файлы пропали — при следующем применении качаем заново', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';
    final first = await store.applyProfile(source, profile());
    Directory(first.dir!).deleteSync(recursive: true);

    downloads = [];
    final again = await store.applyProfile(source, profile());

    expect(downloads, hasLength(2));
    expect(again.ready, isTrue);
  });

  test('после ошибки повторная попытка при обновлении подписки', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';
    failUrl = 'https://example.com/geoip.dat';
    final failed = await store.applyProfile(source, profile());
    expect(failed.error, isNotNull);

    failUrl = '';
    downloads = [];
    final retried = await store.applyProfile(source, profile());

    expect(downloads, hasLength(2), reason: 'LastUpdated тот же, но ошибка была');
    expect(retried.error, isNull);
  });

  test('syncMissing докачивает только отсутствующее', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const first = 'https://provider.example/sub/1';
    const second = 'https://provider.example/sub/2';
    await store.applyProfile(first, profile());
    await store.applyProfile(second, profile());
    Directory(store.stateFor(second).dir!).deleteSync(recursive: true);

    downloads = [];
    await store.syncMissing();

    expect(downloads, hasLength(2), reason: 'только вторая подписка');
    expect(store.assetDirFor(first), isNotNull);
    expect(store.assetDirFor(second), isNotNull);
  });

  test('syncMissing не трогает выключенные профили', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';
    final state = await store.applyProfile(source, profile());
    final dir = Directory(state.dir!);
    await store.setEnabled(source, false);
    dir.deleteSync(recursive: true);

    downloads = [];
    await store.syncMissing();

    expect(downloads, isEmpty);
  });

  test('Routing-Geo-Update-Interval: устаревшие гео перекачиваются', () async {
    const source = 'https://provider.example/sub/1';
    var now = DateTime(2026, 1, 1, 12);
    final store = await GeoStore.openForTest(
      root,
      download: fakeDownload,
      now: () => now,
    );
    // Провайдер просит проверять геофайлы раз в сутки.
    final periodic = RoutingProfile(
      name: 'Smart Routes',
      geoipUrl: 'https://example.com/geoip.dat',
      geositeUrl: 'https://example.com/geosite.dat',
      lastUpdated: 100,
      geoUpdateHours: 24,
    );
    await store.applyProfile(source, periodic);
    downloads = [];

    // Через час — ещё свежие, ничего не качаем.
    now = now.add(const Duration(hours: 1));
    await store.applyProfile(source, periodic);
    expect(downloads, isEmpty);

    // Через сутки — перекачиваем, хотя LastUpdated не менялся.
    now = now.add(const Duration(hours: 24));
    final state = await store.applyProfile(source, periodic);
    expect(downloads, hasLength(2));
    expect(state.error, isNull);
  });

  test('syncMissing перекачивает устаревшие гео при запуске', () async {
    const source = 'https://provider.example/sub/1';
    var now = DateTime(2026, 1, 1, 12);
    final store = await GeoStore.openForTest(
      root,
      download: fakeDownload,
      now: () => now,
    );
    await store.applyProfile(
      source,
      RoutingProfile(
        name: 'Smart Routes',
        geoipUrl: 'https://example.com/geoip.dat',
        geositeUrl: 'https://example.com/geosite.dat',
        lastUpdated: 100,
        geoUpdateHours: 6,
      ),
    );
    downloads = [];
    now = now.add(const Duration(hours: 7));

    await store.syncMissing();

    expect(downloads, hasLength(2), reason: 'период проверки истёк');
  });

  test('без LastUpdated скачанные геофайлы всё равно используются', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';
    final state = await store.applyProfile(
      source,
      const RoutingProfile(
        name: 'Без версии',
        geoipUrl: 'https://example.com/geoip.dat',
        geositeUrl: 'https://example.com/geosite.dat',
      ),
    );

    expect(state.error, isNull);
    expect(state.ready, isTrue, reason: 'файлы скачаны — каталог готов');
    expect(state.dir, isNotNull);
    expect(store.assetDirFor(source), state.dir);
  });

  test('routing: off выключает ранее скачанные геофайлы', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';
    await store.applyProfile(source, profile(lastUpdated: 100));
    expect(store.assetDirFor(source), isNotNull);

    await store.applyProfile(source, const RoutingProfile(enabled: false));

    expect(store.assetDirFor(source), isNull);
    expect(store.stateFor(source).status, 'Отключено провайдером');
  });

  test('свой профиль с ошибкой не подменяется чужим общим', () async {
    final store = await GeoStore.openForTest(root, download: fakeDownload);
    const source = 'https://provider.example/sub/1';
    await store.applyProfile(GeoStore.globalKey, profile());
    expect(store.assetDirFor(source), isNotNull, reason: 'чужого профиля нет');

    failUrl = 'https://example.com/geoip.dat';
    await store.applyProfile(source, profile());

    expect(store.assetDirFor(source), isNull);
  });
}