import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oxygencode/linux_env/rootfs_extractor.dart';

void main() {
  group('路径规范化', () {
    test('normalizeEntryName 去掉 ./ 并拒绝越界/绝对路径', () {
      expect(normalizeEntryName('./usr/bin/bash'), 'usr/bin/bash');
      expect(normalizeEntryName('bin'), 'bin');
      expect(normalizeEntryName('/etc/passwd'), isNull);
      expect(normalizeEntryName('../evil'), isNull);
      expect(normalizeEntryName('usr/../bin/bash'), 'bin/bash');
      expect(normalizeEntryName('..\\evil'), isNull);
    });

    test('绝对/相对链接目标按 guest 根解析', () {
      expect(resolveLinkTarget('usr/bin', 'bin'), 'usr/bin');
      expect(
        resolveLinkTarget('/usr/bin/mawk', 'etc/alternatives/awk'),
        'usr/bin/mawk',
      );
      expect(
        resolveLinkTarget('../usr/lib/os-release', 'etc/os-release'),
        'usr/lib/os-release',
      );
      expect(resolveLinkTarget('../../../../etc/passwd', 'etc/x'), isNull);
    });

    test('相对链接目标从链接所在目录计算', () {
      expect(relativeLinkTarget('', 'usr/bin'), 'usr/bin');
      expect(
        relativeLinkTarget('etc/alternatives', 'usr/bin/mawk'),
        '../../usr/bin/mawk',
      );
      expect(relativeLinkTarget('usr/bin', 'usr/bin/perl'), 'perl');
      expect(relativeLinkTarget('usr', 'usr'), '.');
    });
  });

  test('解压后 /bin 是符号链接且 /bin/bash 可用', () async {
    final tmp = Directory.systemTemp.createTempSync('oxy-rootfs-test');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    final archive = Archive();
    archive.addFile(ArchiveFile.directory('usr/'));
    archive.addFile(ArchiveFile.directory('usr/bin/'));
    final bash = ArchiveFile.bytes(
      'usr/bin/bash',
      utf8.encode('#!/bin/bash\n'),
    );
    bash.mode = 0x1ed; // 0755
    archive.addFile(bash);
    final gunzip = ArchiveFile.bytes(
      'usr/bin/gunzip',
      utf8.encode('gunzip-content'),
    );
    archive.addFile(gunzip);
    // 硬链接目标相对链接自身所在目录(与真实 ubuntu-base 一致)。
    final hard = ArchiveFile.noData('usr/bin/uncompress')
      ..symbolicLink = 'gunzip'
      ..isHardLink = true;
    archive.addFile(hard);
    // ubuntu-base 的 usrmerge 关键结构:bin -> usr/bin。
    archive.addFile(ArchiveFile.symlink('bin', 'usr/bin'));

    final tarGz = File('${tmp.path}/rootfs.tar.gz')
      ..writeAsBytesSync(
        GZipEncoder().encodeBytes(TarEncoder().encodeBytes(archive)),
      );
    final dest = Directory('${tmp.path}/rootfs');

    await extractRootfsTarGz(tarGz, dest);

    expect(File('${dest.path}/usr/bin/bash').existsSync(), isTrue);
    expect(FileSystemEntity.isLinkSync('${dest.path}/bin'), isTrue);
    expect(File('${dest.path}/bin/bash').existsSync(), isTrue);
    expect(
      File('${dest.path}/bin/bash').readAsStringSync(),
      contains('#!/bin/bash'),
    );
    expect(
      File('${dest.path}/usr/bin/uncompress').readAsStringSync(),
      'gunzip-content',
    );
  });
}
