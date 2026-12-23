/// A calendar file for a booked date (RFC 5545).
library;

import 'dart:convert';
import 'dart:typed_data';

String _stamp(DateTime time) {
  final t = time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}'
      'T${two(t.hour)}${two(t.minute)}${two(t.second)}Z';
}

String _text(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll(RegExp(r'\r\n|\r|\n'), r'\n');

/// Lines are at most 75 octets; longer ones continue after a space, never in
/// the middle of a character.
String _fold(String line) {
  final out = StringBuffer();
  var size = 0;
  for (final rune in line.runes) {
    final char = String.fromCharCode(rune);
    final bytes = utf8.encode(char).length;
    if (size + bytes > 75) {
      out.write('\r\n ');
      size = 1;
    }
    out.write(char);
    size += bytes;
  }
  return out.toString();
}

Uint8List calendarFile({
  required String id,
  required String title,
  required String place,
  required DateTime start,
  required Duration length,
  required DateTime now,
}) {
  final lines = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//Mila//Dates//EN',
    'BEGIN:VEVENT',
    'UID:$id@mila',
    'DTSTAMP:${_stamp(now)}',
    'DTSTART:${_stamp(start)}',
    'DTEND:${_stamp(start.add(length))}',
    'SUMMARY:${_text(title)}',
    'LOCATION:${_text(place)}',
    'END:VEVENT',
    'END:VCALENDAR',
  ];
  return utf8.encode('${lines.map(_fold).join('\r\n')}\r\n');
}
