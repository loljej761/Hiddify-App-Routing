import 'package:flutter/widgets.dart';
import 'package:hiddify/features/windows_tools/site_input.dart';
import 'package:hiddify/gen/translations.g.dart';
import 'package:hiddify/gen/translations_ru.g.dart';

export 'package:hiddify/gen/translations.g.dart' show TranslationsSiteEditorEn;

final _ru = TranslationsRu().siteEditor;
final _en = TranslationsEn().siteEditor;

TranslationsSiteEditorEn siteStrings(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'ru' ? _ru : _en;

String batchSummary(SiteBatch batch, TranslationsSiteEditorEn tr) => [
  tr.batch(fresh: batch.fresh.length, covered: batch.covered, errors: batch.errors.length),
  if (batch.errors.isNotEmpty) tr.checkLines(lines: batch.errors.toSet().take(12).join(', ')),
].join('\n');

final _panelRu = TranslationsRu().windowsPanel;
final _panelEn = TranslationsEn().windowsPanel;

TranslationsWindowsPanelEn panelStrings(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'ru' ? _panelRu : _panelEn;
