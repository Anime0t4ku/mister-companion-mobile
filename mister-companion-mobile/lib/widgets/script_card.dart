import 'package:flutter/material.dart';

class ScriptAction {
  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  const ScriptAction({
    required this.label,
    required this.onPressed,
    this.primary = false,
  });
}

class ScriptCard extends StatelessWidget {
  final String title;
  final String description;
  final String statusText;
  final bool installed;
  final List<ScriptAction> actions;

  const ScriptCard({
    super.key,
    required this.title,
    required this.description,
    required this.statusText,
    required this.installed,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(
                    statusText,
                    style: const TextStyle(color: Colors.white),
                  ),
                  backgroundColor:
                      installed ? Colors.green : theme.colorScheme.primary,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(description),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: actions.map((action) {
                  if (action.primary) {
                    return FilledButton(
                      onPressed: action.onPressed,
                      child: Text(action.label),
                    );
                  }

                  return OutlinedButton(
                    onPressed: action.onPressed,
                    child: Text(action.label),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}