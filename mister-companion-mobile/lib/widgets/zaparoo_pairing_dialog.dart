import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/zaparoo_service.dart';

Future<bool> promptForZaparooPairing(
  BuildContext context, {
  required ZaparooService service,
  required String host,
}) async {
  final controller = TextEditingController();
  String? error;
  var pairing = false;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('Pair with Zaparoo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Start pairing on the Zaparoo device, then enter its 6-digit PIN.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              enabled: !pairing,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Pairing PIN',
                errorText: error,
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: pairing ? null : () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: pairing
                ? null
                : () async {
                    if (!RegExp(r'^\d{6}$').hasMatch(controller.text)) {
                      setDialogState(() => error = 'Enter all 6 digits.');
                      return;
                    }
                    setDialogState(() {
                      pairing = true;
                      error = null;
                    });
                    try {
                      await service.pair(host, controller.text);
                      if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                    } catch (e) {
                      if (dialogContext.mounted) {
                        setDialogState(() {
                          pairing = false;
                          error = e.toString();
                        });
                      }
                    }
                  },
            child: pairing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Pair'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  return result ?? false;
}

Future<T> runWithZaparooPairing<T>(
  BuildContext context, {
  required ZaparooService service,
  required String host,
  required Future<T> Function() action,
}) async {
  try {
    return await action();
  } on ZaparooPairingRequired {
    final paired = await promptForZaparooPairing(
      context,
      service: service,
      host: host,
    );
    if (!paired) throw const ZaparooException('Pairing was cancelled.');
    return action();
  }
}
