import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:hiddify/features/app_based_routing/model/windows_app_routing.dart';
import 'package:hiddify/features/windows_tools/public_suffix_data.dart';

final _suffixes = suffixData.trim().split('\n').toSet();
bool publicSuffix(String name) {
  if (_suffixes.contains('!$name')) return false;
  final dot = name.indexOf('.');
  return _suffixes.contains(name) || dot >= 0 && _suffixes.contains('*.${name.substring(dot + 1)}');
}

typedef _IdnNative = Int32 Function(Uint32, Pointer<Utf16>, Int32, Pointer<Utf16>, Int32);
typedef _Idn = int Function(int, Pointer<Utf16>, int, Pointer<Utf16>, int);
final _normal = DynamicLibrary.open('Normaliz.dll');
final _ascii = _normal.lookupFunction<_IdnNative, _Idn>('IdnToAscii');
final _unicode = _normal.lookupFunction<_IdnNative, _Idn>('IdnToUnicode');

String _convert(String name, _Idn convert) => using((arena) {
  final source = name.toNativeUtf16(allocator: arena);
  final output = arena<Uint16>(1024).cast<Utf16>();
  final length = convert(2, source, name.length, output, 1024);
  if (length <= 0) throw const FormatException('Недопустимая метка домена');
  return output.toDartString(length: length).toLowerCase();
});

String displayDomain(String ascii) {
  if (!Platform.isWindows || !ascii.split('.').any((part) => part.startsWith('xn--'))) return ascii;
  final unicode = _convert(ascii, _unicode);
  if (_convert(unicode, _ascii) != ascii) throw const FormatException('Недопустимая метка домена');
  return unicode;
}

bool mixedAlphabet(String value) => value.split('.').any((label) {
  final latin = RegExp('[a-z]', caseSensitive: false).hasMatch(label);
  final cyrillic = RegExp(r'[\u0400-\u052f]').hasMatch(label);
  final greek = RegExp(r'[\u0370-\u03ff]').hasMatch(label);
  return [latin, cyrillic, greek].where((found) => found).length > 1;
});

String _host(String token) {
  var name = token;
  if (token.contains(RegExp('[/?:#]'))) {
    final url = token.contains('://') ? token : 'https://$token';
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.host.isEmpty ||
        uri.port < 1 ||
        uri.port > 65535) {
      throw const FormatException();
    }
    final authority = url.substring(url.indexOf('://') + 3).split(RegExp('[/#?]')).first;
    if (authority.contains(RegExp(r'[@%,;\\]'))) throw const FormatException();
    name = authority.split(':').first;
  }
  name = name.toLowerCase().replaceFirst(RegExp(r'^\*\.'), '').replaceFirst(RegExp(r'\.$'), '');
  if (name.isEmpty || name.length > 1024 || name.endsWith('.') || name.contains(RegExp(r'[\x00-\x20*,;]'))) {
    throw const FormatException();
  }
  if (Platform.isWindows && name.codeUnits.any((v) => v > 127)) name = _convert(name, _ascii);
  final valid = WindowsAppRouting.domains(name);
  if (valid.length != 1) throw const FormatException();
  displayDomain(valid.single);
  return valid.single;
}

class SiteBatch {
  SiteBatch(String raw, Set<String> known) {
    final seen = <String>{};
    for (final (index, line) in raw.split(RegExp(r'\r\n?|\n')).indexed) {
      for (final token in line.split(RegExp(r'\s+'))) {
        final parts = token.contains(RegExp('[/?:#]')) ? [token] : token.split(RegExp('[,;]'));
        for (final part in parts.where((p) => p.isNotEmpty)) {
          total++;
          try {
            final name = _host(part);
            if (!seen.add(name)) {
              covered++;
              continue;
            }
            all.add(name);
            if (coveringDomain(name, known) != null) {
              covered++;
              continue;
            }
            fresh.add(name);
          } on FormatException {
            errors.add(index + 1);
          }
        }
      }
    }
    final candidates = fresh.toSet();
    fresh.removeWhere((name) => coveringDomain(name.substring(name.indexOf('.') + 1), candidates) != null);
    covered = total - errors.length - fresh.length;
  }
  int total = 0;
  int covered = 0;
  final all = <String>[];
  final fresh = <String>[];
  final errors = <int>[];
}

List<String> siteInput(String raw) {
  final result = SiteBatch(raw, {});
  if (result.errors.isNotEmpty) throw const FormatException();
  return result.all;
}

String? coveringDomain(String host, Set<String> rules) {
  var suffix = host;
  while (true) {
    if (rules.contains(suffix)) return suffix;
    final dot = suffix.indexOf('.');
    if (dot < 0) return null;
    suffix = suffix.substring(dot + 1);
  }
}
