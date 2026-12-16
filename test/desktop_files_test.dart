import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flake_desktop_panel/services/desktop_files.dart';
import 'package:flake_desktop_panel/services/desktop_icon_positions.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('desktop_files_test');
  });

  tearDown(() {
    DesktopFiles.trashDirectory = null;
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
    expect(result, [(from: file.path, to: '${dest.path}/a.txt')]);
    expect(File('${dest.path}/a.txt').existsSync(), isTrue);
    expect(file.existsSync(), isFalse);
  });

  test('undoPaste restores moved files and deletes copied files', () async {
    final src = Directory('${temp.path}/src')..createSync();
    final file = File('${src.path}/a.txt')..writeAsStringSync('a');
    final dest = Directory('${temp.path}/dest')..createSync();

    final copyMoves = await DesktopFiles.paste(
      paths: [file.path],
      directory: dest.path,
      cut: false,
    );
    await DesktopFiles.undoPaste(copyMoves, cut: false);
    expect(File('${dest.path}/a.txt').existsSync(), isFalse);
    expect(file.existsSync(), isTrue);

    final moveMoves = await DesktopFiles.paste(
      paths: [file.path],
      directory: dest.path,
      cut: true,
    );
    await DesktopFiles.undoPaste(moveMoves, cut: true);
    expect(File('${dest.path}/a.txt').existsSync(), isFalse);
    expect(File('${src.path}/a.txt').readAsStringSync(), 'a');
  });

  test('newFolderWithItems creates a unique folder and moves items in it', () async {
    final item = File('${temp.path}/a.txt')..writeAsStringSync('x');
    Directory('${temp.path}/New Folder').createSync();
    final result = await DesktopFiles.newFolderWithItems(
      directory: temp.path,
      folderName: 'New Folder',
      itemPaths: [item.path],
    );
    expect(result.folder, '${temp.path}/New Folder (1)');
    expect(
      File('${temp.path}/New Folder (1)/a.txt').existsSync(),
      isTrue,
    );
    expect(item.existsSync(), isFalse);
  });

  test('undoNewFolderWithItems moves the items back and removes the folder', () async {
    final item = File('${temp.path}/a.txt')..writeAsStringSync('x');
    final result = await DesktopFiles.newFolderWithItems(
      directory: temp.path,
      folderName: 'New Folder',
      itemPaths: [item.path],
    );
    await DesktopFiles.undoNewFolderWithItems(result.folder, result.moves);
    expect(File('${temp.path}/a.txt').existsSync(), isTrue);
    expect(Directory(result.folder).existsSync(), isFalse);
  });

  test('restoreFromTrash restores the trashed file', () async {
    DesktopFiles.trashDirectory = '${temp.path}/Trash';
    Directory('${temp.path}/Trash/info').createSync(recursive: true);
    Directory('${temp.path}/Trash/files').createSync(recursive: true);
    final original = '${temp.path}/notes.txt';
    File('${temp.path}/Trash/files/notes.txt').writeAsStringSync('trashed');
    File('${temp.path}/Trash/info/notes.txt.trashinfo').writeAsStringSync(
      '[Trash Info]\n'
      'Path=${Uri.encodeComponent(original)}\n'
      'DeletionDate=2026-12-15T18:00:00\n',
    );

    await DesktopFiles.restoreFromTrash(original);

    expect(File(original).readAsStringSync(), 'trashed');
    expect(File('${temp.path}/Trash/files/notes.txt').existsSync(), isFalse);
    expect(
      File('${temp.path}/Trash/info/notes.txt.trashinfo').existsSync(),
      isFalse,
    );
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

  test('icon positions are saved and loaded', () async {
    DesktopIconPositions.storageDirectory = temp.path;
    addTearDown(() => DesktopIconPositions.storageDirectory = null);
    await DesktopIconPositions.save({
      '/a': (column: 1, row: 2),
      '/b': (column: 0, row: 0),
    });
    expect(await DesktopIconPositions.load(), {
      '/a': (column: 1, row: 2),
      '/b': (column: 0, row: 0),
    });
  });

  test('an invalid icon positions file is ignored', () async {
    DesktopIconPositions.storageDirectory = temp.path;
    addTearDown(() => DesktopIconPositions.storageDirectory = null);
    File('${temp.path}/icon_positions.json').writeAsStringSync('{bad');
    expect(await DesktopIconPositions.load(), isEmpty);
  });
}
