import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/open_path.dart';
import '../../theme/glass.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import '../assistant/assistant_controller.dart';
import 'model_meta.dart';
import 'provider_presets.dart';
import '../../l10n/l10n.dart';

final _apiLabels = {
  'openai-completions': l10n.apiOpenaiCompatible,
  'openai-responses': 'OpenAI Responses',
  'anthropic-messages': 'Anthropic Messages',
  'google-generative-ai': 'Google Gemini',
};

/// Steps 2–3 of the guided flow: connect (key, endpoint), choose models
/// (pulled from the provider and enriched by models.dev), then save and test.
class ProviderSetupPage extends StatefulWidget {
  const ProviderSetupPage.preset({
    super.key,
    required ProviderPreset this.preset,
  }) : entry = null,
       provider = null;
  const ProviderSetupPage.catalog({
    super.key,
    required Map<String, dynamic> this.entry,
  }) : preset = null,
       provider = null;
  const ProviderSetupPage.existing({
    super.key,
    required Map<String, dynamic> this.provider,
  }) : preset = null,
       entry = null;
  const ProviderSetupPage.blank({super.key})
    : preset = null,
      entry = null,
      provider = null;

  final ProviderPreset? preset;
  final Map<String, dynamic>? entry; // models.dev provider
  final Map<String, dynamic>? provider; // already configured (describe() entry)

  @override
  State<ProviderSetupPage> createState() => _ProviderSetupPageState();
}

class _ProviderSetupPageState extends State<ProviderSetupPage> {
  final _key = TextEditingController();
  final _base = TextEditingController();
  final _id = TextEditingController();
  final _q = TextEditingController();
  final _manual = TextEditingController();
  String _api = 'openai-completions';
  String? _catalogId;
  String _name = '';
  String _keyUrl = '';
  String? _networkLogo;
  bool _builtin = false;
  bool _needsKey = true;
  bool _isNew = true;
  bool _showKey = false;
  bool _advanced = false;

  /// Chosen models for custom endpoints, in insertion order.
  final Map<String, Map<String, dynamic>> _chosen = {};
  List<Map<String, dynamic>>? _offered;
  String _offeredFrom = '';
  bool _loadingModels = false;
  // Model lists answer one endpoint; a reply for an earlier one is dropped.
  int _modelRequest = 0;
  String? _modelsError;

  bool _saving = false;
  bool _testing = false;
  String? _test;
  // Null: saved without a test.
  bool? _testOk = false;

  /// The connection method the user is looking at; null follows the saved one.
  bool? _useAccountChoice;
  bool get _useAccount => _accountCapable && (_useAccountChoice ?? _account);

  bool _loggingIn = false;
  Future<void> _loginGPT() async {
    if (_loggingIn) return;
    setState(() => _loggingIn = true);
    final assistant = context.read<AssistantController>();
    try {
      final started = await assistant.app.api.post('/agent/openai-login');
      if (started['status'] == 'done') {
        await assistant.loadModels();
        if (mounted) {
          _key.clear();
          setState(() => _isNew = false);
        }
        if (mounted)
          showToast(context, l10n.gptLoginDone, kind: ToastKind.success);
        return;
      }
      final url = Uri.parse(started['url'] as String);
      if (url.scheme != 'https' ||
          url.host != 'auth.openai.com' ||
          !await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw StateError(l10n.gptLoginFailed);
      }
      for (var i = 0; mounted && i < 155; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        final status = await assistant.app.api.get('/agent/openai-login');
        if (status['status'] == 'done') {
          await assistant.loadModels();
          if (mounted) {
            _key.clear();
            setState(() => _isNew = false);
          }
          if (mounted)
            showToast(context, l10n.gptLoginDone, kind: ToastKind.success);
          return;
        }
        if (status['status'] == 'idle') {
          if (mounted) showToast(context, l10n.gptLoginRestarted);
          return;
        }
        if (status['status'] == 'error') {
          if (mounted)
            showToast(
              context,
              status['phase'] == 'callback_busy'
                  ? l10n.gptLoginPortBusy
                  : l10n.gptLoginFailed,
              kind: ToastKind.error,
            );
          return;
        }
      }
      if (mounted)
        showToast(context, l10n.gptLoginFailed, kind: ToastKind.error);
    } catch (error) {
      if (mounted)
        showToast(
          context,
          error.toString().contains('登录端口 1455')
              ? l10n.gptLoginPortBusy
              : l10n.gptLoginFailed,
          kind: ToastKind.error,
        );
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  bool get _accountCapable =>
      _builtin && _id.text.trim() == 'openai' && _registered?['custom'] != true;
  bool get _account =>
      _accountCapable && _registered?['access_method'] == 'oauth';

  Future<void> _switchAccess(String method) async {
    final assistant = _a;
    setState(() => _saving = true);
    try {
      await assistant.app.api.put('/agent/openai-login', {'method': method});
      await assistant.loadModels();
      if (mounted) _key.clear();
    } catch (e) {
      if (mounted) showToast(context, '$e', kind: ToastKind.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    final p = widget.preset, e = widget.entry, x = widget.provider;
    if (p != null) {
      _name = p.name;
      _builtin = p.builtin;
      _id.text = p.providerId;
      _base.text = p.baseUrl;
      _api = p.api;
      _catalogId = p.catalog;
      _keyUrl = p.keyUrl;
      _needsKey = p.needsKey;
    } else if (e != null) {
      _name = '${e['name']}';
      _id.text = '${e['id']}';
      _base.text = '${e['base_url']}';
      _api = '${e['api']}';
      _catalogId = '${e['id']}';
      _keyUrl = '${e['doc']}';
      _networkLogo = '${e['logo']}';
    } else if (x != null) {
      _isNew = false;
      _name = presetFor('${x['id']}')?.name ?? '${x['name']}';
      _builtin = x['custom'] != true;
      _id.text = '${x['id']}';
      _base.text = '${x['base_url']}';
      if (_apiLabels.containsKey(x['api'])) _api = '${x['api']}';
      final catalog = x['catalog_id'] as String?;
      _catalogId = catalog == null || catalog.isEmpty
          ? presetFor('${x['id']}')?.catalog
          : catalog;
      _keyUrl = presetFor('${x['id']}')?.keyUrl ?? '';
      _needsKey = presetFor('${x['id']}')?.needsKey ?? true;
      if (_catalogId != null)
        _networkLogo = 'https://models.dev/logos/$_catalogId.svg';
      for (final m in jsonList(x['models']).whereType<Map>()) {
        _chosen['${m['id']}'] = m.cast<String, dynamic>();
      }
    } else {
      _name = l10n.providerCustom;
      _advanced = true;
    }
    // Pre-existing preset that was already added: open in edit mode.
    if (_isNew && p != null) {
      final existing = context
          .read<AssistantController>()
          .providers
          .where((m) => m['id'] == p.providerId)
          .firstOrNull;
      if (existing != null &&
          (existing['configured'] == true || existing['custom'] == true)) {
        _isNew = false;
        for (final m in jsonList(existing['models']).whereType<Map>()) {
          if (!_builtin) _chosen['${m['id']}'] = m.cast<String, dynamic>();
        }
      }
    }
    if (_builtin) _offered = _piModels();
  }

  @override
  void dispose() {
    for (final c in [_key, _base, _id, _q, _manual]) {
      c.dispose();
    }
    super.dispose();
  }

  AssistantController get _a => context.read<AssistantController>();

  Map<String, dynamic>? get _registered =>
      _a.providers.where((m) => m['id'] == _id.text.trim()).firstOrNull;

  List<Map<String, dynamic>> _piModels() =>
      jsonList(_registered?['models'])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

  bool get _configured => _registered?['configured'] == true;

  /// The endpoint changed: a pending model list no longer applies.
  void _endpointChanged() => setState(() {
    _modelRequest++;
    _loadingModels = false;
  });

  Future<void> _loadModels(
    Future<List<Map<String, dynamic>>> Function() fetch,
    String from,
  ) async {
    final request = ++_modelRequest;
    setState(() {
      _loadingModels = true;
      _modelsError = null;
    });
    bool current() => mounted && request == _modelRequest;
    try {
      final list = await fetch();
      if (current()) {
        setState(() {
          _offered = list;
          _offeredFrom = from;
        });
      }
    } catch (e) {
      if (current())
        setState(() => _modelsError = e is ApiError ? e.message : '$e');
    } finally {
      if (current()) setState(() => _loadingModels = false);
    }
  }

  Future<void> _fetchModels() => _loadModels(
    () => _a.discover(
      provider: _isNew ? null : _id.text.trim(),
      baseUrl: _base.text.trim(),
      api: _api,
      apiKey: _key.text.trim(),
      catalogId: _catalogId,
    ),
    l10n.providerSource,
  );

  Future<void> _fromCatalog() async {
    if (_catalogId == null) return;
    await _loadModels(() => _a.catalogModels(_catalogId!), 'models.dev');
  }

  void _addManual() {
    final id = _manual.text.trim();
    if (id.isEmpty) return;
    setState(() {
      _chosen[id] =
          _offered?.firstWhere(
            (m) => m['id'] == id,
            orElse: () => {'id': id},
          ) ??
          {'id': id};
      _manual.clear();
    });
  }

  Future<void> _save({bool test = true}) async {
    final key = _key.text.trim();
    final previousSelection = _a.selected;
    if (!_builtin && _chosen.isEmpty) {
      showToast(context, l10n.providerPickModel, kind: ToastKind.warning);
      return;
    }
    // A blank endpoint still needs a local identifier. Derive one from the host
    // instead of posting to `/providers/`, which matches no route and comes back
    // as a bare "not found".
    var id = _id.text.trim();
    if (!_builtin && id.isEmpty) {
      id = providerIdFromUrl(_base.text);
      _id.text = id;
    }
    if (!_builtin && !providerIdPattern.hasMatch(id)) {
      showToast(context, l10n.providerIdInvalid, kind: ToastKind.warning);
      return;
    }
    if (_isNew && _needsKey && key.isEmpty && !_configured) {
      showToast(context, l10n.providerKeyMissing, kind: ToastKind.warning);
      return;
    }
    setState(() {
      _saving = true;
      _test = null;
    });
    try {
      if (_builtin) {
        if (key.isNotEmpty) await _a.setKey(id, key);
      } else {
        await _a.upsertProvider(id, {
          'base_url': _base.text.trim(),
          'api': _api,
          if (key.isNotEmpty || _isNew)
            'api_key': _needsKey ? key : (key.isEmpty ? 'local' : key),
          'catalog_id': ?_catalogId,
          'models': [
            for (final m in _chosen.values)
              {
                'id': m['id'],
                if (m['name'] != null && m['name'] != m['id'])
                  'name': m['name'],
                'reasoning': m['reasoning'] == true,
                if (m['vision'] is bool) 'vision': m['vision'],
                'context_window': ?m['context_window'],
                'max_tokens': ?m['max_tokens'],
                'cost_in': ?m['cost_in'],
                'cost_out': ?m['cost_out'],
                'cache_read': ?m['cache_read'],
              },
          ],
        });
      }
      _isNew = false;
      if (!mounted) return;
      final model = _registered?['test_model'] as String?;
      final saved = key.isNotEmpty && _needsKey
          ? l10n.providerCredentialSaved
          : l10n.providerSaved(_name);
      showToast(context, saved, kind: ToastKind.success);
      if (model == null) {
        setState(() {
          _testOk = null;
          _test = '$saved\n${l10n.providerNoTestModel}';
        });
        return;
      }
      if (previousSelection == null && _a.explicitModelChoice == null) {
        await _a.setPrefs({'provider': id, 'model': model});
      }
      if (mounted && test) await _runTest(model, saved);
    } catch (e) {
      if (mounted)
        showToast(
          context,
          e is ApiError ? e.message : '$e',
          kind: ToastKind.error,
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _runTest(String model, String? saved) async {
    final head = saved == null ? '' : '$saved\n';
    setState(() {
      _test = null;
      _testing = true;
    });
    try {
      final r = await _a.testProvider(_id.text.trim(), model);
      if (!mounted) return;
      setState(() {
        _testOk = true;
        _test = '$head${l10n.providerTestOk(r['model'], r['latency_ms'])}';
      });
    } catch (e) {
      if (!mounted) return;
      final reason =
          _account && e is ApiError && [401, 403, 429].contains(e.status)
          ? l10n.accessQuota
          : switch (e is ApiError ? e.status : null) {
              401 => l10n.providerTestAuthentication,
              403 => l10n.providerTestPermission,
              404 => l10n.providerTestMissing,
              429 => l10n.providerTestQuota,
              _ => l10n.providerTestNetwork,
            };
      setState(() {
        _testOk = false;
        _test = '$head${l10n.providerTestFailed(model, reason)}';
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  /// Tests the saved connection again without saving anything.
  Future<void> _retest() async {
    final model = _registered?['test_model'] as String?;
    if (model == null) {
      setState(() {
        _testOk = null;
        _test = l10n.providerNoTestModel;
      });
      return;
    }
    await _runTest(model, null);
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text(
          _builtin
              ? l10n.providerRemoveKeyTitle(_name)
              : l10n.providerDeleteTitle(_name),
        ),
        content: Text(
          _builtin ? l10n.providerRemoveKeyBody : l10n.providerDeleteBody,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.commonDelete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (_builtin) {
      await _a.setKey(_id.text.trim(), '');
    } else {
      await _a.removeProvider(_id.text.trim());
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AssistantController>();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final preset = widget.preset ?? presetFor(_id.text.trim());
    final inUse = _a.selected?['provider'] == _id.text.trim() && !_isNew;
    final steps = [
      _configured,
      _builtin ? _configured : _chosen.isNotEmpty,
      _testOk == true,
    ];
    final current = steps.indexOf(false);
    _StepState state(int i) => steps[i]
        ? _StepState.done
        : i == current
        ? _StepState.current
        : _StepState.pending;
    return Scaffold(
      extendBody: true,
      appBar: AppBar(
        title: Text(_isNew ? l10n.providerAddTitle(_name) : _name),
        actions: [
          if (!_isNew && !_account)
            IconButton(
              tooltip: l10n.commonDelete,
              onPressed: _remove,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          const SizedBox(width: Space.sm),
        ],
      ),
      bottomNavigationBar: _bottomBar(context),
      body: ListView(
        // The bottom inset clears the floating save bar.
        padding: const EdgeInsets.fromLTRB(
          Space.lg,
          0,
          Space.lg,
          Space.huge * 2,
        ),
        children: [
          ContentWidth(
            max: 760,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Identity and where this connection stands.
                Row(
                  children: [
                    ProviderLogo(
                      providerId: _id.text.trim(),
                      name: _name,
                      size: 64,
                      networkLogo: _networkLogo,
                    ),
                    const SizedBox(width: Space.lg),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_name, style: tt.headlineSmall),
                          const SizedBox(height: Space.xxs),
                          Text(
                            preset?.blurb.isNotEmpty == true
                                ? preset!.blurb
                                : _builtin
                                ? l10n.providerBuiltIn
                                : (_apiLabels[_api] ?? _api),
                            style: tt.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.md),
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.sm,
                  children: [
                    _StatusChip(
                      icon: _configured
                          ? Icons.link_rounded
                          : Icons.link_off_rounded,
                      text: _configured
                          ? '${l10n.accessConnected} · ${_account
                                ? l10n.accessAccount
                                : _needsKey
                                ? l10n.accessKey
                                : l10n.commonLocal}'
                          : l10n.providerNotConnected,
                      color: _configured ? cs.primary : cs.onSurfaceVariant,
                    ),
                    if (inUse)
                      _StatusChip(
                        icon: Icons.bolt_rounded,
                        text: '${l10n.commonInUse} · ${_a.selected?['model']}',
                        color: cs.tertiary,
                      ),
                    if (!_builtin)
                      _StatusChip(
                        icon: Icons.code_rounded,
                        text: _apiLabels[_api] ?? _api,
                        color: cs.onSurfaceVariant,
                      ),
                  ],
                ),
                const SizedBox(height: Space.xl),
                _Step(
                  n: 1,
                  title: l10n.commonConnect,
                  hint: _needsKey
                      ? l10n.modelsStepKeyHint
                      : l10n.providerLocalNoKey,
                  state: state(0),
                  child: _connect(context),
                ),
                _Step(
                  n: 2,
                  title: l10n.commonModel,
                  hint: _builtin
                      ? l10n.providerBuiltInHint
                      : l10n.modelsStepModelsHint,
                  state: state(1),
                  child: _builtin
                      ? _builtinModels(context)
                      : _customModels(context),
                ),
                _Step(
                  n: 3,
                  title: l10n.providerStepTest,
                  hint: l10n.providerTestsOnSave,
                  state: state(2),
                  last: true,
                  child: _testResult(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Step 1: how to reach the provider. Account-capable providers choose
  /// between their subscription and a key; the other method stays out of view.
  Widget _connect(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final note = tt.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final savedKey = '${_registered?['key_hint'] ?? ''}'.isNotEmpty;
    final busy = _loggingIn || _saving;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_accountCapable) ...[
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: true,
                icon: const Icon(Icons.account_circle_outlined),
                label: Text(l10n.accessAccount),
              ),
              ButtonSegment(
                value: false,
                icon: const Icon(Icons.key_outlined),
                label: Text(l10n.accessKey),
              ),
            ],
            selected: {_useAccount},
            onSelectionChanged: (v) =>
                setState(() => _useAccountChoice = v.first),
          ),
          const SizedBox(height: Space.md),
        ],
        if (_useAccount) ...[
          if (_account)
            Row(
              children: [
                Icon(Icons.verified_rounded, size: 20, color: cs.primary),
                const SizedBox(width: Space.sm),
                Expanded(child: Text(l10n.gptLoginDone, style: tt.bodyMedium)),
                TextButton(
                  onPressed: busy ? null : () => _switchAccess('signed_out'),
                  child: Text(l10n.accessDisconnect),
                ),
              ],
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: _a.ready && !busy ? _loginGPT : null,
                icon: _loggingIn
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.login_rounded),
                label: Text(l10n.gptLogin),
              ),
            ),
          const SizedBox(height: Space.sm),
          Text(l10n.accessQuota, style: note),
          if (_account && savedKey) ...[
            const SizedBox(height: Space.md),
            _Callout(
              text: l10n.accessSwitchBilling,
              action: TextButton(
                onPressed: busy ? null : () => _switchAccess('api_key'),
                child: Text(l10n.accessSaved),
              ),
            ),
          ],
        ] else ...[
          if (_needsKey) ...[
            if (!_accountCapable) ...[
              Text(l10n.accessKey, style: tt.titleSmall),
              const SizedBox(height: Space.sm),
            ],
            TextField(
              controller: _key,
              obscureText: !_showKey,
              onChanged: (_) => _endpointChanged(),
              decoration: InputDecoration(
                labelText: 'API Key',
                hintText: savedKey
                    ? l10n.providerKeySaved(_registered?['key_hint'] ?? '')
                    : l10n.providerKeyHint,
                prefixIcon: const Icon(Icons.key_outlined),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: l10n.commonPaste,
                      onPressed: () async {
                        final d = await Clipboard.getData(Clipboard.kTextPlain);
                        if (d?.text == null || !mounted) return;
                        _key.text = d!.text!.trim();
                        _endpointChanged();
                      },
                      icon: const Icon(Icons.content_paste_rounded),
                    ),
                    IconButton(
                      tooltip: _showKey ? l10n.commonHide : l10n.commonShow,
                      onPressed: () => setState(() => _showKey = !_showKey),
                      icon: Icon(
                        _showKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.sm),
            Text(l10n.accessBilling, style: note),
            if (_accountCapable && !_configured && savedKey)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: busy ? null : () => _switchAccess('api_key'),
                  child: Text(l10n.accessSaved),
                ),
              ),
          ],
          if (_keyUrl.isNotEmpty) ...[
            const SizedBox(height: Space.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                avatar: Icon(
                  _needsKey ? Icons.vpn_key_outlined : Icons.download_rounded,
                  size: 16,
                ),
                label: Text(
                  _needsKey
                      ? l10n.providerGetKey(_name)
                      : l10n.providerDownloadApp(_name),
                ),
                onPressed: () => openPath(_keyUrl),
              ),
            ),
          ],
          if (!_builtin) ...[
            const SizedBox(height: Space.lg),
            TextField(
              controller: _base,
              onChanged: (_) => _endpointChanged(),
              decoration: const InputDecoration(
                labelText: 'Base URL',
                prefixIcon: Icon(Icons.link_rounded),
              ),
            ),
            const SizedBox(height: Space.xs),
            InkWell(
              borderRadius: BorderRadius.circular(Corners.sm),
              onTap: () => setState(() => _advanced = !_advanced),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.sm),
                child: Row(
                  children: [
                    Icon(Icons.tune_rounded, size: 18, color: cs.primary),
                    const SizedBox(width: Space.xs),
                    Text(
                      l10n.commonAdvanced,
                      style: tt.labelLarge?.copyWith(color: cs.primary),
                    ),
                    AnimatedRotation(
                      turns: _advanced ? 0.5 : 0,
                      duration: Motion.durationOf(context, Motion.medium1),
                      child: Icon(Icons.expand_more_rounded, color: cs.primary),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: Motion.durationOf(context, Motion.medium2),
              curve: Motion.emphasized,
              child: !_advanced
                  ? const SizedBox(width: double.infinity)
                  : Column(
                      children: [
                        DropdownButtonFormField<String>(
                          initialValue: _api,
                          decoration: InputDecoration(
                            labelText: l10n.providerApi,
                          ),
                          items: [
                            for (final e in _apiLabels.entries)
                              DropdownMenuItem(
                                value: e.key,
                                child: Text(e.value),
                              ),
                          ],
                          onChanged: (v) {
                            _api = v ?? _api;
                            _endpointChanged();
                          },
                        ),
                        const SizedBox(height: Space.sm),
                        TextField(
                          controller: _id,
                          enabled: _isNew,
                          decoration: InputDecoration(
                            labelText: l10n.providerId,
                            helperText: l10n.providerIdHelper,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ],
      ],
    );
  }

  /// Step 3: the last connection test, or what will happen on save.
  Widget _testResult(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final (icon, color, surface) = _test == null
        ? (Icons.speed_rounded, cs.onSurfaceVariant, cs.surfaceContainerHigh)
        : switch (_testOk) {
            true => (
              Icons.check_circle_rounded,
              cs.primary,
              cs.primaryContainer,
            ),
            false => (Icons.error_outline_rounded, cs.error, cs.errorContainer),
            null => (
              Icons.info_outline_rounded,
              cs.onSurfaceVariant,
              cs.surfaceContainerHighest,
            ),
          };
    final canRetest =
        !_isNew && _configured && !_saving && !_testing && !_loggingIn;
    return AnimatedSwitcher(
      duration: Motion.durationOf(context, Motion.medium1),
      child: Container(
        key: ValueKey('$_testing$_test'),
        padding: const EdgeInsets.fromLTRB(
          Space.md,
          Space.md,
          Space.sm,
          Space.md,
        ),
        decoration: ShapeDecoration(
          color: surface.withValues(alpha: .6),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(Corners.lg),
          ),
        ),
        child: Row(
          children: [
            _testing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(icon, color: color, size: 20),
            const SizedBox(width: Space.md),
            Expanded(
              child: Text(
                _testing
                    ? l10n.providerTesting
                    : _test ??
                          (_configured && !_isNew
                              ? l10n.providerTestIdleSaved
                              : l10n.providerTestIdle),
                style: tt.bodyMedium?.copyWith(
                  color: _testOk == false && _test != null
                      ? cs.error
                      : cs.onSurface,
                ),
              ),
            ),
            if (canRetest)
              TextButton.icon(
                onPressed: _retest,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(l10n.providerRetest),
              ),
          ],
        ),
      ),
    );
  }

  /// A floating glass bar: what saving will do, and the one primary action.
  Widget _bottomBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760 + Space.lg * 2),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.md),
            child: GlassSurface(
              depth: GlassDepth.float,
              radius: Corners.xl,
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                Space.sm,
                Space.sm,
                Space.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _builtin
                          ? l10n.providerTestsOnSave
                          : l10n.providerChosenModels(_chosen.length),
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(width: Space.md),
                  FilledButton.icon(
                    onPressed: _saving || _loggingIn || _testing ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded),
                    label: Text(
                      _isNew ? l10n.providerSaveAndTest : l10n.commonSave,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _builtinModels(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final a = context.watch<AssistantController>();
    final list = _filter(_piModels());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField(context),
        const SizedBox(height: Space.sm),
        for (final m in list.take(80))
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: Space.sm),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Corners.md),
            ),
            selected:
                a.selected?['provider'] == _id.text.trim() &&
                a.selected?['model'] == m['id'],
            selectedTileColor: cs.secondaryContainer,
            enabled: m['available'] == true,
            title: Text('${m['name']}'),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ModelBadges(m: m, dense: true),
            ),
            trailing: Text(
              '${m['id']}' == '${m['name']}' ? '' : '${m['id']}',
              style: tt.labelSmall?.copyWith(color: cs.outline),
            ),
            onTap: () =>
                a.setPrefs({'provider': _id.text.trim(), 'model': m['id']}),
          ),
        if (list.length > 80)
          Text(l10n.providerMoreModels(list.length - 80), style: tt.bodySmall),
      ],
    );
  }

  List<Map<String, dynamic>> _filter(List<Map<String, dynamic>> l) {
    final q = _q.text.trim().toLowerCase();
    if (q.isEmpty) return l;
    return l
        .where((m) => '${m['id']} ${m['name']}'.toLowerCase().contains(q))
        .toList();
  }

  Widget _searchField(BuildContext context) => TextField(
    controller: _q,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(
      isDense: true,
      hintText: l10n.modelsSearch,
      prefixIcon: const Icon(Icons.search_rounded, size: 20),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Corners.full),
        borderSide: BorderSide.none,
      ),
    ),
  );

  Future<void> _editModelVision(Map<String, dynamic> model) async {
    final value = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(l10n.workspaceModelVision),
        children: [
          for (final entry in {
            'auto': l10n.workspaceAutomatic,
            'on': l10n.workspaceEnabled,
            'off': l10n.workspaceDisabled,
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (!mounted || value == null) return;
    setState(() {
      final next = {...model};
      if (value == 'auto') {
        next.remove('vision');
      } else {
        next['vision'] = value == 'on';
      }
      _chosen[model['id'] as String] = next;
    });
  }

  Widget _customModels(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final offered = _offered == null ? null : _filter(_offered!);
    final canFetch = !_needsKey || _key.text.trim().isNotEmpty || !_isNew;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_chosen.isNotEmpty) ...[
          Text(l10n.providerChosen, style: tt.labelLarge),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              for (final m in _chosen.values)
                InputChip(
                  label: Text('${m['id']}'),
                  avatar: m['reasoning'] == true
                      ? const Icon(Icons.psychology_outlined, size: 16)
                      : null,
                  onPressed: () => _editModelVision(m),
                  onDeleted: () => setState(() => _chosen.remove(m['id'])),
                ),
            ],
          ),
          const SizedBox(height: Space.md),
        ],
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            FilledButton.tonalIcon(
              onPressed: _loadingModels || !canFetch ? null : _fetchModels,
              icon: _loadingModels
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_download_outlined, size: 18),
              label: Text(
                canFetch
                    ? l10n.providerFetchModels
                    : l10n.providerFetchNeedsKey,
              ),
            ),
            if (_catalogId != null)
              OutlinedButton.icon(
                onPressed: _loadingModels ? null : _fromCatalog,
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: Text(l10n.providerFromCatalog),
              ),
          ],
        ),
        if (_modelsError != null) ...[
          const SizedBox(height: Space.sm),
          Text(_modelsError!, style: tt.bodySmall?.copyWith(color: cs.error)),
          if (_catalogId != null)
            Text(l10n.providerNoModelList, style: tt.bodySmall),
        ],
        if (offered != null) ...[
          const SizedBox(height: Space.md),
          Row(
            children: [
              Expanded(child: _searchField(context)),
              const SizedBox(width: Space.sm),
              Text(
                l10n.providerOfferedCount(offered.length, _offeredFrom),
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          // A Material surface, not a decoration, so the rows' ink stays visible.
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 440),
            child: Material(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(Corners.lg),
              clipBehavior: Clip.antiAlias,
              child: offered.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(Space.lg),
                      child: Text(l10n.providerNoMatch, style: tt.bodyMedium),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: Space.xs),
                      itemCount: offered.length,
                      itemBuilder: (context, i) {
                        final m = offered[i];
                        final on = _chosen.containsKey(m['id']);
                        return CheckboxListTile(
                          dense: true,
                          value: on,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text('${m['id']}', style: tt.bodyMedium),
                          subtitle: m['known'] == false
                              ? Text(
                                  l10n.providerNotInCatalog,
                                  style: tt.labelSmall?.copyWith(
                                    color: cs.outline,
                                  ),
                                )
                              : ModelBadges(m: m, dense: true),
                          onChanged: (v) => setState(
                            () => v == true
                                ? _chosen['${m['id']}'] = m
                                : _chosen.remove(m['id']),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ],
        const SizedBox(height: Space.md),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _manual,
                onSubmitted: (_) => _addManual(),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: l10n.providerManualModel,
                  hintText: l10n.providerManualModelHint,
                ),
              ),
            ),
            const SizedBox(width: Space.sm),
            IconButton.filledTonal(
              onPressed: _addManual,
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Text(
          l10n.providerCatalogNote,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}

enum _StepState { done, current, pending }

/// One step of the setup timeline: a node on a thread at the leading edge,
/// the step's form on a tonal surface beside it.
class _Step extends StatelessWidget {
  const _Step({
    required this.n,
    required this.title,
    required this.hint,
    required this.state,
    required this.child,
    this.last = false,
  });
  final int n;
  final String title, hint;
  final _StepState state;
  final Widget child;
  final bool last;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final done = state == _StepState.done;
    final current = state == _StepState.current;
    final duration = Motion.durationOf(context, Motion.medium2);
    // The thread is a layer under the nodes, so the step never measures its
    // form's intrinsic height (model lists are lazy viewports).
    return Stack(
      children: [
        if (!last)
          PositionedDirectional(
            start: 15,
            top: Space.lg + 32 + Space.xs,
            bottom: Space.xs,
            child: AnimatedContainer(
              duration: duration,
              width: 2,
              decoration: BoxDecoration(
                color: done
                    ? cs.primary.withValues(alpha: .5)
                    : cs.outlineVariant,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: Space.lg),
              child: AnimatedContainer(
                duration: duration,
                curve: Motion.emphasized,
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: done
                      ? cs.primary
                      : current
                      ? cs.primaryContainer
                      : cs.surfaceContainerHighest,
                  shape: BoxShape.circle,
                  border: current
                      ? Border.all(color: cs.primary, width: 2)
                      : null,
                ),
                alignment: Alignment.center,
                child: done
                    ? Icon(Icons.check_rounded, size: 18, color: cs.onPrimary)
                    : Text(
                        '$n',
                        style: tt.labelLarge?.copyWith(
                          color: current
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: Space.md),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: last ? 0 : Space.md),
                // A Material, not a decoration, so model rows keep their ink
                // and selection colour.
                child: Material(
                  color: current ? cs.surfaceContainer : cs.surfaceContainerLow,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(Corners.xl),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(Space.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(title, style: tt.titleMedium),
                        const SizedBox(height: Space.xxs),
                        Text(
                          hint,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: Space.md),
                        child,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.text,
    required this.color,
  });
  final IconData icon;
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.sm,
        Space.xs,
        Space.md,
        Space.xs,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Corners.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: Space.xs),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: cs.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

class _Callout extends StatelessWidget {
  const _Callout({required this.text, required this.action});
  final String text;
  final Widget action;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.md,
        Space.sm,
        Space.xs,
        Space.sm,
      ),
      decoration: ShapeDecoration(
        color: cs.secondaryContainer.withValues(alpha: .6),
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(Corners.md),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: cs.onSecondaryContainer),
            ),
          ),
          action,
        ],
      ),
    );
  }
}
