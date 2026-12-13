import 'dart:async';

import 'package:eyzflow_push/eyzflow_push.dart';
import 'package:material_ui/material_ui.dart';

/// Pass these with --dart-define, or type them in the app.
const _storefrontId = String.fromEnvironment('EYZFLOW_STOREFRONT_ID');
const _apiBaseUrl = String.fromEnvironment(
  'EYZFLOW_API_BASE_URL',
  defaultValue: 'https://api.eyzflow.com',
);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EYZFlow Push example',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF615FFF)),
      home: const PushPage(),
    );
  }
}

class PushPage extends StatefulWidget {
  const PushPage({super.key});

  @override
  State<PushPage> createState() => _PushPageState();
}

class _PushPageState extends State<PushPage> {
  final _storefront = TextEditingController(text: _storefrontId);
  // A viewer access token from your sign-in. In a real app the provider
  // reads it from the session and refreshes it when needed.
  final _accessToken = TextEditingController();
  final _log = <String>[];
  EYZFlowPush? _push;
  StreamSubscription<EYZFlowPushOpen>? _opens;
  bool _busy = false;

  @override
  void dispose() {
    unawaited(_opens?.cancel());
    _storefront.dispose();
    _accessToken.dispose();
    super.dispose();
  }

  void _say(String line) => setState(() => _log.insert(0, line));

  Future<void> _run(String label, Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on EYZFlowPushException catch (error) {
      _say('$label: ${error.code} (${error.message})');
    } on Object catch (error) {
      _say('$label failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _init() => _run('Set up', () async {
    final storefrontId = _storefront.text.trim();
    if (storefrontId.isEmpty) {
      _say('Enter the storefront id first.');
      return;
    }
    try {
      _push = await EYZFlowPush.init(
        storefrontId: storefrontId,
        apiBaseUrl: _apiBaseUrl,
        accessToken: () async {
          final token = _accessToken.text.trim();
          return token.isEmpty ? null : token;
        },
        onError: (error) => _say('Background: ${error.code}'),
        // Taps are handled below, from the opens stream.
        openLinksByDefault: false,
      );
    } on Object catch (error) {
      _say(
        'Firebase is not set up: add the storefront app\'s '
        'google-services.json / GoogleService-Info.plist (see README). '
        '($error)',
      );
      return;
    }
    await _opens?.cancel();
    _opens = _push!.opens.listen((open) {
      final sender = open.campaignId != null
          ? 'campaign ${open.campaignId}'
          : 'journey ${open.journeyId} step ${open.journeyStepId}';
      _say('Opened $sender (${open.source.name})');
      unawaited(_push!.openLink(open.link));
    });
    final config = await _push!.config();
    _say('Set up. Storefront sends to apps: ${config.fcmEnabled}');
  });

  /// The OS prompt first, then the separate consent question.
  Future<void> _enable() => _run('Enable', () async {
    final push = _push;
    if (push == null) return _say('Set up first.');
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Get news and offers as notifications?'),
        content: const Text(
          'We send new releases and offers. You can change this at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No thanks'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes, notify me'),
          ),
        ],
      ),
    );
    final state = await push.enable(marketingOptIn: agreed ?? false);
    _say('Enabled: $state');
  });

  Future<void> _consent(bool value) => _run('Consent', () async {
    final state = await _push?.setConsent(value);
    _say('Consent saved: $state');
  });

  Future<void> _state() => _run('State', () async {
    _say('State: ${await _push?.state()}');
  });

  Future<void> _disable() => _run('Disable', () async {
    await _push?.disable();
    _say('Notifications turned off on this device.');
  });

  Future<void> _signOut() => _run('Sign out', () async {
    await _push?.signOut();
    _accessToken.clear();
    _say('Signed out.');
  });

  @override
  Widget build(BuildContext context) {
    final ready = _push != null && !_busy;
    return Scaffold(
      appBar: AppBar(title: const Text('EYZFlow Push example')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _storefront,
            decoration: const InputDecoration(labelText: 'Storefront id'),
          ),
          TextField(
            controller: _accessToken,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Viewer access token'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(
                onPressed: _busy ? null : _init,
                child: const Text('Set up'),
              ),
              FilledButton(
                onPressed: ready ? _enable : null,
                child: const Text('Turn on notifications'),
              ),
              OutlinedButton(
                onPressed: ready ? () => _consent(true) : null,
                child: const Text('Agree to offers'),
              ),
              OutlinedButton(
                onPressed: ready ? () => _consent(false) : null,
                child: const Text('No offers'),
              ),
              OutlinedButton(
                onPressed: ready ? _state : null,
                child: const Text('State'),
              ),
              OutlinedButton(
                onPressed: ready ? _disable : null,
                child: const Text('Turn off'),
              ),
              OutlinedButton(
                onPressed: ready ? _signOut : null,
                child: const Text('Sign out'),
              ),
            ],
          ),
          const Divider(height: 32),
          for (final line in _log)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(line),
            ),
        ],
      ),
    );
  }
}
