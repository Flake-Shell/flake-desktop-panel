import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flake_desktop_panel/services/desktop_files.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('desktop_files_test');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  test('uniquePath keeps the extension of files', () {
    File('${temp.path}/a.txt').writeAsStringSync('');
    expect(
      DesktopFiles.uniquePath(temp.path, 'a.txt'),
      '${temp.path}/a (1).txt',
    );
    File('${temp.path}/a (1).txt').writeAsStringSync('');
    expect(
      DesktopFiles.uniquePath(temp.path, 'a.txt'),
      '${temp.path}/a (2).txt',
    );
  });

  test('uniquePath appends to directory names', () {
    Directory('${temp.path}/photos').createSync();
    expect(
      DesktopFiles.uniquePath(temp.path, 'photos'),
      '${temp.path}/photos (1)',
    );
  });

  test('rename moves files and rejects invalid names', () async {
    final file = File('${temp.path}/a.txt')..writeAsStringSync('x');
    final renamed = await DesktopFiles.rename(file.path, 'b.txt');
    expect(renamed, '${temp.path}/b.txt');
    expect(File(renamed).existsSync(), isTrue);
    expect(file.existsSync(), isFalse);

    await expectLater(
      DesktopFiles.rename(renamed, 'c/d'),
      throwsA(isA<FileSystemException>()),
    );
    File('${temp.path}/other.txt').writeAsStringSync('y');
    await expectLater(
      DesktopFiles.rename(renamed, 'other.txt'),
      throwsA(isA<FileSystemException>()),
    );
    expect(File('${temp.path}/other.txt').readAsStringSync(), 'y');
  });

  test('rename moves directories', () async {
    final dir = Directory('${temp.path}/old')..createSync();
    File('${dir.path}/inner.txt').writeAsStringSync('hi');
    final renamed = await DesktopFiles.rename(dir.path, 'new');
    expect(renamed, '${temp.path}/new');
    expect(
      File('${temp.path}/new/inner.txt').readAsStringSync(),
      'hi',
    );
  });

  test('paste copies directories recursively and avoids overwriting', () async {
    final dir = Directory('${temp.path}/dir')..createSync();
    File('${dir.path}/inner.txt').writeAsStringSync('hi');
    File('${temp.path}/a.txt').writeAsStringSync('a');

    await DesktopFiles.paste(
      paths: [dir.path, '${temp.path}/a.txt'],
      directory: temp.path,
      cut: false,
    );

    expect(
      File('${temp.path}/dir (1)/inner.txt').readAsStringSync(),
      'hi',
    );
    expect(File('${temp.path}/a (1).txt').readAsStringSync(), 'a');
    expect(File('${dir.path}/inner.txt').existsSync(), isTrue);
  });

  test('paste cut moves files and removes the source', () async {
    final source = Directory('${temp.path}/src')..createSync();
    final file = File('${source.path}/a.txt')..writeAsStringSync('a');
    final dest = Directory('${temp.path}/dest')..createSync();
    final result = await DesktopFiles.paste(
      paths: [file.path],
      directory: dest.path,
      cut: true,
    );
    expect(result, ['${dest.path}/a.txt']);
    expect(File('${dest.path}/a.txt').existsSync(), isTrue);
    expect(file.existsSync(), isFalse);
  });

  test('newFolderWithItems creates a unique folder and moves items in it', () async {
    final item = File('${temp.path}/a.txt')..writeAsStringSync('x');
    Directory('${temp.path}/New Folder').createSync();
    final folder = await DesktopFiles.newFolderWithItems(
      directory: temp.path,
      folderName: 'New Folder',
      itemPaths: [item.path],
    );
    expect(folder, '${temp.path}/New Folder (1)');
    expect(
      File('${temp.path}/New Folder (1)/a.txt').existsSync(),
      isTrue,
    );
    expect(item.existsSync(), isFalse);
  });

  test('archiveNameFor strips the file extension and keeps folder name', () {
    expect(
      DesktopFiles.archiveNameFor('/x/notes.txt', isDirectory: false),
      'notes.zip',
    );
    expect(
      DesktopFiles.archiveNameFor('/x/photos', isDirectory: true),
      'photos.zip',
    );
  });
}
