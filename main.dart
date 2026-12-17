import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

void main() => runApp(const ExplorerApp());

class ExplorerApp extends StatelessWidget {
  const ExplorerApp({super.key});

  ThemeData _theme(Brightness b) => ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF5B6CFF),
        brightness: b,
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Simple Explorator',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: const ExplorerPage(),
    );
  }
}

// ---------------------------------------------------------------- typy plików

enum Kind { folder, image, video, audio, archive, text, code, pdf, apk, doc, other }

const _img = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic'};
const _vid = {'mp4', 'mkv', 'avi', 'mov', 'webm', '3gp'};
const _aud = {'mp3', 'wav', 'ogg', 'flac', 'm4a', 'aac'};
const _arc = {'zip', 'rar', '7z', 'tar', 'gz'};
const _txt = {'txt', 'md', 'log', 'csv', 'ini', 'cfg', 'conf'};
const _code = {
  'dart', 'py', 'js', 'ts', 'java', 'kt', 'c', 'cpp', 'h', 'cs', 'html', 'css',
  'json', 'xml', 'yml', 'yaml', 'sh', 'bat', 'sk', 'lua', 'php', 'sql', 'gradle'
};
const _doc = {'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt'};

Kind kindOf(FileSystemEntity e) {
  if (e is Directory) return Kind.folder;
  final ext = p.extension(e.path).toLowerCase().replaceFirst('.', '');
  if (_img.contains(ext)) return Kind.image;
  if (_vid.contains(ext)) return Kind.video;
  if (_aud.contains(ext)) return Kind.audio;
  if (_arc.contains(ext)) return Kind.archive;
  if (_txt.contains(ext)) return Kind.text;
  if (_code.contains(ext)) return Kind.code;
  if (_doc.contains(ext)) return Kind.doc;
  if (ext == 'pdf') return Kind.pdf;
  if (ext == 'apk') return Kind.apk;
  return Kind.other;
}

bool isZip(String path) => p.extension(path).toLowerCase() == '.zip';

class KindStyle {
  final IconData icon;
  final Color color;
  const KindStyle(this.icon, this.color);
}

KindStyle styleOf(Kind k) {
  switch (k) {
    case Kind.folder:
      return const KindStyle(Icons.folder_rounded, Color(0xFFFFB300));
    case Kind.image:
      return const KindStyle(Icons.image_rounded, Color(0xFF26A69A));
    case Kind.video:
      return const KindStyle(Icons.movie_rounded, Color(0xFFEF5350));
    case Kind.audio:
      return const KindStyle(Icons.music_note_rounded, Color(0xFFAB47BC));
    case Kind.archive:
      return const KindStyle(Icons.folder_zip_rounded, Color(0xFFFF7043));
    case Kind.text:
      return const KindStyle(Icons.description_rounded, Color(0xFF78909C));
    case Kind.code:
      return const KindStyle(Icons.code_rounded, Color(0xFF42A5F5));
    case Kind.pdf:
      return const KindStyle(Icons.picture_as_pdf_rounded, Color(0xFFE53935));
    case Kind.apk:
      return const KindStyle(Icons.android_rounded, Color(0xFF66BB6A));
    case Kind.doc:
      return const KindStyle(Icons.article_rounded, Color(0xFF5C6BC0));
    case Kind.other:
      return const KindStyle(Icons.insert_drive_file_rounded, Color(0xFF8D6E63));
  }
}

String fmtSize(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String fmtDate(DateTime d) {
  String t(int n) => n.toString().padLeft(2, '0');
  return '${t(d.day)}.${t(d.month)}.${d.year} ${t(d.hour)}:${t(d.minute)}';
}

Future<String> extractZip(String zipPath) async {
  final base = p.join(p.dirname(zipPath), p.basenameWithoutExtension(zipPath));
  var out = base;
  var i = 1;
  while (await Directory(out).exists()) {
    out = '$base ($i)';
    i++;
  }
  await Directory(out).create(recursive: true);
  final target = out;
  await Isolate.run(() {
    extractFileToDisk(zipPath, target);
  });
  return out;
}

Widget fileIcon(FileSystemEntity e, Kind k, {double size = 46}) {
  final s = styleOf(k);
  if (k == Kind.image) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.file(
        File(e.path),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: 120,
        errorBuilder: (_, __, ___) => _iconBox(s, size),
      ),
    );
  }
  return _iconBox(s, size);
}

Widget _iconBox(KindStyle s, double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: s.color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(s.icon, color: s.color, size: size * 0.58),
    );

// ------------------------------------------------------------- główny ekran

class ExplorerPage extends StatefulWidget {
  const ExplorerPage({super.key});
  @override
  State<ExplorerPage> createState() => _ExplorerPageState();
}

class _ExplorerPageState extends State<ExplorerPage> {
  final Directory root = Directory('/storage/emulated/0');
  late Directory dir = root;
  List<FileSystemEntity> items = [];
  final Map<String, FileStat> stats = {};
  bool loading = true;
  bool granted = false;
  bool showHidden = false;
  bool searching = false;
  String query = '';
  int sort = 0; // 0 nazwa, 1 data, 2 rozmiar

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    var st = await Permission.manageExternalStorage.request();
    if (!st.isGranted) st = await Permission.storage.request();
    granted = st.isGranted;
    if (granted) {
      await _load();
    } else {
      setState(() => loading = false);
    }
  }

  Future<void> _load([Directory? d]) async {
    if (d != null) dir = d;
    setState(() => loading = true);
    try {
      var list = await dir.list().toList();
      if (!showHidden) {
        list = list.where((e) => !p.basename(e.path).startsWith('.')).toList();
      }
      stats.clear();
      for (final e in list) {
        try {
          stats[e.path] = await e.stat();
        } catch (_) {}
      }
      list.sort((a, b) {
        final ad = a is Directory, bd = b is Directory;
        if (ad != bd) return ad ? -1 : 1;
        if (sort == 1) {
          final x = stats[a.path]?.modified ?? DateTime(0);
          final y = stats[b.path]?.modified ?? DateTime(0);
          return y.compareTo(x);
        }
        if (sort == 2) {
          return (stats[b.path]?.size ?? 0).compareTo(stats[a.path]?.size ?? 0);
        }
        return p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase());
      });
      items = list;
    } catch (e) {
      items = [];
      _snack('Nie można otworzyć folderu: $e');
    }
    if (mounted) setState(() => loading = false);
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
  }

  bool get atRoot => p.equals(dir.path, root.path);

  void _up() {
    if (searching) {
      setState(() {
        searching = false;
        query = '';
      });
      return;
    }
    if (!atRoot) _load(dir.parent);
  }

  Future<void> _open(FileSystemEntity e) async {
    if (e is Directory) {
      setState(() {
        searching = false;
        query = '';
      });
      await _load(e);
    } else {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => PreviewPage(file: File(e.path))));
      _load();
    }
  }

  Future<String?> _askText(String title, String initial) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _newFolder() async {
    final n = await _askText('Nowy folder', '');
    if (n == null || n.isEmpty) return;
    try {
      await Directory(p.join(dir.path, n)).create();
      _load();
    } catch (e) {
      _snack('Błąd: $e');
    }
  }

  Future<void> _rename(FileSystemEntity e) async {
    final n = await _askText('Zmień nazwę', p.basename(e.path));
    if (n == null || n.isEmpty) return;
    try {
      await e.rename(p.join(p.dirname(e.path), n));
      _load();
    } catch (err) {
      _snack('Błąd: $err');
    }
  }

  Future<void> _delete(FileSystemEntity e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Usunąć?'),
        content: Text(p.basename(e.path)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Usuń')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await e.delete(recursive: true);
      _load();
    } catch (err) {
      _snack('Błąd: $err');
    }
  }

  Future<void> _unzip(FileSystemEntity e) async {
    _snack('Rozpakowywanie...');
    try {
      final out = await extractZip(e.path);
      _snack('Rozpakowano do: ${p.basename(out)}');
      _load();
    } catch (err) {
      _snack('Błąd rozpakowywania: $err');
    }
  }

  void _details(FileSystemEntity e) {
    final s = stats[e.path];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.basename(e.path)),
        content: Text('Ścieżka:\n${e.path}\n\n'
            '${e is File ? 'Rozmiar: ${fmtSize(s?.size ?? 0)}\n' : ''}'
            'Zmieniono: ${s != null ? fmtDate(s.modified) : '-'}'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  void _menu(FileSystemEntity e) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        Widget tile(IconData i, String t, VoidCallback f) => ListTile(
              leading: Icon(i),
              title: Text(t),
              onTap: () {
                Navigator.pop(ctx);
                f();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: fileIcon(e, kindOf(e), size: 40),
                title: Text(p.basename(e.path), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const Divider(height: 1),
              if (e is File && isZip(e.path)) tile(Icons.unarchive_rounded, 'Rozpakuj tutaj', () => _unzip(e)),
              tile(Icons.drive_file_rename_outline_rounded, 'Zmień nazwę', () => _rename(e)),
              tile(Icons.info_outline_rounded, 'Szczegóły', () => _details(e)),
              tile(Icons.delete_outline_rounded, 'Usuń', () => _delete(e)),
            ],
          ),
        );
      },
    );
  }

  Widget _breadcrumbs() {
    final rel = p.relative(dir.path, from: root.path);
    final parts = rel == '.' ? <String>[] : p.split(rel);
    final cs = Theme.of(context).colorScheme;
    Widget chip(String label, VoidCallback f, {bool last = false}) => InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: f,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Text(label,
                style: TextStyle(
                    fontWeight: last ? FontWeight.bold : FontWeight.normal,
                    color: last ? cs.primary : cs.onSurfaceVariant)),
          ),
        );
    final children = <Widget>[
      chip('Pamięć', () => _load(root), last: parts.isEmpty),
    ];
    var path = root.path;
    for (var i = 0; i < parts.length; i++) {
      path = p.join(path, parts[i]);
      final target = path;
      children.add(Icon(Icons.chevron_right_rounded, size: 18, color: cs.outline));
      children.add(chip(parts[i], () => _load(Directory(target)), last: i == parts.length - 1));
    }
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        reverse: true,
        children: [Row(children: children)],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = query.isEmpty
        ? items
        : items.where((e) => p.basename(e.path).toLowerCase().contains(query.toLowerCase())).toList();

    return PopScope(
      canPop: atRoot && !searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _up();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: (!atRoot || searching)
              ? IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: _up)
              : const Icon(Icons.folder_open_rounded),
          title: searching
              ? TextField(
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Szukaj w folderze...', border: InputBorder.none),
                  onChanged: (v) => setState(() => query = v),
                )
              : const Text('Simple Explorator'),
          actions: [
            if (!searching)
              IconButton(icon: const Icon(Icons.search_rounded), onPressed: () => setState(() => searching = true)),
            PopupMenuButton<int>(
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (v) {
                if (v <= 2) {
                  sort = v;
                  _load();
                } else if (v == 3) {
                  showHidden = !showHidden;
                  _load();
                }
              },
              itemBuilder: (_) => [
                CheckedPopupMenuItem(value: 0, checked: sort == 0, child: const Text('Sortuj: nazwa')),
                CheckedPopupMenuItem(value: 1, checked: sort == 1, child: const Text('Sortuj: data')),
                CheckedPopupMenuItem(value: 2, checked: sort == 2, child: const Text('Sortuj: rozmiar')),
                const PopupMenuDivider(),
                CheckedPopupMenuItem(value: 3, checked: showHidden, child: const Text('Ukryte pliki')),
              ],
            ),
          ],
        ),
        floatingActionButton: granted
            ? FloatingActionButton.extended(
                onPressed: _newFolder,
                icon: const Icon(Icons.create_new_folder_rounded),
                label: const Text('Folder'),
              )
            : null,
        body: !granted && !loading
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline_rounded, size: 64),
                      const SizedBox(height: 16),
                      const Text('Aplikacja potrzebuje dostępu do plików.', textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () async {
                          await openAppSettings();
                        },
                        child: const Text('Otwórz ustawienia'),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => loading = true);
                          _init();
                        },
                        child: const Text('Spróbuj ponownie'),
                      ),
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  _breadcrumbs(),
                  const Divider(height: 1),
                  Expanded(
                    child: loading
                        ? const Center(child: CircularProgressIndicator())
                        : shown.isEmpty
                            ? const Center(child: Text('Pusto'))
                            : RefreshIndicator(
                                onRefresh: () => _load(),
                                child: ListView.builder(
                                  padding: const EdgeInsets.only(bottom: 90),
                                  itemCount: shown.length,
                                  itemBuilder: (_, i) {
                                    final e = shown[i];
                                    final k = kindOf(e);
                                    final s = stats[e.path];
                                    final date = s != null ? fmtDate(s.modified) : '';
                                    return ListTile(
                                      leading: fileIcon(e, k),
                                      title: Text(p.basename(e.path), maxLines: 1, overflow: TextOverflow.ellipsis),
                                      subtitle: Text(e is File ? '${fmtSize(s?.size ?? 0)}  •  $date' : date),
                                      trailing: e is Directory ? const Icon(Icons.chevron_right_rounded) : null,
                                      onTap: () => _open(e),
                                      onLongPress: () => _menu(e),
                                    );
                                  },
                                ),
                              ),
                  ),
                ],
              ),
      ),
    );
  }
}

// ------------------------------------------------------------------ podgląd

class PreviewPage extends StatefulWidget {
  final File file;
  const PreviewPage({super.key, required this.file});
  @override
  State<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<PreviewPage> {
  late final Kind kind = kindOf(widget.file);
  String? text;
  List<(String, int, bool)>? zipEntries;
  String? error;
  bool busy = false;

  bool get zip => isZip(widget.file.path);
  bool get textual => kind == Kind.text || kind == Kind.code;

  @override
  void initState() {
    super.initState();
    if (textual) _loadText();
    if (zip) _loadZip();
  }

  Future<void> _loadText() async {
    try {
      final bytes = await widget.file.openRead(0, 200 * 1024).expand((c) => c).toList();
      final t = utf8.decode(bytes, allowMalformed: true);
      final big = (await widget.file.length()) > 200 * 1024;
      if (mounted) setState(() => text = big ? '$t\n\n... (plik obcięty, pokazano pierwsze 200 KB)' : t);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _loadZip() async {
    final path = widget.file.path;
    try {
      final list = await Isolate.run(() {
        final input = InputFileStream(path);
        final a = ZipDecoder().decodeBuffer(input);
        final r = a.files.map((f) => (f.name, f.size, f.isFile)).toList();
        input.close();
        return r;
      });
      if (mounted) setState(() => zipEntries = list);
    } catch (e) {
      if (mounted) setState(() => error = 'Nie można odczytać ZIP: $e');
    }
  }

  Future<void> _extract() async {
    setState(() => busy = true);
    try {
      final out = await extractZip(widget.file.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rozpakowano do: ${p.basename(out)}'), behavior: SnackBarBehavior.floating));
    } catch (e) {
      if (mounted) setState(() => error = 'Błąd rozpakowywania: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  Widget _body() {
    if (error != null) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(error!)));

    if (kind == Kind.image) {
      return InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: Image.file(widget.file,
              errorBuilder: (_, __, ___) => const Text('Nie można wyświetlić obrazu')),
        ),
      );
    }

    if (textual) {
      if (text == null) return const Center(child: CircularProgressIndicator());
      return SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: SelectableText(text!, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
      );
    }

    if (zip) {
      if (zipEntries == null) return const Center(child: CircularProgressIndicator());
      return ListView.builder(
        padding: const EdgeInsets.only(bottom: 90),
        itemCount: zipEntries!.length,
        itemBuilder: (_, i) {
          final (name, size, isFile) = zipEntries![i];
          final fake = isFile ? File(name) : Directory(name);
          return ListTile(
            dense: true,
            leading: fileIcon(fake, kindOf(fake), size: 36),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: isFile ? Text(fmtSize(size)) : null,
          );
        },
      );
    }

    final s = styleOf(kind);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(s.icon, size: 96, color: s.color),
          const SizedBox(height: 12),
          Text(p.basename(widget.file.path), textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(fmtSize(widget.file.lengthSync())),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () async {
              final r = await OpenFilex.open(widget.file.path);
              if (r.type != ResultType.done && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message)));
              }
            },
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Otwórz w innej aplikacji'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(p.basename(widget.file.path), overflow: TextOverflow.ellipsis),
        actions: [
          if (kind != Kind.other && kind != Kind.apk && !zip || kind == Kind.pdf)
            IconButton(
              tooltip: 'Otwórz w innej aplikacji',
              icon: const Icon(Icons.open_in_new_rounded),
              onPressed: () => OpenFilex.open(widget.file.path),
            ),
        ],
      ),
      floatingActionButton: zip
          ? FloatingActionButton.extended(
              onPressed: busy ? null : _extract,
              icon: busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.unarchive_rounded),
              label: Text(busy ? 'Rozpakowuję...' : 'Rozpakuj'),
            )
          : null,
      body: _body(),
    );
  }
}
