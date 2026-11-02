import 'dart:io';

import 'package:flixquest/local/ai/ai_provider.dart';
import 'package:flixquest/local/ai/secret_store.dart';
import 'package:flixquest/local/local_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('settings persist; no secrets in the file; AI off until configured',
      () async {
    final tmp = await Directory.systemTemp.createTemp('fq_ls');
    final s = LocalSettings(path: '${tmp.path}/s.json');
    final secrets = MemorySecretStore();
    expect(await s.buildRouter(secrets), isNull, reason: 'nothing set up');

    s.config(AiProviderKind.xai).enabled = true;
    expect(await s.buildRouter(secrets), isNull, reason: 'enabled, no key');
    await secrets.write('ai.key.xai', 'xai-SECRET');
    s.config(AiProviderKind.compatible)
      ..enabled = true
      ..model = 'qwen-vl';
    s.move(AiProviderKind.compatible, -3);
    s.maxFrames = 8;
    await s.save();
    final names = <String>[];
    final r = await s.buildRouter(secrets, make: (c, cred) {
      names.add(c.kind.name);
      return HttpAiClient(c, cred);
    });
    expect(r, isNotNull);
    expect(names, ['compatible', 'xai']);

    final raw = await File('${tmp.path}/s.json').readAsString();
    expect(raw.contains('SECRET'), isFalse);
    final again = LocalSettings(path: '${tmp.path}/s.json');
    await again.load();
    expect(again.providers.first.kind, AiProviderKind.compatible);
    expect(again.providers.first.model, 'qwen-vl');
    expect(again.maxFrames, 8);
    expect(again.providers.length, 4);

    again.aiEnabled = false;
    expect(await again.buildRouter(secrets), isNull, reason: 'master switch');
    await tmp.delete(recursive: true);
  });
}
