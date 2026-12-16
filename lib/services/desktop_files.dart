import 'dart:io';

typedef FileMove = ({String from, String to});
typedef FolderWithItems = ({String folder, List<FileMove> moves});

/// File and folder operations for the desktop, done with dart:io.
///
/// Throws [FileSystemException] on failure.
class DesktopFiles {
  /// Overridden in tests to use a temporary trash directory.
  static String? trashDirectory;
  static String parentDir(String path) {
    final index = path.lastIndexOf('/');
    if (index <= 0) return '/';
    return path.substring(0, index);
  }

  static String baseName(String path) {
    final index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }

  static String join(String directory, String name) =>
      directory == '/' ? '/$name' : '$directory/$name';

  static bool exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  static bool isDirectory(String path) =>
      FileSystemEntity.typeSync(path) == FileSystemEntityType.directory;

  /// Returns a path in [directory] for [name] that does not exist yet,
  /// adding " (1)", " (2)" and so on as needed.
  static String uniquePath(String directory, String name) {
    final candidate = join(directory, name);
    if (!exists(candidate)) return candidate;

    var stem = name;
    var extension = '';
    if (!isDirectory(candidate)) {
      final dot = name.lastIndexOf('.');
      if (dot > 0) {
        stem = name.substring(0, dot);
        extension = name.substring(dot);
      }
    }
    for (var i = 1;; i++) {
      final path = join(directory, '$stem ($i)$extension');
      if (!exists(path)) return path;
    }
  }

  static String archiveNameFor(String path, {required bool isDirectory}) {
    final name = baseName(path);
    if (isDirectory) return '$name.zip';
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    return '$stem.zip';
  }

  /// Creates a uniquely named directory in [directory].
  static Future<String> createDirectory(
    String directory,
    String name,
  ) async {
    final path = uniquePath(directory, name);
    await Directory(path).create();
    return path;
  }

  /// Creates a uniquely named empty file in [directory].
  static Future<String> createFile(String directory, String name) async {
    final path = uniquePath(directory, name);
    await File(path).create();
    return path;
  }

  static String _dashSafe(String name) => name.startsWith('-') ? './$name' : name;

  /// Renames [path] to [newName] in the same directory. Returns the new path.
  static Future<String> rename(String path, String newName) async {
    if (newName.isEmpty ||
        newName.contains('/') ||
        newName == '.' ||
        newName == '..') {
      throw FileSystemException('Invalid name', path);
    }
    final target = join(parentDir(path), newName);
    if (target == path) return path;
    if (exists(target)) {
      throw FileSystemException('Already exists', target);
    }
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).rename(target);
    } else if (type == FileSystemEntityType.link) {
      await Link(path).rename(target);
    } else if (type == FileSystemEntityType.file) {
      await File(path).rename(target);
    } else {
      throw FileSystemException('Not found', path);
    }
    return target;
  }

  static Future<void> copyEntity(String source, String destination) async {
    final type = FileSystemEntity.typeSync(source, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(destination).create();
      await for (final entity in Directory(source).list(followLinks: false)) {
        await copyEntity(entity.path, join(destination, baseName(entity.path)));
      }
    } else if (type == FileSystemEntityType.link) {
      await Link(destination).create(await Link(source).target());
    } else if (type == FileSystemEntityType.file) {
      await File(source).copy(destination);
    } else {
      throw FileSystemException('Not found', source);
    }
  }

  static Future<void> moveEntity(String source, String destination) async {
    final type = FileSystemEntity.typeSync(source, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(source).rename(destination);
    } else if (type == FileSystemEntityType.link) {
      await Link(source).rename(destination);
    } else if (type == FileSystemEntityType.file) {
      await File(source).rename(destination);
    } else {
      throw FileSystemException('Not found', source);
    }
  }

  static Future<void> deleteEntity(String path) async {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else if (type == FileSystemEntityType.link) {
      await Link(path).delete();
    } else if (type == FileSystemEntityType.file) {
      await File(path).delete();
    }
  }

  static Future<void> _moveWithFallback(
    String source,
    String destination,
  ) async {
    try {
      await moveEntity(source, destination);
    } on FileSystemException {
      await copyEntity(source, destination);
      await deleteEntity(source);
    }
  }

  /// Copies or moves [paths] into [directory].
  static Future<List<FileMove>> paste({
    required List<String> paths,
    required String directory,
    required bool cut,
  }) async {
    final results = <FileMove>[];
    for (final path in paths) {
      if (!exists(path)) continue;
      final target = uniquePath(directory, baseName(path));
      if (cut) {
        await _moveWithFallback(path, target);
      } else {
        await copyEntity(path, target);
      }
      results.add((from: path, to: target));
    }
    return results;
  }

  /// Undoes a paste: moves moved entries back, or deletes copied ones.
  static Future<void> undoPaste(List<FileMove> moves, {required bool cut}) async {
    for (final move in moves.reversed) {
      if (!exists(move.to)) continue;
      if (cut) {
        await _moveWithFallback(move.to, move.from);
      } else {
        await deleteEntity(move.to);
      }
    }
  }

  /// Creates a new folder in [directory] and moves [itemPaths] into it.
  static Future<FolderWithItems> newFolderWithItems({
    required String directory,
    required String folderName,
    required List<String> itemPaths,
  }) async {
    final folder = uniquePath(directory, folderName);
    await Directory(folder).create();
    final moves = <FileMove>[];
    for (final item in itemPaths) {
      final target = join(folder, baseName(item));
      await _moveWithFallback(item, target);
      moves.add((from: item, to: target));
    }
    return (folder: folder, moves: moves);
  }

  /// Undoes [newFolderWithItems]: moves the items back and removes the folder.
  static Future<void> undoNewFolderWithItems(
    String folder,
    List<FileMove> moves,
  ) async {
    for (final move in moves.reversed) {
      if (!exists(move.to)) continue;
      await _moveWithFallback(move.to, move.from);
    }
    if (exists(folder) && isDirectory(folder)) {
      final directory = Directory(folder);
      if (directory.listSync().isEmpty) {
        await directory.delete();
      }
    }
  }

  /// Creates a zip archive of [path] in [directory] using `zip`.
  static Future<String> compress({
    required String path,
    required String directory,
    required String archiveName,
  }) async {
    final archive = uniquePath(directory, archiveName);
    final result = await Process.run(
      'zip',
      [
        '-r',
        '-q',
        _dashSafe(baseName(archive)),
        _dashSafe(baseName(path)),
      ],
      workingDirectory: directory,
    );
    if (result.exitCode != 0) {
      throw FileSystemException(
        'zip failed (${result.exitCode}): ${result.stderr}',
        path,
      );
    }
    return archive;
  }

  static String get _trashDirectory {
    if (trashDirectory != null) return trashDirectory!;
    final dataHome = Platform.environment['XDG_DATA_HOME'] ??
        '${Platform.environment['HOME'] ?? '.'}/.local/share';
    return '$dataHome/Trash';
  }

  /// Restores the most recently trashed entry whose original path was [path].
  static Future<void> restoreFromTrash(String path) async {
    final infoDir = Directory(join(_trashDirectory, 'info'));
    if (!infoDir.existsSync()) {
      throw FileSystemException('Trash info not found', path);
    }

    String? trashedName;
    String? newestDate;
    for (final entity in infoDir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.trashinfo')) continue;
      String contents;
      try {
        contents = entity.readAsStringSync();
      } catch (_) {
        continue;
      }
      String? original;
      String? deletionDate;
      for (final line in contents.split('\n')) {
        if (line.startsWith('Path=')) {
          original = line.substring('Path='.length).trim();
        } else if (line.startsWith('DeletionDate=')) {
          deletionDate = line.substring('DeletionDate='.length).trim();
        }
      }
      if (original == null) continue;
      String decoded;
      try {
        decoded = Uri.decodeComponent(original);
      } catch (_) {
        decoded = original;
      }
      if (decoded != path) continue;
      if (newestDate != null &&
          (deletionDate == null || deletionDate.compareTo(newestDate) <= 0)) {
        continue;
      }
      newestDate = deletionDate;
      final name = baseName(entity.path);
      trashedName =
          name.substring(0, name.length - '.trashinfo'.length);
    }

    if (trashedName == null) {
      throw FileSystemException('Trash entry not found', path);
    }
    final trashedPath = join(join(_trashDirectory, 'files'), trashedName);
    if (!exists(trashedPath)) {
      throw FileSystemException('Trashed file not found', path);
    }
    final target =
        exists(path) ? uniquePath(parentDir(path), baseName(path)) : path;
    await _moveWithFallback(trashedPath, target);
    final infoFile =
        File(join(join(_trashDirectory, 'info'), '$trashedName.trashinfo'));
    if (infoFile.existsSync()) infoFile.deleteSync();
  }
}

/// A simple in-app clipboard for cut and copy of desktop files.
class DesktopClipboard {
  static List<String> paths = [];
  static bool isCut = false;

  static bool get hasItems => paths.isNotEmpty;

  static void copy(List<String> items) {
    paths = List.of(items);
    isCut = false;
  }

  static void cut(List<String> items) {
    paths = List.of(items);
    isCut = true;
  }

  static void clear() {
    paths = [];
    isCut = false;
  }
}
