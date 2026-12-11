import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'main.dart';

const _margine = 36.0;
const _spazioColonne = 18.0;
const _interlinea = 1.2;

/// Apre la finestra di stampa (da cui si puo' anche salvare il PDF).
Future<void> stampaCanzone(Canzone c) => Printing.layoutPdf(
      name: c.titolo.isEmpty ? 'Canzone' : c.titolo,
      format: PdfPageFormat.a4,
      onLayout: (_) => creaPdf(c),
    );

/// I font standard del PDF non hanno apostrofi e virgolette tipografici.
String _pulisci(String s) => s
    .replaceAll(RegExp('[‘’]'), "'")
    .replaceAll(RegExp('[“”]'), '"')
    .replaceAll(RegExp('[–—]'), '-')
    .replaceAll('…', '...')
    .replaceAll(RegExp('[^\x00-\xFF]'), '?');

class _Cella {
  _Cella(this.accordo, this.testo, this.larghezza);
  final String accordo;
  final String testo;
  final double larghezza;
}

/// Un verso della canzone, eventualmente andato a capo su piu' righe.
class _Verso {
  _Verso(this.linee, this.corpo);
  final List<List<_Cella>> linee;
  final double corpo;

  bool get vuoto => linee.isEmpty;

  double get altezza {
    if (vuoto) return corpo;
    var h = 0.0;
    for (final l in linee) {
      if (l.any((c) => c.accordo.isNotEmpty)) h += corpo * _interlinea;
      if (l.any((c) => c.testo.isNotEmpty)) h += corpo * _interlinea;
    }
    return h;
  }
}

double _somma(Iterable<_Verso> versi) =>
    versi.fold(0.0, (h, v) => h + v.altezza);

Future<Uint8List> creaPdf(Canzone c) async {
  final doc = pw.Document();
  final misura = PdfDocument();
  final normale = PdfFont.helvetica(misura);
  final grassetto = PdfFont.helveticaBold(misura);
  double largo(PdfFont f, String s, double corpo) =>
      f.stringMetrics(s).advanceWidth * corpo;

  const formato = PdfPageFormat.a4;
  final larghezzaPagina = formato.width - 2 * _margine;
  final titolo =
      _pulisci(c.titolo.trim().isEmpty ? 'Senza titolo' : c.titolo.trim())
          .toUpperCase();
  final autore =
      c.autore.trim().isEmpty ? '' : ' (${_pulisci(c.autore.trim())})';
  final righeTitolo = ((largo(grassetto, titolo, 16) +
              largo(normale, autore, 12)) /
          larghezzaPagina)
      .ceil();
  final altezzaTitolo = righeTitolo * 20.0 + 14;
  final altezza = formato.height - 2 * _margine - altezzaTitolo - 4;

  List<_Verso> componi(double corpo, double larghezza) => [
        for (final riga in c.righe)
          _Verso(() {
            final linee = <List<_Cella>>[];
            var usata = 0.0;
            for (final p in riga) {
              final accordo = p.accordo == null
                  ? ''
                  : _pulisci(convertiAccordo(p.accordo!,
                      semitoni: c.semitoni, italiano: c.italiano));
              final testo = p.testo == '·' ? '' : _pulisci(p.testo);
              final a = largo(grassetto, '$accordo ', corpo);
              final t = largo(normale, '$testo ', corpo);
              final w = (a > t ? a : t) + 1;
              if (linee.isEmpty || usata + w > larghezza) {
                linee.add([]);
                usata = 0;
              }
              linee.last.add(_Cella(accordo, testo, w));
              usata += w;
            }
            return linee;
          }(), corpo),
      ];

  // Una colonna a 12 pt se basta; altrimenti due colonne. Il carattere
  // si riduce solo se anche due colonne non stanno nel foglio.
  var corpo = 12.0;
  List<List<_Verso>>? colonne;
  var larghezzaColonna = larghezzaPagina;
  while (colonne == null) {
    larghezzaColonna = larghezzaPagina;
    final intera = componi(corpo, larghezzaColonna);
    if (_somma(intera) <= altezza) {
      colonne = [intera];
      break;
    }
    larghezzaColonna = (larghezzaPagina - _spazioColonne) / 2;
    final versi = componi(corpo, larghezzaColonna);
    int? taglio;
    var migliore = double.infinity;
    for (var i = 1; i < versi.length; i++) {
      final sx = _somma(versi.take(i));
      final dx = _somma(versi.skip(i));
      if (sx > altezza || dx > altezza) continue;
      // Meglio cambiare colonna tra una strofa e l'altra.
      final punteggio =
          (sx > dx ? sx : dx) + (versi[i - 1].vuoto ? 0 : 100);
      if (punteggio < migliore) {
        migliore = punteggio;
        taglio = i;
      }
    }
    if (taglio != null) {
      colonne = [versi.sublist(0, taglio), versi.sublist(taglio)];
    } else if (corpo > 5) {
      corpo -= 0.5;
    } else {
      throw StateError('La canzone non sta in un foglio A4');
    }
  }

  pw.Widget testo(String s, double dimensione, {bool bold = false}) => pw.Text(
        s,
        softWrap: false,
        style: pw.TextStyle(
          font: bold ? pw.Font.helveticaBold() : pw.Font.helvetica(),
          fontSize: dimensione,
        ),
      );

  pw.Widget linea(List<_Cella> celle, double corpo, {required bool accordi}) =>
      pw.SizedBox(
        height: corpo * _interlinea,
        child: pw.Row(children: [
          for (final cella in celle)
            pw.SizedBox(
              width: cella.larghezza,
              child: testo(accordi ? cella.accordo : cella.testo, corpo,
                  bold: accordi),
            ),
        ]),
      );

  pw.Widget colonna(List<_Verso> versi) => pw.SizedBox(
        width: larghezzaColonna,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (final v in versi)
              if (v.vuoto)
                pw.SizedBox(height: v.altezza)
              else
                for (final l in v.linee) ...[
                  if (l.any((x) => x.accordo.isNotEmpty))
                    linea(l, v.corpo, accordi: true),
                  if (l.any((x) => x.testo.isNotEmpty))
                    linea(l, v.corpo, accordi: false),
                ],
          ],
        ),
      );

  doc.addPage(pw.Page(
    pageFormat: formato,
    margin: const pw.EdgeInsets.all(_margine),
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          height: altezzaTitolo,
          child: pw.RichText(
            text: pw.TextSpan(
              text: titolo,
              style: pw.TextStyle(
                  font: pw.Font.helveticaBold(), fontSize: 16),
              children: [
                pw.TextSpan(
                    text: autore,
                    style: pw.TextStyle(
                        font: pw.Font.helvetica(), fontSize: 12)),
              ],
            ),
          ),
        ),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            colonna(colonne!.first),
            if (colonne.length > 1) ...[
              pw.SizedBox(width: _spazioColonne),
              colonna(colonne[1]),
            ],
          ],
        ),
      ],
    ),
  ));
  return doc.save();
}
