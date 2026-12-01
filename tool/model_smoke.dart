import 'dart:io';

import 'package:llamadart/llamadart.dart';

/// P0.0 model smoke test.
///
/// Usage:
///   dart run tool/model_smoke.dart --model models/Hy-MT3-1.8B-Q8_0.gguf
///
/// This is intentionally a command-line probe, not app code. It verifies that
/// the pinned llama.cpp runtime can load the supplied Hy-MT3 GGUF and produce a
/// Chinese translation through the model's embedded chat template.
Future<void> main(List<String> args) async {
  final modelPath = _arg(args, '--model') ?? 'models/Hy-MT3-1.8B-Q8_0.gguf';
  final source = _arg(args, '--text') ??
      'Arya Stark crossed the frozen yard before dawn. The old gods watched from the weirwood, and the wind carried the smell of snow.';
  final contextSize = int.tryParse(_arg(args, '--ctx') ?? '') ?? 4096;

  final file = File(modelPath);
  if (!file.existsSync()) {
    stderr.writeln('Model not found: ${file.absolute.path}');
    exitCode = 2;
    return;
  }

  stdout.writeln('model: ${file.absolute.path}');
  stdout.writeln('bytes: ${file.lengthSync()}');
  stdout.writeln('ctx:   $contextSize');

  final loadWatch = Stopwatch()..start();
  LlamaEngine? engine;
  try {
    engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(file.absolute.path)),
      params: ModelParams(
        contextSize: contextSize,
        device: ComputeDevice.cpu,
        numberOfThreads: 4,
        batchSize: 256,
        microBatchSize: 128,
        useMmap: true,
      ),
      onProgress: (progress) {
        final fraction = progress.fraction;
        if (fraction != null) {
          stdout.write('\rload ${(fraction * 100).toStringAsFixed(1)}%');
        }
      },
    );
    loadWatch.stop();
    stdout.writeln('\nload_ms: ${loadWatch.elapsedMilliseconds}');
    stdout.writeln('runtime: ${engine.runtime}');

    final messages = <LlamaChatMessage>[
      LlamaChatMessage.fromText(
        role: LlamaChatRole.system,
        text:
            'You are a professional English-to-Simplified-Chinese literary translator. '
            'Translate the user\'s passage into natural Simplified Chinese. '
            'Output only the translation, with no explanation, no source text, and no notes. '
            'Use the name \'Arya Stark\' => \'艾莉亚·史塔克\' exactly.',
      ),
      LlamaChatMessage.fromText(
        role: LlamaChatRole.user,
        text: 'Translate the following passage into Simplified Chinese.\n\n$source',
      ),
    ];

    final genWatch = Stopwatch()..start();
    final completion = await engine
        .create(
          messages,
          params: const GenerationParams(
            temp: 0,
            maxTokens: 512,
            stopSequences: <String>['<｜hy_place▁holder▁no▁2｜>'],
          ),
        )
        .collect();
    genWatch.stop();

    stdout.writeln('--- translation ---');
    stdout.writeln(completion.text.trim());
    stdout.writeln('--- end ---');
    stdout.writeln('gen_ms: ${genWatch.elapsedMilliseconds}');
    stdout.writeln('finish: ${completion.finishReason}');
    final usage = completion.usage;
    if (usage != null) {
      stdout.writeln(
        'tokens: prompt=${usage.promptTokens} output=${usage.completionTokens}',
      );
    }
  } catch (error, stack) {
    stderr.writeln('SMOKE_FAILED');
    stderr.writeln(error);
    stderr.writeln(stack);
    exitCode = 1;
  } finally {
    await engine?.dispose();
  }
}

String? _arg(List<String> args, String name) {
  final index = args.indexOf(name);
  if (index < 0 || index + 1 >= args.length) return null;
  return args[index + 1];
}
