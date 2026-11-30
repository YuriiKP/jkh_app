import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import 'add_subscription.dart';
import 'app_theme.dart';
import 'config.dart';
import 'flag_icon.dart';
import 'models.dart';
import 'paper.dart';
import 'parser.dart';
import 'ping.dart';
import 'geo_store.dart';
import 'provider_traffic.dart';
import 'routing_profile.dart';
import 'server_info.dart';
import 'server_link.dart';
import 'settings_sheet.dart';
import 'store.dart';
import 'vpn_config.dart';
import 'vpn_service.dart';

final RegExp _directLink = RegExp(
  r'^(vless|vmess|trojan|ss|hysteria2|hy2)://',
  caseSensitive: false,
);

class _SubscriptionResult {
  final List<Server> servers;
  final String? announce;

  /// Заголовок подписки из ответа провайдера (`Profile-Title`).
  final String? title;

  /// Профиль маршрутизации (Happ/Incy) со ссылками на геофайлы провайдера.
  final RoutingProfile? routing;

  /// Израсходованный трафик и лимит из `Subscription-Userinfo`.
  final TrafficInfo? traffic;

  const _SubscriptionResult(
    this.servers, {
    this.announce,
    this.title,
    this.routing,
    this.traffic,
  });
}

/// Декодирует значение заголовка вроде `Announce: base64:...`.
String? _decodeHeaderValue(String? value) {
  if (value == null || value.trim().isEmpty) return null;
  final trimmed = value.trim();
  if (trimmed.startsWith('base64:')) {
    try {
      return utf8.decode(base64Decode(trimmed.substring(7))).trim();
    } catch (_) {
      return null;
    }
  }
  return trimmed;
}

/// Причина отказа подписки. Pasarguard кладёт её в `detail` JSON-ответа, и
/// без этого текста пользователь видит только «часть подписок».
String subscriptionFailure(int status, String body) {
  var detail = '';
  try {
    final value = jsonDecode(body);
    if (value is Map) detail = '${value['detail'] ?? value['message'] ?? ''}';
  } catch (_) {
    // Тело не JSON — остаётся только код ответа.
  }
  detail = detail.trim();
  if (detail.toLowerCase().contains('device limit')) {
    return 'провайдер считает это устройство лишним (Device limit reached) — '
        'отвяжите старое устройство в панели провайдера';
  }
  return detail.isEmpty ? 'HTTP $status' : 'HTTP $status · $detail';
}

/// `scheme://host[:port]` подписки — идентификатор провайдера для HWID.
/// Для обычных ссылок и локальных конфигов возвращает `null`.
String? sourceOrigin(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  return '${uri.scheme}://${uri.host}'
      '${uri.hasPort ? ':${uri.port}' : ''}';
}

/// HTTP-клиент подписки: подменяется в тестах, чтобы проверить заголовки
/// провайдера (трафик, маршрутизация) без реальной сети.
@visibleForTesting
http.Client? debugSubscriptionClient;

/// Какой сервер считать выбранным после обновления списка.
///
/// 1. Если сервер ещё есть в подписке — берём его свежий экземпляр (иначе
///    подсветка выбранной строки терялась после каждого обновления).
/// 2. Если сервера больше нет, но туннель поднят — оставляем прежний: иначе
///    кнопка «Отключиться» станет недоступной.
/// 3. Если выбора ещё нет — восстанавливаем сохранённый ключ (последний
///    выбранный сервер переживает перезапуск приложения).
/// 4. Иначе — первая строка с настоящим адресом.
Server? nextSelection(
  List<Server> servers,
  Server? current, {
  required bool connected,
  String? savedKey,
}) {
  var target = current;
  if (target == null && savedKey != null) {
    for (final server in servers) {
      if (server.key == savedKey) {
        target = server;
        break;
      }
    }
  }
  if (target != null) {
    for (final server in servers) {
      if (server.key == target.key) return server;
    }
    if (connected) return target;
  } else if (connected) {
    return null;
  }
  return firstEndpoint(servers);
}

/// Первая строка с настоящим адресом (заглушки провайдера не выбираем).
Server? firstEndpoint(List<Server> servers) {
  for (final server in servers) {
    if (server.hasEndpoint) return server;
  }
  return null;
}

class HomeScreen extends StatefulWidget {
  final ValueChanged<bool>? onThemeChanged;
  const HomeScreen({super.key, this.onThemeChanged});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _store = SettingsStore();
  final _vpn = VpnController();

  AppSettings _settings = const AppSettings();
  List<Server> _servers = [];

  /// Последний успешный список по каждой подписке. Если обновление не удалось,
  /// старые серверы остаются в списке — иначе подключённым нечем отключиться.
  final Map<String, List<Server>> _lastGood = {};

  /// Всё, что относится к конкретной подписке: заголовок из `Profile-Title`,
  /// объявление провайдера, текст ошибки и идёт ли обновление.
  final Map<String, String?> _titles = {};
  final Map<String, String?> _announces = {};
  final Map<String, String> _sourceErrors = {};
  final Set<String> _refreshing = {};

  /// Геофайлы провайдеров (профили маршрутизации Happ/Incy).
  GeoStore? _geo;
  Future<GeoStore?>? _geoFuture;
  final Map<String, String> _geoErrors = {};

  /// Трафик провайдера из заголовка подписки (used/total/expire).
  final Map<String, TrafficInfo> _traffic = {};

  String _search = '';
  final Map<String, bool> _collapsed = {};
  Server? _selected;
  bool _loading = true;
  String? _notice;
  String _coreVersion = '—';
  bool _pinging = false;

  AppLinks? _appLinks;
  StreamSubscription<Uri>? _linkSub;
  Timer? _statusTimer;
  Timer? _metricsTimer;
  Timer? _refreshTimer;
  VpnMetrics? _metrics;

  @override
  void initState() {
    super.initState();
    _vpn.addListener(_onVpn);
    _init();
    _initLinks();
    _statusTimer = Timer.periodic(
      const Duration(milliseconds: 1100),
      (_) => _vpn.refreshStatus(),
    );
    _metricsTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshMetrics(),
    );
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _metricsTimer?.cancel();
    _refreshTimer?.cancel();
    _linkSub?.cancel();
    _vpn.removeListener(_onVpn);
    _vpn.dispose();
    super.dispose();
  }

  Future<void> _refreshMetrics() async {
    if (!_vpn.connected) {
      if (_metrics != null && mounted) setState(() => _metrics = null);
      return;
    }
    final metrics = await _vpn.metrics();
    if (mounted) setState(() => _metrics = metrics);
  }

  Future<void> _initLinks() async {
    try {
      _appLinks = AppLinks();
      _linkSub = _appLinks!.uriLinkStream.listen(_handleLink, onError: (_) {});
      final initial = await _appLinks!.getInitialLink();
      if (initial != null) _handleLink(initial);
    } catch (_) {
      // На платформах без app_links диплинки просто недоступны.
    }
  }

  /// Одна и та же ссылка приходит дважды (initial link + поток) — не дублируем.
  String? _lastLink;
  DateTime? _lastLinkAt;

  void _handleLink(Uri uri) {
    final link = uri.toString();
    final now = DateTime.now();
    final previous = _lastLinkAt;
    if (link == _lastLink &&
        previous != null &&
        now.difference(previous) < const Duration(seconds: 3)) {
      return;
    }
    _lastLink = link;
    _lastLinkAt = now;
    final routing = parseRoutingDeepLink(link);
    if (routing != null) {
      unawaited(_applyRoutingLink(routing));
      return;
    }
    final payload = importPayload(link);
    if (payload != null) _addSource(payload);
  }

  /// Диплинк маршрутизации: `jkh://routing/onadd/<base64>` или `…/off`.
  Future<void> _applyRoutingLink(RoutingDeepLink link) async {
    final geo = await _ensureGeo();
    if (geo == null) {
      if (mounted) {
        setState(() => _notice = 'Не удалось открыть хранилище гео.');
      }
      return;
    }
    if (link.off) {
      await geo.setRoutingEnabled(false);
      if (!mounted) return;
      setState(() => _notice = 'Маршрутизация провайдеров отключена.');
      return;
    }
    final profile = link.profile;
    if (profile == null) return;
    await geo.setRoutingEnabled(true);
    final state = await geo.applyProfile(
      GeoStore.globalKey,
      profile,
      force: true,
    );
    if (!mounted) return;
    final error = state.error;
    setState(() {
      _notice = error == null
          ? 'Профиль маршрутизации «${profile.name}» добавлен.'
          : 'Профиль добавлен, но геофайлы не скачались: $error';
    });
  }

  void _onVpn() {
    if (mounted) setState(() {});
  }

  Future<void> _init() async {
    final settings = await _store.load();
    setState(() => _settings = settings);
    // Геофайлы провайдеров готовим в фоне: первый экран не ждёт диск/сеть.
    unawaited(_ensureGeo());
    widget.onThemeChanged?.call(settings.darkTheme);
    // Подписки, добавленные до обновления, продолжают ходить со своим прежним
    // HWID — иначе провайдер увидел бы новое устройство.
    for (final source in settings.sources) {
      final origin = sourceOrigin(source);
      if (origin != null) await _store.keepLegacyHwid(origin);
    }
    _loadCoreVersion();
    _scheduleRefresh();
    await _refresh();
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    final minutes = _settings.subscriptionRefreshMinutes;
    if (minutes <= 0) return;
    _refreshTimer = Timer.periodic(
      Duration(minutes: minutes),
      (_) => _refresh(),
    );
  }

  Future<void> _loadCoreVersion() async {
    final version = await _vpn.coreVersion();
    if (mounted && version != null && version.isNotEmpty) {
      setState(() => _coreVersion = version);
    }
  }

  Future<void> _refresh() async {
    // Блоки провайдеров видны сразу, у каждого свой кружок обновления —
    // поэтому ставим `_refreshing` на все подписки до первой загрузки.
    setState(() {
      _loading = true;
      _refreshing.addAll(_settings.sources);
    });
    _pruneRemovedSources();
    for (final source in _settings.sources) {
      await _loadSource(source);
      if (!mounted) return;
      // Серверы подписки показываем сразу: остальные ещё грузятся.
      setState(() {
        _refreshing.remove(source);
        _rebuildServers();
      });
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  /// Обновляет одну подписку — кнопка в шапке блока провайдера.
  Future<void> _refreshSource(String source) async {
    if (_refreshing.contains(source)) return;
    setState(() => _refreshing.add(source));
    await _loadSource(source);
    if (!mounted) return;
    setState(() {
      _refreshing.remove(source);
      _rebuildServers();
    });
  }

  /// Тянет одну подписку. При ошибке её прежний список остаётся в UI.
  Future<void> _loadSource(String source) async {
    try {
      final result = await _fetchSource(source);
      _lastGood[source] = result.servers;
      _titles[source] = result.title;
      _announces[source] = result.announce;
      final traffic = result.traffic;
      if (traffic == null || !traffic.hasData) {
        _traffic.remove(source);
      } else {
        _traffic[source] = traffic;
      }
      _sourceErrors.remove(source);
      // Геофайлы провайдера качаем в фоне: без них конфиг может не запуститься.
      unawaited(_syncGeo(source, result.routing));
    } catch (e) {
      _sourceErrors[source] = _errorText(e);
    }
  }

  /// Открывает хранилище геофайлов один раз за запуск.
  Future<GeoStore?> _ensureGeo() {
    return _geoFuture ??= () async {
      try {
        final store = await GeoStore.instance();
        await store.prune({..._settings.sources, GeoStore.globalKey});
        _geo = store;
        // Докачиваем геофайлы, которых нет (например, после сбоя или удаления).
        unawaited(store.syncMissing());
        return store;
      } catch (_) {
        return null;
      }
    }();
  }

  /// Сохраняет профиль маршрутизации и при необходимости скачивает геофайлы.
  Future<void> _syncGeo(String source, RoutingProfile? profile) async {
    final geo = _geo ?? await _ensureGeo();
    if (geo == null) return;
    final state = await geo.applyProfile(source, profile);
    if (!mounted) return;
    setState(() {
      if (state.error == null) {
        _geoErrors.remove(source);
      } else {
        _geoErrors[source] = 'Геофайлы провайдера: ${state.error}';
      }
    });
  }

  /// Каталог геофайлов провайдера, если они уже скачаны.
  String? _assetDirForSource(String source) => _geo?.assetDirFor(source);

  /// Перед подключением убеждаемся, что геофайлы провайдера на месте.
  Future<void> _prepareGeoFor(Server server) async {
    final source = _sourceOf(server);
    if (source == null) return;
    final geo = await _ensureGeo();
    if (geo == null) return;
    // Профиль своей подписки важнее общего из диплинка.
    final own = geo.profileFor(source);
    final key = own != null ? source : GeoStore.globalKey;
    final profile = own ?? geo.profileFor(GeoStore.globalKey);
    if (profile == null || !profile.enabled || !profile.hasBothGeos) return;
    final state = geo.stateFor(key);
    if (state.dir != null && state.error == null) return;
    if (mounted) {
      setState(() => _notice = 'Скачиваем геофайлы провайдера…');
    }
    final result = await geo.applyProfile(key, profile);
    if (!mounted) return;
    setState(() {
      _notice = result.error;
      if (result.error == null) {
        _geoErrors.remove(source);
      } else {
        _geoErrors[source] = 'Геофайлы провайдера: ${result.error}';
      }
    });
  }

  /// Из какой подписки пришёл сервер (для геофайлов).
  String? _sourceOf(Server server) {
    for (final entry in _lastGood.entries) {
      if (entry.value.any((item) => item.key == server.key)) {
        return entry.key;
      }
    }
    return null;
  }

  /// Текст ошибки без технического префикса («Exception: », «FormatException: »).
  static String _errorText(Object error) {
    if (error is FormatException) return error.message;
    return error.toString().replaceFirst(RegExp(r'^\w*Exception: '), '');
  }

  void _rebuildServers() {
    final all = [for (final source in _settings.sources) ...?_lastGood[source]];
    _servers = all;
    // После перезапуска подсветка и кнопка «Подключиться» должны стоять на
    // последнем выбранном сервере, а не на первой строке списка.
    _selected = nextSelection(
      all,
      _selected,
      connected: _vpn.connected,
      savedKey: _settings.selectedServerKey,
    );
  }

  /// Запоминает выбранный сервер для следующего запуска приложения.
  Future<void> _rememberSelection(Server? server) async {
    final key = server?.key;
    if (key == null || key == _settings.selectedServerKey) return;
    final next = _settings.copyWith(selectedServerKey: key);
    if (mounted) setState(() => _settings = next);
    await _store.save(next);
  }

  /// Сворачивает/разворачивает блок провайдера и сохраняет это состояние.
  Future<void> _setProviderCollapsed(String source, bool collapsed) async {
    final next = _settings.collapsedProviders.toSet();
    if (collapsed) {
      next.add(source);
    } else {
      next.remove(source);
    }
    final settings = _settings.copyWith(collapsedProviders: next.toList());
    setState(() => _settings = settings);
    await _store.save(settings);
  }

  void _forgetSource(String source) {
    _lastGood.remove(source);
    _titles.remove(source);
    _announces.remove(source);
    _sourceErrors.remove(source);
    _traffic.remove(source);
    _geoErrors.remove(source);
    _refreshing.remove(source);
    // Геофайлы и запись о профиле удалённой подписки больше не нужны.
    final geo = _geo;
    if (geo != null) unawaited(geo.forget(source));
    if (_settings.collapsedProviders.contains(source)) {
      final next = _settings.copyWith(
        collapsedProviders: _settings.collapsedProviders
            .where((item) => item != source)
            .toList(),
      );
      _settings = next;
      _store.save(next);
    }
  }

  void _pruneRemovedSources() {
    final known = <String>{
      ..._lastGood.keys,
      ..._titles.keys,
      ..._announces.keys,
    };
    for (final source in known) {
      if (!_settings.sources.contains(source)) _forgetSource(source);
    }
    _sourceErrors.removeWhere((s, _) => !_settings.sources.contains(s));
    final stale = _settings.collapsedProviders
        .where((s) => !_settings.sources.contains(s))
        .toList();
    if (stale.isNotEmpty) {
      final next = _settings.copyWith(
        collapsedProviders: _settings.collapsedProviders
            .where((s) => !stale.contains(s))
            .toList(),
      );
      _settings = next;
      _store.save(next);
    }
  }

  Future<_SubscriptionResult> _fetchSource(String source) async {
    if (_directLink.hasMatch(source)) {
      return _SubscriptionResult(parseSubscription(source));
    }
    if (!source.startsWith('http://') && !source.startsWith('https://')) {
      // Импортированный из файла/буфера сырой конфиг.
      return _SubscriptionResult(parseSubscription(source));
    }
    final uri = Uri.parse(source);
    final hwid = await _store.providerId(sourceOrigin(source) ?? '$uri');
    // Просим полный Xray JSON: в нём есть «Автовыбор», торрент-профиль и описание.
    final request = uri.query.contains('format=')
        ? uri
        : uri.replace(
            query: uri.query.isEmpty
                ? 'format=xray-json'
                : '${uri.query}&format=xray-json',
          );
    final headers = {
      // Happ держим для сторонних провайдеров: с ним отдаётся Xray JSON.
      'User-Agent': userAgent(),
      'Accept': 'application/json',
      'X-HWID': hwid,
    };
    final client = debugSubscriptionClient;
    final response =
        await (client == null
                ? http.get(request, headers: headers)
                : client.get(request, headers: headers))
            .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception(
        subscriptionFailure(
          response.statusCode,
          utf8.decode(response.bodyBytes, allowMalformed: true),
        ),
      );
    }
    final body = utf8.decode(response.bodyBytes);
    // Профиль маршрутизации: заголовок `routing` или строка в теле подписки.
    // Тело может быть base64 — разворачиваем его тем же правилом, что парсер.
    final text = subscriptionText(body);
    final headerHours = parseGeoUpdateHours(
      response.headers['routing-geo-update-interval'],
    );
    final geoHours = headerHours > 0 ? headerHours : parseGeoIntervalBody(text);
    final routing =
        parseRoutingProfile(
          response.headers['routing'],
          geoUpdateHours: geoHours,
        ) ??
        parseRoutingBody(text, geoUpdateHours: geoHours);
    return _SubscriptionResult(
      parseSubscription(body),
      announce: _decodeHeaderValue(response.headers['announce']),
      title: _decodeHeaderValue(response.headers['profile-title']),
      routing: routing,
      traffic: TrafficInfo.parse(response.headers['subscription-userinfo']),
    );
  }

  Future<void> _toggleVpn() async {
    if (_vpn.busy) return;
    if (_vpn.connected) {
      await _vpn.disconnect();
      return;
    }
    final server = _selected;
    if (server == null) {
      setState(() => _notice = 'Сначала выберите сервер.');
      return;
    }
    final blocker = _connectBlocker();
    if (blocker != null) {
      setState(() => _notice = blocker);
      return;
    }
    setState(() => _notice = null);
    await _prepareGeoFor(server);
    await _vpn.connect(
      server,
      splitMode: _settings.splitMode,
      splitApps: _settings.splitApps,
      assetDir: _assetDirForSource(_sourceOf(server) ?? ''),
    );
  }

  /// Причина, по которой подключаться с текущими настройками нельзя.
  String? _connectBlocker() {
    if (_settings.splitMode == SplitMode.only && _settings.splitApps.isEmpty) {
      return 'В режиме «только выбранные» отметьте хотя бы одно приложение.';
    }
    return null;
  }

  /// Перезапускает туннель: native читает маршрутизацию приложений только на
  /// старте, поэтому новые настройки иначе не применятся.
  Future<void> _reconnectTunnel() async {
    final server = _selected ?? _vpn.selected;
    if (server == null || !_vpn.connected) return;
    if (_connectBlocker() != null) return;
    await _vpn.disconnect();
    if (!mounted) return;
    await _prepareGeoFor(server);
    await _vpn.connect(
      server,
      splitMode: _settings.splitMode,
      splitApps: _settings.splitApps,
      assetDir: _assetDirForSource(_sourceOf(server) ?? ''),
    );
  }

  Future<void> _openAdd() async {
    final source = await showAddSubscription(context);
    if (source == null || source.isEmpty) return;
    await _addSource(source);
  }

  Future<void> _addSource(String source) async {
    if (source.isEmpty || _settings.sources.contains(source)) return;
    final next = _settings.copyWith(sources: [..._settings.sources, source]);
    setState(() => _settings = next);
    await _store.save(next);
    await _refreshSource(source);
  }

  Future<void> _openSettings() async {
    await showDialog<void>(
      context: context,
      builder: (_) => SettingsSheet(
        settings: _settings,
        coreVersion: _coreVersion,
        geo: _ensureGeo,
        sourceTitle: _providerTitle,
        onChanged: (next) {
          final previous = _settings;
          final reschedule =
              next.subscriptionRefreshMinutes !=
              previous.subscriptionRefreshMinutes;
          final themeChanged = next.darkTheme != previous.darkTheme;
          // Маршрутизация приложений уходит в native только при подключении —
          // чтобы настройка не осталась «на бумаге», туннель перезапускаем.
          final reconnect =
              _vpn.connected &&
              (next.splitMode != previous.splitMode ||
                  !listEquals(next.splitApps, previous.splitApps));
          setState(() => _settings = next);
          _store.save(next);
          // Перестраивать MaterialApp на каждый переключатель незачем.
          if (themeChanged) widget.onThemeChanged?.call(next.darkTheme);
          if (reschedule) _scheduleRefresh();
          if (reconnect) unawaited(_reconnectTunnel());
        },
        onRemoveSource: (source) async {
          final confirm = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: cardColor(ctx),
              title: const Text('Удалить источник?'),
              content: Text(source, overflow: TextOverflow.ellipsis),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Отмена'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Удалить'),
                ),
              ],
            ),
          );
          if (confirm != true) return false;
          final next = _settings.copyWith(
            sources: _settings.sources.where((s) => s != source).toList(),
          );
          setState(() {
            _settings = next;
            _forgetSource(source);
            _rebuildServers();
          });
          // `_forgetSource` мог дополнительно почистить свёрнутые блоки.
          await _store.save(_settings);
          return true;
        },
      ),
    );
  }

  Future<void> _pingOne(Server server) async {
    final ms = await pingServer(server);
    if (!mounted) return;
    setState(() => server.pingMs = ms);
  }

  Future<void> _pingAll() async {
    if (_pinging) return;
    setState(() => _pinging = true);
    await Future.wait(_servers.map(_pingOne));
    if (mounted) setState(() => _pinging = false);
  }

  /// Пинг только серверов одной подписки — кнопка в шапке блока.
  Future<void> _pingSource(String source) async {
    if (_pinging) return;
    final servers = _lastGood[source] ?? const <Server>[];
    if (servers.isEmpty) return;
    setState(() => _pinging = true);
    await Future.wait(servers.map(_pingOne));
    if (mounted) setState(() => _pinging = false);
  }

  Future<void> _autoSelect() async {
    final candidates = _servers.where((s) => s.hasEndpoint).toList();
    if (candidates.isEmpty) return;
    final blocker = _connectBlocker();
    if (blocker != null) {
      setState(() => _notice = blocker);
      return;
    }
    final best = [...candidates]
      ..sort((a, b) => (a.pingMs ?? 1 << 30).compareTo(b.pingMs ?? 1 << 30));
    setState(() => _selected = best.first);
    await _rememberSelection(best.first);
    await _prepareGeoFor(best.first);
    await _vpn.switchTo(
      best.first,
      splitMode: _settings.splitMode,
      splitApps: _settings.splitApps,
      assetDir: _assetDirForSource(_sourceOf(best.first) ?? ''),
    );
  }

  /// Выбор сервера в списке. Если VPN уже подключён — переподключаемся на него.
  Future<void> _selectServer(Server server) async {
    if (_vpn.busy || _selected == server) return;
    setState(() => _selected = server);
    await _rememberSelection(server);
    if (_vpn.connected) {
      final blocker = _connectBlocker();
      if (blocker != null) {
        setState(() => _notice = blocker);
        return;
      }
      await _prepareGeoFor(server);
      await _vpn.switchTo(
        server,
        splitMode: _settings.splitMode,
        splitApps: _settings.splitApps,
        assetDir: _assetDirForSource(_sourceOf(server) ?? ''),
      );
    }
  }

  /// Серверы одной подписки с учётом поиска.
  List<Server> _visibleServers(String source) {
    final servers = _lastGood[source] ?? const <Server>[];
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return servers;
    return servers.where((s) => s.name.toLowerCase().contains(query)).toList();
  }

  /// Заголовок блока подписки: `Profile-Title` провайдера, иначе хост ссылки.
  String _providerTitle(String source) {
    final title = _titles[source]?.trim();
    if (title != null && title.isNotEmpty) return title;
    final uri = Uri.tryParse(source);
    if (uri != null && uri.hasAuthority && uri.host.isNotEmpty) return uri.host;
    return 'Импортированные серверы';
  }

  /// Имя без флага-эмодзи: флаг уже показан иконкой, а Windows эмодзи-флаги
  /// не рисует.
  String _label(Server server) {
    final flag = flagEmoji(server.country);
    if (flag.isEmpty) return server.name;
    return server.name.replaceFirst(flag, '').trim();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PaperBackdrop(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth > 840
                  ? 780.0
                  : constraints.maxWidth - 5;
              return Center(
                child: SizedBox(
                  width: width,
                  height: constraints.maxHeight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 2, 0, 0),
                    child: PaperSheet(
                      child: Column(
                        children: [
                          _buildTopBar(),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 20),
                            child: PaperDivider(),
                          ),
                          Expanded(
                            child: ListView(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                              children: [
                                if (_notice != null) ...[
                                  _buildNotice(),
                                  const SizedBox(height: 14),
                                ],
                                _buildConnectionCard(),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 20),
                                  child: PaperDivider(),
                                ),
                                _buildServersSection(),
                              ],
                            ),
                          ),
                          _buildFooter(),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 10, 6),
      child: Row(
        children: [
          const WaxSeal(),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kBrandName,
                  style: const TextStyle(
                    fontFamily: kScript,
                    fontSize: 31,
                    height: 0.98,
                    fontWeight: FontWeight.w700,
                    color: Palette.ink,
                  ),
                ),
                Text(
                  kBrandTagline.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    letterSpacing: 1.5,
                    fontWeight: FontWeight.w700,
                    color: Palette.textMuted,
                  ),
                ),
                const SizedBox(height: 7),
                Container(
                  width: 58,
                  height: 2,
                  decoration: const BoxDecoration(gradient: Palette.tricolor),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Настройки',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
          IconButton(
            tooltip: 'Добавить подписку',
            icon: const Icon(Icons.add),
            onPressed: _openAdd,
          ),
        ],
      ),
    );
  }

  Widget _buildNotice() {
    return Card(
      color: Palette.goldDim,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: const BorderSide(color: Palette.borderGold),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 18, color: Palette.rust),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _notice!,
                style: const TextStyle(fontSize: 14, color: Palette.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showConfig(Server server) {
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final config = tunnelConfig(
      server,
      windows: windows,
      splitMode: _settings.splitMode,
      splitApps: _settings.splitApps,
    );
    final pretty = const JsonEncoder.withIndent('  ').convert(config);
    // Ссылка для переноса сервера в другое приложение (у балансера её нет).
    final link = serverLink(server);
    showDialog<void>(
      context: context,
      builder: (ctx) {
        final size = MediaQuery.of(ctx).size;
        return AlertDialog(
          backgroundColor: cardColor(ctx),
          title: Text(server.name, overflow: TextOverflow.ellipsis),
          content: SizedBox(
            width: size.width * 0.9 > 640 ? 640 : size.width * 0.9,
            height: size.height * 0.65,
            child: SingleChildScrollView(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SelectableText(
                  pretty,
                  style: const TextStyle(
                    fontFamily: 'JetBrainsMono',
                    fontSize: 11,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ),
          actions: [
            if (link != null)
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: link));
                  Navigator.of(ctx).pop();
                },
                child: const Text('Копировать ссылку'),
              ),
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: pretty));
                Navigator.of(ctx).pop();
              },
              child: const Text('Копировать'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Закрыть'),
            ),
          ],
        );
      },
    );
  }

  String _formatSpeed(double? bps) {
    final value = bps ?? 0;
    if (value <= 0) return '0 Мбит/с';
    final mbps = value * 8 / 1e6;
    if (mbps >= 1) return '${mbps.toStringAsFixed(1)} Мбит/с';
    final kbps = value * 8 / 1e3;
    return '${kbps.toStringAsFixed(0)} Кбит/с';
  }

  Widget _buildConnectionCard() {
    final vpn = _vpn.status;
    final selected = _selected;
    final connected = vpn.state == VpnState.connected;
    // Пока идёт подключение или отключение, кнопка показывает процесс и не
    // принимает нажатия: повторное нажатие всё равно игнорировалось бы, но
    // пользователь должен видеть, что запрос уже принят.
    final busy =
        vpn.state == VpnState.connecting || vpn.state == VpnState.disconnecting;

    final stateText = switch (vpn.state) {
      VpnState.connected => 'VPN подключён',
      VpnState.connecting => 'Подключение…',
      VpnState.disconnecting => 'Отключение…',
      VpnState.error => vpn.error ?? 'Ошибка',
      VpnState.unsupported => 'VPN не поддерживается',
      _ => 'VPN выключен',
    };
    final buttonText = switch (vpn.state) {
      VpnState.connecting => 'ПОДКЛЮЧЕНИЕ…',
      VpnState.disconnecting => 'ОТКЛЮЧЕНИЕ…',
      VpnState.connected => 'ОТКЛЮЧИТЬСЯ',
      _ => 'ПОДКЛЮЧИТЬСЯ',
    };
    final accent = switch (vpn.state) {
      VpnState.connected => Palette.active,
      VpnState.connecting || VpnState.disconnecting => Palette.goldDark,
      VpnState.error => Palette.danger,
      _ => Palette.textMuted,
    };

    return Card(
      color: paperWash(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: BorderSide(
          color: connected ? Palette.borderGold : Palette.borderCard,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: accent,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    stateText.toUpperCase(),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                      color: accent,
                    ),
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: selected == null ? null : () => _pingOne(selected),
                  icon: const Icon(Icons.refresh, size: 15),
                  label: Text(
                    selected?.pingMs != null
                        ? '${selected!.pingMs} мс'
                        : 'Пинг',
                    style: monoStyle(context, size: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                // Пустая рамка вместо флага сохраняет отступ для записей
                // без флага (служебные сообщения, названия без эмодзи).
                if (selected != null) ...[
                  SizedBox(
                    width: 24,
                    height: 18,
                    child: FlagIcon(country: selected.country, size: 24),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    selected == null ? 'Выберите сервер' : _label(selected),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1, color: Palette.borderCard),
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 17),
                backgroundColor: connected ? Palette.ink : Palette.rust,
                foregroundColor: Palette.cream,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(3),
                  side: const BorderSide(color: Palette.goldDark),
                ),
              ),
              // Отключение не зависит от выбранного сервера: если туннель
              // поднят, кнопка работает всегда.
              onPressed: busy
                  ? null
                  : (connected || selected != null ? _toggleVpn : null),
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      connected ? Icons.power_settings_new : Icons.power,
                      size: 18,
                    ),
              label: Text(
                buttonText,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                ),
              ),
            ),
            if (_servers.any((s) => s.hasEndpoint)) ...[
              const SizedBox(height: 10),
              _autoRow(),
            ],
            if (connected) ...[
              const SizedBox(height: 12),
              Text(
                '↓ ${_formatSpeed(_metrics?.downloadBps)} · ↑ ${_formatSpeed(_metrics?.uploadBps)}',
                textAlign: TextAlign.center,
                style: monoStyle(context, size: 13.5, weight: FontWeight.w700),
              ),
            ],
            if (vpn.error != null) ...[
              const SizedBox(height: 12),
              Text(
                vpn.error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Palette.danger,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildServersSection() {
    final muted =
        Theme.of(context).textTheme.bodySmall?.color ?? Palette.textMuted;
    final searchActive = _search.trim().isNotEmpty;
    final anyVisible = _settings.sources.any(
      (source) => _visibleServers(source).isNotEmpty,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              'Серверы',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
            ),
            if (_servers.isNotEmpty) ...[
              const SizedBox(width: 9),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Palette.borderGold),
                ),
                child: Text(
                  '${_servers.length}',
                  style: monoStyle(context, size: 12),
                ),
              ),
            ],
            const Spacer(),
            if (_settings.grouped && _servers.isNotEmpty) ...[
              IconButton(
                tooltip: 'Свернуть все',
                icon: const Icon(Icons.unfold_less),
                onPressed: () => setState(() {
                  for (final s in _servers) {
                    _collapsed[s.country] = true;
                  }
                }),
              ),
              IconButton(
                tooltip: 'Развернуть все',
                icon: const Icon(Icons.unfold_more),
                onPressed: () => setState(() => _collapsed.clear()),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Поиск',
                  isDense: true,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Проверить пинг',
              icon: const Icon(Icons.speed),
              onPressed: _servers.isEmpty ? null : _pingAll,
            ),
            IconButton(
              tooltip: 'Обновить подписки',
              icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _refresh,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_settings.sources.isEmpty && _loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_settings.sources.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Пока нет серверов',
                    style: TextStyle(fontWeight: FontWeight.w700),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Добавьте ссылку на подписку или сервер.',
                    style: TextStyle(color: muted),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _openAdd,
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить подписку'),
                  ),
                ],
              ),
            ),
          )
        else ...[
          ..._settings.sources.map(_buildProviderBlock),
          if (searchActive && !anyVisible && _servers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text('Ничего не найдено', style: TextStyle(color: muted)),
            ),
        ],
      ],
    );
  }

  /// Блок одной подписки: своя шапка (провайдер, объявление/ошибка), свои
  /// кнопки пинга и обновления, свои серверы.
  Widget _buildProviderBlock(String source) {
    final servers = _lastGood[source] ?? const <Server>[];
    final visible = _visibleServers(source);
    final error = _sourceErrors[source];
    final announce = _announces[source];
    final refreshing = _refreshing.contains(source);
    final open = !_settings.collapsedProviders.contains(source);
    final traffic = _traffic[source];
    // При поиске блоки без совпадений не показываем.
    if (_search.trim().isNotEmpty && visible.isEmpty) {
      return const SizedBox.shrink();
    }
    // Ошибка геофайлов важнее объявления: без них конфиг может не запуститься.
    final geoError = _geoErrors[source];
    final subtitle = (error ?? geoError ?? announce)?.trim();
    return Padding(
      key: ValueKey('provider:$source'),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            color: Palette.goldDim,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(3),
              side: const BorderSide(color: Palette.borderGold),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.only(left: 12, right: 4),
                  leading: const Icon(
                    Icons.cloud_outlined,
                    color: Palette.rust,
                  ),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          _providerTitle(source),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Palette.borderGold),
                        ),
                        child: Text(
                          '${servers.length}',
                          style: monoStyle(context, size: 11.5),
                        ),
                      ),
                    ],
                  ),
                  subtitle: subtitle == null || subtitle.isEmpty
                      ? null
                      : Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.35,
                            color: error != null ? Palette.danger : null,
                          ),
                        ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Пинг этой подписки',
                        icon: const Icon(Icons.speed, size: 20),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                        onPressed: servers.isEmpty
                            ? null
                            : () => _pingSource(source),
                      ),
                      if (refreshing)
                        const Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else
                        IconButton(
                          tooltip: 'Обновить подписку',
                          icon: const Icon(Icons.refresh, size: 20),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 34,
                            minHeight: 34,
                          ),
                          onPressed: () => _refreshSource(source),
                        ),
                      IconButton(
                        tooltip: open
                            ? 'Свернуть подписку'
                            : 'Развернуть подписку',
                        icon: Icon(
                          open ? Icons.expand_less : Icons.expand_more,
                        ),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 34,
                          minHeight: 34,
                        ),
                        onPressed: () => _setProviderCollapsed(source, open),
                      ),
                    ],
                  ),
                  onTap: () => _setProviderCollapsed(source, open),
                ),
                // Расход трафика провайдера — как в Happ: над списком серверов.
                if (traffic != null) ProviderTrafficBar(traffic: traffic),
              ],
            ),
          ),
          if (open) _serverList(visible),
        ],
      ),
    );
  }

  /// Серверы внутри блока: плоским списком или сгруппированными по странам.
  Widget _serverList(List<Server> servers) {
    if (servers.isEmpty) return const SizedBox.shrink();
    if (!_settings.grouped) {
      return Column(children: servers.map(_serverTile).toList());
    }
    final groups = <String, List<Server>>{};
    for (final server in servers) {
      groups
          .putIfAbsent(server.country.isEmpty ? '—' : server.country, () => [])
          .add(server);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final children = <Widget>[];
    for (final entry in entries) {
      final open = !(_collapsed[entry.key] ?? false);
      children.add(
        InkWell(
          onTap: () => setState(() => _collapsed[entry.key] = open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 13.5,
                  child: FlagIcon(
                    country: entry.key == '—' ? '' : entry.key,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${entry.key == '—' ? 'Без страны' : entry.key} · '
                  '${entry.value.length}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                const Spacer(),
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
              ],
            ),
          ),
        ),
      );
      if (open) children.addAll(entry.value.map(_serverTile));
    }
    return Column(children: children);
  }

  Widget _autoRow() {
    return Card(
      color: Palette.goldDim,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: const BorderSide(color: Palette.borderGold),
      ),
      child: ListTile(
        leading: const Icon(Icons.bolt, color: Palette.rust),
        title: const Text(
          'Автовыбор',
          textAlign: TextAlign.center,
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: const Text(
          'Самый быстрый из всех подписок',
          textAlign: TextAlign.center,
          style: TextStyle(fontStyle: FontStyle.italic, fontSize: 12.5),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _autoSelect,
      ),
    );
  }

  Widget _serverTile(Server server) {
    final selected = _selected == server;
    // Сравниваем по ключу: после обновления подписки экземпляры серверов новые.
    final connected = _vpn.connected && _vpn.selected?.key == server.key;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? Palette.goldDim : Colors.transparent,
        border: Border(
          left: BorderSide(
            color: selected ? Palette.rust : Colors.transparent,
            width: 2,
          ),
          bottom: const BorderSide(color: Palette.borderCard),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          dense: true,
          contentPadding: const EdgeInsets.only(left: 12, right: 4),
          leading: SizedBox(
            width: 24,
            height: 18,
            child: FlagIcon(country: server.country, size: 24),
          ),
          title: Text(
            _label(server),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: connected ? FontWeight.w700 : FontWeight.w400,
              fontSize: 15.5,
            ),
          ),
          subtitle: _serverSubtitle(server),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (connected) ...[const InkCheck(), const SizedBox(width: 8)],
              if (server.pingMs != null)
                Text(
                  '${server.pingMs} мс',
                  style: monoStyle(context, size: 12),
                ),
              IconButton(
                tooltip: 'Конфигурация',
                icon: const Icon(Icons.chevron_right, size: 20),
                onPressed: () => _showConfig(server),
              ),
            ],
          ),
          onTap: () => _selectServer(server),
        ),
      ),
    );
  }

  /// Мелкая подпись под именем: протокол, транспорт, защита.
  Widget? _serverSubtitle(Server server) {
    final text = serverSubtitle(server);
    if (text.isEmpty) return null;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 11.5,
        color: Palette.textMuted,
        height: 1.2,
      ),
    );
  }

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Column(
        children: [
          const PaperDivider(height: 12),
          const SizedBox(height: 8),
          Text(
            '$kBrandName $kAppVersion · $importHint',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: kSerif,
              fontStyle: FontStyle.italic,
              fontSize: 14,
              height: 1.35,
              color: Palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
