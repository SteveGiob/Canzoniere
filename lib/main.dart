import 'dart:convert';

import 'package:file_selector/file_selector.dart' show openFile;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stampa.dart';

void main() => runApp(const CanzoniereApp());

// ---------------------------------------------------------------- Accordi

const noteInglesi = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
const noteItaliane = ['Do', 'Do#', 'Re', 'Mib', 'Mi', 'Fa', 'Fa#', 'Sol', 'Lab', 'La', 'Sib', 'Si'];
const _semitoniIt = {'do': 0, 're': 2, 'mi': 4, 'fa': 5, 'sol': 7, 'la': 9, 'si': 11};
const _semitoniEn = {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11};

/// Legge la nota all'inizio di [s]: restituisce (semitono, caratteri letti).
(int, int)? _leggiNota(String s) {
  int? base;
  var len = 0;
  final minuscolo = s.toLowerCase();
  // "Fadd9" e' un Fa inglese (F add9), non "Fa" seguito da "dd9".
  if (!minuscolo.startsWith('fadd')) {
    for (final e in _semitoniIt.entries) {
      if (minuscolo.startsWith(e.key)) {
        base = e.value;
        len = e.key.length;
        break;
      }
    }
  }
  if (base == null && s.isNotEmpty) {
    base = _semitoniEn[s[0].toUpperCase()];
    len = 1;
  }
  if (base == null) return null;
  var nota = base;
  if (s.length > len && s[len] == '#') {
    nota++;
    len++;
  } else if (s.length > len && s[len] == 'b') {
    nota--;
    len++;
  }
  return ((nota + 12) % 12, len);
}

/// Traspone un accordo (anche con basso, es. C/E) e lo scrive nella notazione scelta.
/// Cio' che non e' riconosciuto resta invariato.
String convertiAccordo(String accordo, {int semitoni = 0, bool italiano = false}) {
  final nomi = italiano ? noteItaliane : noteInglesi;
  String converti(String parte) {
    final nota = _leggiNota(parte);
    if (nota == null) return parte;
    final nuova = (nota.$1 + semitoni) % 12;
    return nomi[(nuova + 12) % 12] + parte.substring(nota.$2);
  }

  return accordo
      .split(' ')
      .map((a) => a.split('/').map(converti).join('/'))
      .join(' ');
}

// ---------------------------------------------------------------- Testo incollato

const _nota = r'(?:Do|DO|Re|RE|Mi|MI|Fa|FA|Sol|SOL|La|LA|Si|SI|[A-G])[#b]?';
final _formaAccordo = RegExp('^$_nota'
    r'(?:maj|min|dim|aug|sus|add|m|M|\+|-|°|ø|[#b]?[0-9]+|\([^)]*\))*'
    '(?:/$_nota)?\\**\$');
final _ripetizione = RegExp(r'^\(?(x\d+|\d+x|\d+v|\d+volte)\)?$');
final _separatore = RegExp(r'^(\|+|-+)$');

/// Vero se la riga contiene solo accordi (piu' eventuali | - x2).
bool eRigaAccordi(String riga) {
  var trovato = false;
  for (final m in RegExp(r'\S+').allMatches(riga)) {
    final t = m.group(0)!;
    if (_formaAccordo.hasMatch(t)) {
      trovato = true;
    } else if (!_separatore.hasMatch(t) && !_ripetizione.hasMatch(t)) {
      return false;
    }
  }
  return trovato;
}

String _espandiTab(String riga) {
  final out = StringBuffer();
  for (final c in riga.split('')) {
    if (c == '\t') {
      out.write(' ' * (8 - out.length % 8));
    } else {
      out.write(c);
    }
  }
  return out.toString();
}

/// Trasforma il formato con parentesi, es. "[Do]Nel mezzo", in due righe:
/// accordi sopra e parole sotto. Le altre righe restano invariate.
String daParentesi(String testo) {
  final tra = RegExp(r'\[([^\]\n]*)\]');
  return testo.split('\n').map((linea) {
    final trovati = tra
        .allMatches(linea)
        .where((m) => _formaAccordo.hasMatch(m.group(1)!))
        .toList();
    if (trovati.isEmpty) return linea;
    var accordi = '';
    var parole = '';
    var fine = 0;
    for (final m in trovati) {
      parole += linea.substring(fine, m.start);
      fine = m.end;
      if (accordi.isNotEmpty && parole.length <= accordi.length) {
        if (parole.isEmpty || parole.endsWith(' ')) {
          parole = parole.padRight(accordi.length + 1);
        } else {
          accordi += ' ';
        }
      }
      accordi = accordi.padRight(parole.length) + m.group(1)!;
    }
    parole += linea.substring(fine);
    return parole.trim().isEmpty ? accordi : '$accordi\n$parole';
  }).join('\n');
}

/// Separa gli accordi dalle parole: ogni accordo va alla parola che gli sta
/// sotto (in base alla colonna).
List<List<Parola>> leggiTesto(String testo) {
  final linee = testo.split('\n').map(_espandiTab).toList();
  final righe = <List<Parola>>[];
  for (var i = 0; i < linee.length; i++) {
    if (!eRigaAccordi(linee[i])) {
      righe.add([
        for (final m in RegExp(r'\S+').allMatches(linee[i])) Parola(m.group(0)!)
      ]);
      continue;
    }
    final segni = RegExp(r'\S+').allMatches(linee[i]).toList();
    final haParole = i + 1 < linee.length &&
        linee[i + 1].trim().isNotEmpty &&
        !eRigaAccordi(linee[i + 1]);
    if (!haParole) {
      // Intro o stacco strumentale: accordi senza parole.
      righe.add([
        for (final m in segni)
          if (_formaAccordo.hasMatch(m.group(0)!))
            Parola('·', convertiAccordo(m.group(0)!))
          else if (_ripetizione.hasMatch(m.group(0)!))
            Parola(m.group(0)!)
      ]);
      continue;
    }
    final parole = RegExp(r'\S+').allMatches(linee[++i]).toList();
    final riga = [for (final m in parole) Parola(m.group(0)!)];
    // Accordi suonati nelle pause: stanno su un segnaposto prima della parola.
    final pause = [for (final _ in parole) <Parola>[]];
    final coda = <Parola>[];
    for (final m in segni) {
      final t = m.group(0)!;
      if (!_formaAccordo.hasMatch(t)) {
        if (_ripetizione.hasMatch(t)) coda.add(Parola(t));
        continue;
      }
      final accordo = convertiAccordo(t);
      final j = parole.indexWhere((p) => p.end > m.start);
      if (j < 0) {
        coda.add(Parola('·', accordo)); // oltre la fine del verso
      } else if (parole[j].start - m.end >= 2) {
        pause[j].add(Parola('·', accordo));
      } else {
        final prima = riga[j].accordo;
        riga[j].accordo = prima == null ? accordo : '$prima $accordo';
      }
    }
    righe.add([
      for (var j = 0; j < riga.length; j++) ...[...pause[j], riga[j]],
      ...coda,
    ]);
  }
  return righe;
}

// ---------------------------------------------------------------- Modello

class Parola {
  Parola(this.testo, [this.accordo]);
  String testo;
  String? accordo; // salvato sempre in notazione inglese

  Map<String, dynamic> toJson() => {'t': testo, 'a': accordo};
  factory Parola.fromJson(Map<String, dynamic> j) =>
      Parola(j['t'] as String, j['a'] as String?);
}

class Canzone {
  Canzone(
      {required this.id,
      this.titolo = '',
      this.autore = '',
      this.semitoni = 0,
      this.italiano = true,
      List<List<Parola>>? righe})
      : righe = righe ?? [];

  final String id;
  String titolo;
  String autore;
  int semitoni; // trasposizione rispetto agli accordi originali
  bool italiano; // notazione Do Re Mi oppure C D E
  List<List<Parola>> righe;

  String get testo => righe.map((r) => r.map((p) => p.testo).join(' ')).join('\n');

  /// Sostituisce il testo conservando gli accordi delle parole rimaste
  /// (sottosequenza comune piu' lunga tra vecchie e nuove parole).
  void aggiornaTesto(String nuovo) {
    final nuoveRighe = nuovo
        .split('\n')
        .map((r) => r
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .map((w) => Parola(w))
            .toList())
        .toList();
    final a = righe.expand((r) => r).toList();
    final b = nuoveRighe.expand((r) => r).toList();
    final t = List.generate(a.length + 1, (_) => List.filled(b.length + 1, 0));
    for (var i = a.length - 1; i >= 0; i--) {
      for (var j = b.length - 1; j >= 0; j--) {
        if (a[i].testo == b[j].testo) {
          t[i][j] = t[i + 1][j + 1] + 1;
        } else {
          t[i][j] = t[i + 1][j] > t[i][j + 1] ? t[i + 1][j] : t[i][j + 1];
        }
      }
    }
    var i = 0, j = 0;
    while (i < a.length && j < b.length) {
      if (a[i].testo == b[j].testo) {
        b[j].accordo = a[i].accordo;
        i++;
        j++;
      } else if (t[i + 1][j] >= t[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }
    righe = nuoveRighe;
  }

  /// Se il testo contiene righe di accordi le separa dalle parole.
  bool separaAccordi(String incollato) {
    final preparato = daParentesi(incollato.replaceAll('\r', ''));
    if (!preparato.split('\n').any(eRigaAccordi)) return false;
    final lette = leggiTesto(preparato);
    aggiornaTesto(
        lette.map((r) => r.map((p) => p.testo).join(' ')).join('\n'));
    for (var i = 0; i < lette.length; i++) {
      for (var j = 0; j < lette[i].length; j++) {
        if (lette[i][j].accordo != null) {
          // Gli accordi incollati sono nella tonalita' visualizzata.
          righe[i][j].accordo =
              convertiAccordo(lette[i][j].accordo!, semitoni: -semitoni);
        }
      }
    }
    return true;
  }

  /// Testo semplice con la riga degli accordi sopra la riga delle parole.
  String esporta() {
    final out = StringBuffer('$titolo\n');
    if (autore.isNotEmpty) out.writeln(autore);
    out.writeln();
    for (final riga in righe) {
      var accordi = '';
      var parole = '';
      for (final p in riga) {
        final c = p.accordo == null
            ? ''
            : convertiAccordo(p.accordo!, semitoni: semitoni, italiano: italiano);
        final larghezza =
            (c.length > p.testo.length ? c.length : p.testo.length) + 1;
        accordi += c.padRight(larghezza);
        parole += (p.testo == '·' ? '' : p.testo).padRight(larghezza);
      }
      if (accordi.trim().isNotEmpty) out.writeln(accordi.trimRight());
      if (parole.trim().isNotEmpty || accordi.trim().isEmpty) {
        out.writeln(parole.trimRight());
      }
    }
    return out.toString();
  }

  /// Formato CRD (ChordPro): accordi tra parentesi quadre dentro il testo.
  String crd() {
    final out = StringBuffer();
    if (titolo.isNotEmpty) out.writeln('{title: $titolo}');
    if (autore.isNotEmpty) out.writeln('{artist: $autore}');
    out.writeln();
    for (final riga in righe) {
      out.writeln(riga.map((p) {
        final accordi = p.accordo == null
            ? ''
            : convertiAccordo(p.accordo!,
                    semitoni: semitoni, italiano: italiano)
                .split(' ')
                .map((a) => '[$a]')
                .join();
        return accordi + (p.testo == '·' ? '' : p.testo);
      }).join(' '));
    }
    return out.toString();
  }

  /// Nome del file senza caratteri vietati.
  String get nomeFile {
    final nome = titolo.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    return '${nome.isEmpty ? 'canzone' : nome}.crd';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'titolo': titolo,
        'autore': autore,
        'semitoni': semitoni,
        'italiano': italiano,
        'righe': righe.map((r) => r.map((p) => p.toJson()).toList()).toList(),
      };

  factory Canzone.fromJson(Map<String, dynamic> j) => Canzone(
        id: j['id'] as String,
        titolo: j['titolo'] as String,
        autore: j['autore'] as String? ?? '',
        semitoni: j['semitoni'] as int? ?? 0,
        italiano: j['italiano'] as bool? ?? true,
        righe: (j['righe'] as List)
            .map((r) => (r as List)
                .map((p) => Parola.fromJson(p as Map<String, dynamic>))
                .toList())
            .toList(),
      );
}

// ---------------------------------------------------------------- Importazione

/// Crea una canzone dal contenuto di un file CRD: ChordPro (accordi tra
/// parentesi quadre) oppure testo con gli accordi sopra le parole.
Canzone leggiCrd(String contenuto, {required String id, required String nome}) {
  final canzone = Canzone(id: id);
  final direttiva = RegExp(r'^\{\s*([A-Za-z_]+)\s*(?::\s*(.*?))?\s*\}$');
  final linee = <String>[];
  for (final linea
      in contenuto.replaceAll('﻿', '').replaceAll('\r', '').split('\n')) {
    final d = direttiva.firstMatch(linea.trim());
    if (d == null) {
      if (!linea.startsWith('# ')) linee.add(linea); // "# " = commento
      continue;
    }
    final chiave = d.group(1)!.toLowerCase();
    final valore = d.group(2) ?? '';
    if (chiave == 'title' || chiave == 't') {
      canzone.titolo = valore;
    } else if (chiave == 'artist' || chiave == 'subtitle' || chiave == 'st') {
      canzone.autore = valore;
    } else if (chiave == 'comment' || chiave == 'c') {
      linee.add(valore);
    }
  }
  if (canzone.titolo.isEmpty) {
    canzone.titolo = nome.replaceFirst(RegExp(r'\.[^.]*$'), '');
  }
  while (linee.isNotEmpty && linee.first.trim().isEmpty) {
    linee.removeAt(0);
  }
  while (linee.isNotEmpty && linee.last.trim().isEmpty) {
    linee.removeLast();
  }

  final tra = RegExp(r'\[([^\]]*)\]');
  bool eAccordo(Match m) => _formaAccordo.hasMatch(m.group(1)!);
  if (linee.any((l) => tra.allMatches(l).any(eAccordo))) {
    canzone.righe = [
      for (final linea in linee)
        [
          for (final pezzo in RegExp(r'\S+').allMatches(linea))
            () {
              final accordi = <String>[];
              final parola = pezzo.group(0)!.replaceAllMapped(tra, (m) {
                if (!eAccordo(m)) return m.group(0)!;
                accordi.add(convertiAccordo(m.group(1)!));
                return '';
              });
              return Parola(parola.isEmpty ? '·' : parola,
                  accordi.isEmpty ? null : accordi.join(' '));
            }(),
        ],
    ];
  } else if (!canzone.separaAccordi(linee.join('\n'))) {
    canzone.aggiornaTesto(linee.join('\n'));
  }
  // Mantiene la notazione usata nel file: guarda solo gli accordi.
  final accordiNelFile = [
    for (final l in linee) ...[
      for (final m in tra.allMatches(l))
        if (eAccordo(m)) m.group(1)!,
      if (eRigaAccordi(l)) ...l.trim().split(RegExp(r'\s+')),
    ]
  ].where(_formaAccordo.hasMatch).toList();
  if (accordiNelFile.isNotEmpty) {
    final italiano = RegExp(r'^(Do|DO|Re|RE|Mi|MI|Fa(?!dd)|FA|Sol|SOL|La|LA|Si|SI)');
    canzone.italiano = accordiNelFile.any(italiano.hasMatch);
  }
  return canzone;
}

// ---------------------------------------------------------------- App

class CanzoniereApp extends StatelessWidget {
  const CanzoniereApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Canzoniere',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.deepPurple),
        darkTheme: ThemeData(
            colorSchemeSeed: Colors.deepPurple, brightness: Brightness.dark),
        home: const ElencoPagina(),
      );
}

class ElencoPagina extends StatefulWidget {
  const ElencoPagina({super.key});

  @override
  State<ElencoPagina> createState() => _ElencoPaginaState();
}

class _ElencoPaginaState extends State<ElencoPagina> {
  static const _chiave = 'canzoni';
  List<Canzone> canzoni = [];
  bool caricato = false;

  @override
  void initState() {
    super.initState();
    _carica();
  }

  Future<void> _carica() async {
    final prefs = await SharedPreferences.getInstance();
    final dati = prefs.getString(_chiave);
    if (!mounted) return;
    setState(() {
      if (dati != null) {
        canzoni = (jsonDecode(dati) as List)
            .map((j) => Canzone.fromJson(j as Map<String, dynamic>))
            .toList();
      }
      caricato = true;
    });
  }

  Future<void> _salva() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _chiave, jsonEncode(canzoni.map((c) => c.toJson()).toList()));
  }

  Future<void> _apri(Canzone c) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => CanzonePagina(canzone: c, onModifica: _salva)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _importa() async {
    try {
      final file = await openFile();
      if (file == null) return; // scelta annullata
      final bytes = await file.readAsBytes();
      if (bytes.length > 500000 || bytes.contains(0)) {
        throw const FormatException('non è un file di testo');
      }
      String contenuto;
      try {
        contenuto = utf8.decode(bytes);
      } on FormatException {
        contenuto = latin1.decode(bytes); // file creati con vecchi programmi
      }
      if (!mounted) return;
      final c = leggiCrd(contenuto,
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          nome: file.name);
      setState(() => canzoni.insert(0, c));
      await _salva();
      if (mounted) await _apri(c);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Importazione non riuscita: $e')));
    }
  }

  void _nuova() {
    final c = Canzone(id: DateTime.now().microsecondsSinceEpoch.toString());
    setState(() => canzoni.insert(0, c));
    _salva();
    _apri(c);
  }

  Future<void> _elimina(Canzone c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminare la canzone?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annulla')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Elimina')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => canzoni.remove(c));
    _salva();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Le mie canzoni'),
          actions: [
            TextButton.icon(
                onPressed: caricato ? _importa : null,
                icon: const Icon(Icons.file_upload),
                label: const Text('Importa CRD')),
          ],
        ),
        floatingActionButton: caricato
            ? FloatingActionButton.extended(
                onPressed: _nuova,
                icon: const Icon(Icons.add),
                label: const Text('Nuova'))
            : null,
        body: !caricato
            ? const Center(child: CircularProgressIndicator())
            : canzoni.isEmpty
                ? const Center(child: Text('Tocca "Nuova" per iniziare'))
                : ListView(
                    children: [
                      for (final c in canzoni)
                        ListTile(
                          leading: const Icon(Icons.music_note),
                          title: Text(
                              c.titolo.isEmpty ? 'Senza titolo' : c.titolo),
                          subtitle: c.autore.isEmpty ? null : Text(c.autore),
                          onTap: () => _apri(c),
                          trailing: IconButton(
                              tooltip: 'Elimina',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _elimina(c)),
                        ),
                    ],
                  ),
      );
}

class CanzonePagina extends StatefulWidget {
  const CanzonePagina(
      {super.key, required this.canzone, required this.onModifica});
  final Canzone canzone;
  final Future<void> Function() onModifica;

  @override
  State<CanzonePagina> createState() => _CanzonePaginaState();
}

class _CanzonePaginaState extends State<CanzonePagina> {
  late final titolo = TextEditingController(text: widget.canzone.titolo);
  late final autore = TextEditingController(text: widget.canzone.autore);
  late final testo = TextEditingController(text: widget.canzone.testo);
  late bool modificaTesto = widget.canzone.testo.trim().isEmpty;
  bool get italiano => widget.canzone.italiano;
  int get semitoni => widget.canzone.semitoni;

  bool _separa() {
    if (!widget.canzone.separaAccordi(testo.text)) return false;
    testo.text = widget.canzone.testo;
    precedente = testo.text;
    widget.onModifica();
    return true;
  }

  late String precedente = widget.canzone.testo;

  void _testoCambiato(String v) {
    // Piu' righe arrivate tutte insieme: e' un testo incollato.
    final incollato = v.length - precedente.length > 5 &&
        '\n'.allMatches(v).length > '\n'.allMatches(precedente).length;
    precedente = v;
    if (incollato && _separa()) {
      FocusScope.of(context).unfocus();
      setState(() => modificaTesto = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Accordi riconosciuti e separati dal testo')));
      return;
    }
    widget.canzone.aggiornaTesto(v);
    widget.onModifica();
  }

  @override
  void dispose() {
    _separa(); // anche uscendo senza passare dalla scheda Accordi
    titolo.dispose();
    autore.dispose();
    testo.dispose();
    super.dispose();
  }

  Future<void> _scegliAccordo(Parola p) async {
    final scelta = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SceltaAccordo(
        parola: p.testo,
        italiano: italiano,
        semitoni: semitoni,
      ),
    );
    if (scelta == null || !mounted) return; // finestra chiusa
    // La scelta e' nella tonalita' visualizzata: si riporta a quella originale.
    setState(() => p.accordo =
        scelta.isEmpty ? null : convertiAccordo(scelta, semitoni: -semitoni));
    widget.onModifica();
  }

  Future<void> _copia() async {
    _separa();
    await Clipboard.setData(ClipboardData(text: widget.canzone.esporta()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Canzone copiata negli appunti')));
  }

  Future<void> _esporta() async {
    FocusScope.of(context).unfocus();
    _separa();
    final c = widget.canzone;
    final box = context.findRenderObject() as RenderBox?; // serve su iPad
    try {
      await SharePlus.instance.share(ShareParams(
        files: [
          XFile.fromData(utf8.encode(c.crd()), mimeType: 'text/plain')
        ],
        fileNameOverrides: [c.nomeFile],
        sharePositionOrigin:
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Esportazione non riuscita: $e')));
    }
  }

  Future<void> _stampa() async {
    FocusScope.of(context).unfocus();
    _separa();
    try {
      await stampaCanzone(widget.canzone);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Stampa non riuscita: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Canzone'),
        actions: [
          IconButton(
              tooltip: 'Stampa o salva in PDF',
              icon: const Icon(Icons.print),
              onPressed: _stampa),
          IconButton(
              tooltip: 'Esporta in formato CRD',
              icon: const Icon(Icons.file_download),
              onPressed: _esporta),
          IconButton(
              tooltip: 'Copia canzone',
              icon: const Icon(Icons.copy),
              onPressed: _copia),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800), // tablet
            child: Column(
              children: [
                _campo(titolo, 'TITOLO', (v) => widget.canzone.titolo = v),
                _campo(autore, 'AUTORE', (v) => widget.canzone.autore = v),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('Testo')),
                      ButtonSegment(value: false, label: Text('Accordi')),
                    ],
                    selected: {modificaTesto},
                    onSelectionChanged: (s) {
                      FocusScope.of(context).unfocus();
                      if (!s.first) _separa();
                      setState(() => modificaTesto = s.first);
                    },
                  ),
                ),
                Expanded(child: modificaTesto ? _editor() : _foglio()),
                // Nascosta con la tastiera aperta, per lasciare spazio.
                if (MediaQuery.of(context).viewInsets.bottom == 0)
                  _barraTonalita(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _campo(TextEditingController controller, String etichetta,
          void Function(String) salva) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: TextField(
          controller: controller,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
              labelText: etichetta,
              isDense: true,
              border: const OutlineInputBorder()),
          onChanged: (v) {
            salva(v);
            widget.onModifica();
          },
        ),
      );

  /// Separa eventuali accordi incollati, applica la modifica e la mostra.
  void _cambia(void Function(Canzone c) modifica) {
    FocusScope.of(context).unfocus();
    _separa();
    setState(() {
      modifica(widget.canzone);
      modificaTesto = false;
    });
    widget.onModifica();
  }

  Widget _editor() => Padding(
        padding: const EdgeInsets.all(16),
        child: TextField(
          controller: testo,
          expands: true,
          maxLines: null,
          textAlignVertical: TextAlignVertical.top,
          // Spaziatura fissa: gli accordi incollati restano allineati.
          style: const TextStyle(
              fontFamily: 'monospace', fontFamilyFallback: ['Courier']),
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
              hintText: 'Scrivi o incolla qui il testo, anche con gli accordi sopra',
              border: OutlineInputBorder()),
          autocorrect: false,
          onChanged: _testoCambiato,
        ),
      );

  Widget _foglio() {
    final colore = Theme.of(context).colorScheme.primary;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final riga in widget.canzone.righe)
          if (riga.isEmpty)
            const SizedBox(height: 24)
          else
            Wrap(
              children: [
                for (final p in riga)
                  InkWell(
                    onTap: () => _scegliAccordo(p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            p.accordo == null
                                ? ' '
                                : convertiAccordo(p.accordo!,
                                    semitoni: semitoni, italiano: italiano),
                            style: TextStyle(
                                color: colore,
                                fontWeight: FontWeight.bold,
                                fontSize: 16),
                          ),
                          Text(p.testo, style: const TextStyle(fontSize: 18)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
      ],
    );
  }

  Widget _barraTonalita() => Padding(
        padding: const EdgeInsets.all(8),
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            Text('Trasporta (${semitoni > 0 ? '+' : ''}$semitoni)'),
            OutlinedButton(
                onPressed: () => _cambia((c) => c.semitoni--),
                child: const Text('− ½ tono')),
            OutlinedButton(
                onPressed: () => _cambia((c) => c.semitoni++),
                child: const Text('+ ½ tono')),
            FilledButton.tonal(
                onPressed: () => _cambia((c) => c.italiano = !c.italiano),
                child: Text(
                    italiano ? 'Converti in inglese' : 'Converti in italiano')),
          ],
        ),
      );
}

class SceltaAccordo extends StatefulWidget {
  const SceltaAccordo(
      {super.key,
      required this.parola,
      required this.italiano,
      required this.semitoni});
  final String parola;
  final bool italiano;
  final int semitoni;

  @override
  State<SceltaAccordo> createState() => _SceltaAccordoState();
}

class _SceltaAccordoState extends State<SceltaAccordo> {
  static const tipi = {
    '': 'magg.',
    'm': 'min.',
    '7': '7',
    'm7': 'm7',
    'maj7': 'maj7',
    'sus4': 'sus4',
    'dim': 'dim',
  };
  String tipo = '';
  final libero = TextEditingController();

  @override
  void dispose() {
    libero.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final note = widget.italiano ? noteItaliane : noteInglesi;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Accordo su "${widget.parola}"',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Wrap(spacing: 6, children: [
            for (final t in tipi.entries)
              ChoiceChip(
                  label: Text(t.value),
                  selected: tipo == t.key,
                  onSelected: (_) => setState(() => tipo = t.key)),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final n in note)
              FilledButton.tonal(
                  onPressed: () => Navigator.pop(context, '$n$tipo'),
                  child: Text('$n$tipo')),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: libero,
            decoration: const InputDecoration(
                labelText: 'Altro accordo (es. Sol/Si), poi Invio'),
            onSubmitted: (v) {
              if (v.trim().isNotEmpty) Navigator.pop(context, v.trim());
            },
          ),
          TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Togli accordo')),
        ],
      ),
    );
  }
}
