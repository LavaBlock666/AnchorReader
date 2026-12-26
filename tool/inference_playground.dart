import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'playground/playground_core.dart';
import 'playground/playground_presets.dart';
import 'playground/playground_web_ui.dart';

String? _argValue(List<String> args, String flag) {
  final idx = args.indexOf(flag);
  if (idx < 0 || idx + 1 >= args.length) return null;
  return args[idx + 1];
}

Future<void> main(List<String> args) async {
  final runPresetId = _argValue(args, '--run-preset');
  final configPath = _argValue(args, '--config');
  final xlsxPath = _argValue(args, '--xlsx');
  final modelOverride = _argValue(args, '--model');
  final outPath = _argValue(args, '--out');
  final ctxOverride = int.tryParse(_argValue(args, '--ctx') ?? '');
  final port = int.tryParse(_argValue(args, '--port') ?? '') ?? 8765;
  final useGpu = args.contains('--gpu');
  final serveMode =
      args.contains('--serve') || (runPresetId == null && configPath == null);

  final rootDir = Directory.current.path;
  final host = PlaygroundEngineHost(rootDir: rootDir);

  if (!serveMode) {
    try {
      PlaygroundSessionConfig cfg;
      if (runPresetId != null) {
        cfg = buildPreset(runPresetId);
      } else {
        final file = File(configPath!);
        if (!file.existsSync()) {
          stderr.writeln('配置文件不存在: ${file.absolute.path}');
          exitCode = 2;
          return;
        }
        final decoded = jsonDecode(await file.readAsString());
        cfg = PlaygroundSessionConfig.fromJson(decoded);
      }
      if (xlsxPath != null && xlsxPath.trim().isNotEmpty) {
        final xlsxFile = File(xlsxPath.trim());
        if (!xlsxFile.existsSync()) {
          stderr.writeln('XLSX 术语库不存在: ${xlsxFile.absolute.path}');
          exitCode = 2;
          return;
        }
        final imported = importGlossaryFromXlsxBytes(
          await xlsxFile.readAsBytes(),
        );
        cfg = cfg.copyWith(
          glossary: mergePlaygroundGlossary(cfg.glossary, imported.entries),
          worldbook: cfg.worldbook.trim().isEmpty &&
                  imported.worldbook.isNotEmpty
              ? imported.worldbook
              : cfg.worldbook,
          preferences: cfg.preferences.isEmpty &&
                  imported.preferences.isNotEmpty
              ? imported.preferences
              : cfg.preferences,
        );
        stdout.writeln(
          '已载入 XLSX 术语库：${imported.entries.length} 条'
          '${imported.hasExtras ? '（含世界书/偏好）' : ''}',
        );
      }
      if (modelOverride != null && modelOverride.trim().isNotEmpty) {
        cfg = cfg.copyWith(modelPath: modelOverride.trim());
      }
      if (ctxOverride != null && ctxOverride >= 1024) {
        cfg = cfg.copyWith(
          runtimeConfig: cfg.runtimeConfig.copyWith(contextSize: ctxOverride),
        );
      }
      if (useGpu) {
        cfg = cfg.copyWith(
          runtimeConfig: cfg.runtimeConfig.copyWith(
            experimentalVulkanGpu: true,
          ),
        );
      }

      stdout.writeln(
        '开始批跑：model=${cfg.modelPath} · cases=${cfg.cases.length} · '
        'ctx=${cfg.runtimeConfig.contextSize} · gpu=${cfg.runtimeConfig.experimentalVulkanGpu}',
      );
      final results = <PlaygroundRunResult>[];
      for (var i = 0; i < cfg.cases.length; i++) {
        final c = cfg.cases[i];
        stdout.write('[${i + 1}/${cfg.cases.length}] ${c.label} ... ');
        final r = await host.runCase(cfg, c);
        results.add(r);
        stdout.writeln(
          '${r.elapsedMs}ms in=${r.promptTokens} cache=${r.cachedPromptTokens} out=${r.outputTokens}',
        );
      }

      _printMarkdownSummary(results);

      if (outPath != null && outPath.trim().isNotEmpty) {
        final outFile = File(outPath.trim());
        if (!outFile.parent.existsSync()) {
          outFile.parent.createSync(recursive: true);
        }
        await outFile.writeAsString(
          const JsonEncoder.withIndent('  ').convert(<String, Object?>{
            'generatedAt': DateTime.now().toUtc().toIso8601String(),
            'modelPath': cfg.modelPath,
            'runtimeConfig': cfg.runtimeConfig.toJson(),
            'sampling': cfg.sampling.toJson(),
            'results': [for (final r in results) r.toJson()],
          }),
        );
        stdout.writeln('\n已写入结果 JSON：${outFile.absolute.path}');
      }
    } catch (err, st) {
      stderr.writeln('批跑失败: $err\n$st');
      exitCode = 1;
    } finally {
      await host.dispose();
    }
    return;
  }

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  final url = 'http://127.0.0.1:${server.port}';
  stdout.writeln('AnchorReader 推理工作台已启动：$url');
  stdout.writeln('按 Ctrl+C 停止服务并卸载模型。');

  final sigSub = ProcessSignal.sigint.watch().listen((_) async {
    stdout.writeln('\n正在停止服务并卸载模型…');
    await server.close(force: true);
    await host.dispose();
    exit(0);
  });

  try {
    await for (final req in server) {
      await _handleRequest(req, host, rootDir);
    }
  } finally {
    await sigSub.cancel();
    await host.dispose();
  }
}

void _printMarkdownSummary(List<PlaygroundRunResult> results) {
  stdout.writeln('\n| ID | 标签 | ctx | in | cache | out | ms | 输出 |');
  stdout.writeln('|---|---|---:|---:|---:|---:|---:|---|');
  for (final r in results) {
    final cleanOut = r.finalOutput.replaceAll('\n', ' ').replaceAll('|', '\\|');
    stdout.writeln(
      '| `${r.caseId}` | ${r.label} | ${r.effectiveContextSize} | '
      '${r.promptTokens ?? '-'} | ${r.cachedPromptTokens ?? '-'} | '
      '${r.outputTokens ?? '-'} | ${r.elapsedMs} | $cleanOut |',
    );
  }
}

Future<void> _sendJson(HttpResponse res, int status, Object? data) async {
  res.statusCode = status;
  res.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
  res.write(jsonEncode(data));
  await res.close();
}

Future<Map<String, Object?>> _readJsonBody(HttpRequest req) async {
  final raw = await utf8.decoder.bind(req).join();
  if (raw.trim().isEmpty) return <String, Object?>{};
  final decoded = jsonDecode(raw);
  if (decoded is Map) {
    return Map<String, Object?>.from(decoded);
  }
  throw const FormatException('请求体必须是 JSON 对象');
}

String _sanitizeFileName(String raw) {
  var name = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  if (name.isEmpty) name = 'session';
  if (!name.toLowerCase().endsWith('.json')) name = '$name.json';
  return name;
}

Future<void> _handleRequest(
  HttpRequest req,
  PlaygroundEngineHost host,
  String rootDir,
) async {
  final path = req.uri.path;
  try {
    if (req.method == 'GET' && path == '/') {
      req.response.statusCode = 200;
      req.response.headers.contentType =
          ContentType('text', 'html', charset: 'utf-8');
      req.response.write(buildPlaygroundHtml());
      await req.response.close();
      return;
    }

    if (req.method == 'GET' && path == '/api/state') {
      await _sendJson(req.response, 200, {
        'ok': true,
        'engine': host.statusJson,
        'models': scanModels(rootDir),
      });
      return;
    }

    if (req.method == 'GET' && path == '/api/models') {
      await _sendJson(req.response, 200, {'models': scanModels(rootDir)});
      return;
    }

    if (req.method == 'GET' && path == '/api/presets') {
      await _sendJson(req.response, 200, {
        'presets': [
          for (final id in availablePresetIds)
            {'id': id, 'label': presetLabel(id)},
        ],
      });
      return;
    }

    if (req.method == 'GET' && path == '/api/preset') {
      final id = req.uri.queryParameters['id'] ?? '';
      final cfg = buildPreset(id);
      await _sendJson(req.response, 200, {'id': id, 'config': cfg.toJson()});
      return;
    }

    if (req.method == 'POST' && path == '/api/preview') {
      final body = await _readJsonBody(req);
      final cfg = PlaygroundSessionConfig.fromJson(body['config']);
      final tc = PlaygroundCase.fromJson(body['testCase']);
      final preview = buildPlaygroundPreview(cfg, testCase: tc);
      await _sendJson(req.response, 200, preview.toJson());
      return;
    }

    if (req.method == 'POST' && path == '/api/run') {
      final body = await _readJsonBody(req);
      final cfg = PlaygroundSessionConfig.fromJson(body['config']);
      final tc = PlaygroundCase.fromJson(body['testCase']);
      final result = await host.runCase(cfg, tc);
      await _sendJson(req.response, 200, {
        'result': result.toJson(),
        'engine': host.statusJson,
      });
      return;
    }

    if (req.method == 'POST' && path == '/api/run_batch') {
      final body = await _readJsonBody(req);
      final cfg = PlaygroundSessionConfig.fromJson(body['config']);
      final results = <Map<String, Object?>>[];
      for (final tc in cfg.cases) {
        final r = await host.runCase(cfg, tc);
        results.add(r.toJson());
      }
      await _sendJson(req.response, 200, {
        'results': results,
        'engine': host.statusJson,
      });
      return;
    }

    if (req.method == 'POST' && path == '/api/import_debug_json') {
      final body = await _readJsonBody(req);
      final rawJson = (body['rawJson'] as String?) ?? '';
      final cfg = importFromAppDebugJson(rawJson);
      await _sendJson(req.response, 200, {'config': cfg.toJson()});
      return;
    }

    if (req.method == 'POST' && path == '/api/import_notes_text') {
      final body = await _readJsonBody(req);
      final rawText = (body['rawText'] as String?) ?? '';
      final imported = importCasesFromReadingNotesText(rawText);
      await _sendJson(req.response, 200, {
        'cases': [for (final c in imported) c.toJson()],
        'importedCount': imported.length,
      });
      return;
    }

    if (req.method == 'POST' && path == '/api/split_preview') {
      final body = await _readJsonBody(req);
      final cfg = PlaygroundSessionConfig.fromJson(body['config']);
      final sc = PlaygroundCase.fromJson(body['splitCase']);
      await _sendJson(
        req.response,
        200,
        buildSplitPlaygroundPreview(cfg, splitCase: sc),
      );
      return;
    }

    if (req.method == 'POST' && path == '/api/import_xlsx') {
      final body = await _readJsonBody(req);
      final b64 = (body['base64'] as String?) ?? '';
      if (b64.trim().isEmpty) {
        await _sendJson(req.response, 400, {'error': '缺少 XLSX 文件内容'});
        return;
      }
      final mode = (body['mode'] as String?) ?? 'replace';
      final bytes = base64Decode(b64.trim());
      final imported = importGlossaryFromXlsxBytes(bytes);
      final existingRaw = body['currentGlossary'];
      final existing = existingRaw is List
          ? [
              for (var i = 0; i < existingRaw.length; i++)
                PlaygroundGlossaryEntry.fromJson(
                  existingRaw[i],
                  fallbackIdx: i,
                ),
            ]
          : const <PlaygroundGlossaryEntry>[];
      final merged = mode == 'merge'
          ? mergePlaygroundGlossary(existing, imported.entries)
          : imported.entries;
      await _sendJson(req.response, 200, {
        'glossary': [for (final g in merged) g.toJson()],
        'worldbook': imported.worldbook,
        'worldbookEnabled': imported.worldbookEnabled,
        'preferences': imported.preferences,
        'postReplace': imported.postReplace.toJson(),
        'hasExtras': imported.hasExtras,
        'importedCount': imported.entries.length,
        'withAliasesCount': imported.withAliasesCount,
        'withVariantsCount': imported.withVariantsCount,
        'withAttributesCount': imported.withAttributesCount,
        'guidanceCount': imported.guidanceCount,
        'inactiveCount': imported.inactiveCount,
        'skippedLines': imported.skippedLines,
        'warnings': imported.warnings,
      });
      return;
    }

    if (req.method == 'POST' && path == '/api/export_app_config') {
      final body = await _readJsonBody(req);
      final cfg = PlaygroundSessionConfig.fromJson(body['config']);
      await _sendJson(req.response, 200, exportAppCompatibleBundle(cfg));
      return;
    }

    if (req.method == 'POST' && path == '/api/unload') {
      await host.unload();
      await _sendJson(req.response, 200, {'ok': true, 'engine': host.statusJson});
      return;
    }

    if (path == '/api/local_files') {
      final dir = Directory(p.join(rootDir, 'tool', 'playground_local'));
      if (req.method == 'GET') {
        final files = dir.existsSync()
            ? dir
                  .listSync()
                  .whereType<File>()
                  .where((f) => f.path.toLowerCase().endsWith('.json'))
                  .map((f) => p.basename(f.path))
                  .toList()
            : <String>[];
        files.sort();
        await _sendJson(req.response, 200, {'files': files});
        return;
      }
      if (req.method == 'POST') {
        final body = await _readJsonBody(req);
        final action = (body['action'] as String?) ?? '';
        final safeName = _sanitizeFileName((body['name'] as String?) ?? '');
        if (!dir.existsSync()) dir.createSync(recursive: true);
        final file = File(p.join(dir.path, safeName));
        if (action == 'save') {
          final cfg = PlaygroundSessionConfig.fromJson(body['config']);
          await file.writeAsString(
            const JsonEncoder.withIndent('  ').convert(cfg.toJson()),
          );
          await _sendJson(req.response, 200, {
            'ok': true,
            'path': 'tool/playground_local/$safeName',
          });
          return;
        }
        if (action == 'save_results') {
          final cfg = PlaygroundSessionConfig.fromJson(body['config']);
          final results = body['results'] is List
              ? body['results'] as List
              : const <Object?>[];
          final baseline = body['baseline'] is Map
              ? Map<Object?, Object?>.from(body['baseline'] as Map)
              : const <Object?, Object?>{};
          final payload = buildCompactEvalResultsJson(
            cfg: cfg,
            rawResults: results,
            rawBaseline: baseline,
          );
          final encoded = const JsonEncoder.withIndent('  ').convert(payload);
          await file.writeAsString(encoded);
          final items = payload['items'] as List;
          await _sendJson(req.response, 200, {
            'ok': true,
            'path': 'tool/playground_local/$safeName',
            'resultCount': items.length,
            'bytes': utf8.encode(encoded).length,
          });
          return;
        }
        if (action == 'load') {
          if (!file.existsSync()) {
            await _sendJson(req.response, 404, {'error': '文件不存在: $safeName'});
            return;
          }
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map &&
              decoded['type'] == 'playground_eval_results_v2' &&
              decoded['items'] is List) {
            await _sendJson(req.response, 200, {
              'v2Results': true,
              if (decoded['summary'] is Map) 'summary': decoded['summary'],
              'items': decoded['items'],
            });
            return;
          }
          if (decoded is Map &&
              decoded['type'] == 'playground_eval_results_v1' &&
              decoded['config'] is Map) {
            final cfg = PlaygroundSessionConfig.fromJson(decoded['config']);
            await _sendJson(req.response, 200, {
              'config': cfg.toJson(),
              if (decoded['results'] is List) 'results': decoded['results'],
              if (decoded['baseline'] is Map) 'baseline': decoded['baseline'],
            });
            return;
          }
          final cfg = PlaygroundSessionConfig.fromJson(decoded);
          await _sendJson(req.response, 200, {'config': cfg.toJson()});
          return;
        }
      }
    }

    await _sendJson(req.response, 404, {'error': 'Not found: $path'});
  } catch (err) {
    await _sendJson(req.response, 400, {'error': '$err'});
  }
}
