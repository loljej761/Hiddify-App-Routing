import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hiddify/features/windows_tools/updates.dart';

void main() {
  test('K05 cancelling after one chunk preserves an earlier file and removes only own partial output', () async {
    final root = await Directory.systemTemp.createTemp('release-cancel-');
    addTearDown(() => root.delete(recursive: true));
    final previous = await File('${root.path}/$portableName').writeAsBytes([9]);
    final part = await root.createTemp('current-');
    final release = WinRelease(14, 'v5.9.15-r14', sha256.convert([1, 2]).toString(), 2, portableName);
    final steps = <int>[];
    late ReleaseTransfer job;
    job = ReleaseTransfer((size) {
      steps.add(size);
      job.cancel();
    });
    await expectLater(
      release.saveVerified(
        part,
        Stream.fromIterable([
          [1],
          [2],
        ]),
        job: job,
      ),
      throwsA(UpdateIssue.cancelled),
    );
    expect(steps, [1]);
    await removeEmptyDownload(part);
    expect(part.existsSync(), isFalse);
    await removeEmptyDownload(root);
    expect(previous.readAsBytesSync(), [9]);
    await expectLater(release.saveVerified(root, Stream.value([1, 2])), throwsA(isA<FileSystemException>()));
    expect(previous.readAsBytesSync(), [9]);
  });

  test('differentiate throttling and forbidden', () {
    expect(responseIssue(403, listing: true), UpdateIssue.denied);
    expect(responseIssue(403, listing: true, remaining: '0'), UpdateIssue.limit);
    expect(responseIssue(429, listing: false), UpdateIssue.limit);
    expect(responseIssue(500, listing: false), UpdateIssue.transfer);
    expect(responseIssue(500, listing: true), UpdateIssue.listing);
  });
  for (final asset in [installerName, portableName]) {
    test('reject incomplete and corrupt $asset before offering it', () async {
      final dir = await Directory.systemTemp.createTemp('update-test');
      addTearDown(() => dir.delete(recursive: true));
      final r = WinRelease(14, 'v5.9.15-r14', sha256.convert([1, 2]).toString(), 2, asset);
      for (final bytes in [
        [1],
        [1, 2, 3],
        [2, 1],
      ]) {
        await expectLater(
          r.saveVerified(dir, Stream.value(bytes)),
          throwsA(bytes.length == 2 ? UpdateIssue.hash : UpdateIssue.length),
        );
        expect(dir.listSync(), isEmpty);
      }
      await expectLater(
        r.saveVerified(dir, Stream.error(const SocketException('offline'))),
        throwsA(isA<SocketException>()),
      );
      expect(dir.listSync(), isEmpty);
      final file = await r.saveVerified(
        dir,
        Stream.fromIterable([
          [1],
          [2],
        ]),
      );
      expect(await file.readAsBytes(), [1, 2]);
      await file.writeAsBytes([1, 3]);
      await expectLater(r.verify(file), throwsA(UpdateIssue.hash));
      await file.writeAsBytes([1]);
      await expectLater(r.verify(file), throwsA(UpdateIssue.length));
    });
  }
}
