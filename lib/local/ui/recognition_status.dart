// 4.8.1: live recognition progress ("Frame 3/20 – AI is checking…", best
// guess and confidence) and the AI error banner (sign-in, model, limits).
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/tx.dart';
import '../ai/ai_provider.dart';
import '../recognition_queue.dart';
import '../recognizer.dart';

/// What the user should know about [e], in plain words.
String aiErrorHeadline(AiError e) => switch (e.kind) {
      AiErrorKind.auth => tx(
          'The AI sign-in or key was refused. Sign in again or check the key.'),
      AiErrorKind.notEligible =>
        tx('This account cannot use the AI (no eligible subscription).'),
      AiErrorKind.modelNotFound => tx(
          'The AI model was not found. Pick a model from the list in the AI settings.'),
      AiErrorKind.rateLimit =>
        tx('The AI is rate limited. Try again in a few minutes.'),
      AiErrorKind.usageLimit => tx('The AI usage limit is reached.'),
      AiErrorKind.unsupported =>
        tx('The AI model does not accept images or this request.'),
      AiErrorKind.unavailable => tx('The AI service is unavailable right now.'),
      AiErrorKind.network ||
      AiErrorKind.timeout ||
      AiErrorKind.other =>
        tx('The AI request failed.'),
    };

/// One line for the current file's stage.
String recognitionStageText(RecognitionProgress p) => switch (p.stage) {
      RecognitionStage.probing => tx('Reading the file…'),
      RecognitionStage.searching => tx('Searching TMDB…'),
      RecognitionStage.frames =>
        tx('Frame {0}/{1} – AI is checking…', ['${p.frame}', '${p.maxFrames}']),
      RecognitionStage.episodes => tx(
          'Frame {0}/{1} – AI is finding the episode…',
          ['${p.frame}', '${p.maxFrames}']),
      RecognitionStage.finished => tx('Done'),
    };

/// The progress row (while busy) and the AI error banner (until dismissed).
class RecognitionStatusPanel extends StatelessWidget {
  const RecognitionStatusPanel(
      {super.key, required this.queue, required this.onSettings, this.padding});
  final RecognitionQueue queue;
  final VoidCallback onSettings;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final q = queue;
    final small = Theme.of(context).textTheme.bodySmall;
    final live = q.live;
    final children = <Widget>[
      if (q.busy)
        Row(key: const ValueKey<String>('local-progress'), children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(tx(
                    'Recognising {0} of {1}', ['${q.done + 1}', '${q.total}'])),
                if (q.current != null)
                  Text(q.current!.split(RegExp(r'[\\/]')).last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: q.progress),
                if (live != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(recognitionStageText(live),
                      key: const ValueKey<String>('local-progress-stage'),
                      style: small),
                  if (live.guess != null)
                    Text(
                        tx('Best guess: {0} ({1} %)', [
                          live.guess!,
                          '${((live.confidence ?? 0) * 100).round()}'
                        ]),
                        key: const ValueKey<String>('local-progress-guess'),
                        style: small),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
              key: const ValueKey<String>('local-cancel'),
              onPressed: q.cancel,
              child: Text(tx('Cancel'))),
        ]),
      if (q.aiError != null) _banner(context, q.aiError!),
    ];
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }

  Widget _banner(BuildContext context, AiError e) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const ValueKey<String>('local-ai-error'),
      color: scheme.errorContainer,
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              Icon(PhosphorIcons.warningCircle(),
                  color: scheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(aiErrorHeadline(e),
                    style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 4),
            Text('${e.status != null ? 'HTTP ${e.status} · ' : ''}${e.message}',
                style: TextStyle(color: scheme.onErrorContainer)),
            Text(
                tx('Files without a match wait; recognition goes on without AI.'),
                style: TextStyle(color: scheme.onErrorContainer)),
            Wrap(spacing: 8, children: <Widget>[
              TextButton(
                  key: const ValueKey<String>('local-ai-error-settings'),
                  onPressed: onSettings,
                  child: Text(tx('AI settings'))),
              if (e.helpUrl != null)
                TextButton(
                    onPressed: () => launchUrl(Uri.parse(e.helpUrl!),
                        mode: LaunchMode.externalApplication),
                    child: Text(tx('Open help'))),
              TextButton(
                  key: const ValueKey<String>('local-ai-error-dismiss'),
                  onPressed: queue.clearAiError,
                  child: Text(tx('Dismiss'))),
            ]),
          ],
        ),
      ),
    );
  }
}
