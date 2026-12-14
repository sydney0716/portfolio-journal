import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({
    super.key,
    this.initialUrl = '',
    this.initialError,
    required this.onConnect,
    this.onCancel,
  });

  final String initialUrl;
  final String? initialError;
  final Future<String?> Function(String url, String token) onConnect;
  final VoidCallback? onCancel;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  late final _url = TextEditingController(text: widget.initialUrl);
  final _token = TextEditingController();
  late String? _error = widget.initialError;
  bool _connecting = false;

  Future<void> _submit() async {
    if (_connecting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _connecting = true;
      _error = null;
    });
    final error = await widget.onConnect(_url.text, _token.text);
    if (!mounted) return;
    if (error == null) _token.clear();
    setState(() {
      _connecting = false;
      _error = error;
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_connecting,
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.space24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _url,
                      enabled: !_connecting,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Server URL',
                      ),
                    ),
                    const SizedBox(height: AppTheme.space16),
                    TextField(
                      controller: _token,
                      enabled: !_connecting,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      onSubmitted: (_) => _submit(),
                      decoration: const InputDecoration(labelText: 'Token'),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: AppTheme.space16),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppTheme.space24),
                    FilledButton(
                      onPressed: _connecting ? null : _submit,
                      child: const Text('Connect'),
                    ),
                    if (widget.onCancel != null) ...[
                      const SizedBox(height: AppTheme.space8),
                      TextButton(
                        onPressed: _connecting ? null : widget.onCancel,
                        child: const Text('Cancel'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
