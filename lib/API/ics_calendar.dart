import 'dart:async';
import 'dart:convert';
import 'package:nhnk/API/api_coms.dart';
import '../local_file_actions.dart';

class ICSCalendar{
  static Future<void>? _loading;

  /// Reads the imported file into the shared list; [ready] completes with it.
  static Future<void> initialize() => _loading = _load();

  /// The timetable must not be built from a file that is still being read.
  static Future<void> ready() => _loading ?? initialize();

  static Future<void> _load() async{
    ICSStreamConverter.calendarEntries.clear();
    final done = Completer<void>();
    final converter = ICSStreamConverter();
    try{
      final opened = await IcsImportHelper.streamIcsFileContent((stream){
        stream.transform(utf8.decoder).transform(const LineSplitter()).listen(
            converter.takeLine, onError: (_){}, onDone: done.complete, cancelOnError: false);
      });
      if(opened) await done.future;
    } catch(_){
      // Unreadable: the list stays empty and the caller keeps what it had saved.
    }
  }

  static bool get isEmpty => ICSStreamConverter.calendarEntries.isEmpty;

  static int _cachedFirstMs = 0;
  /// Reads the file into a list of its own: the shared one may be on screen, or
  /// still loading.
  static Future<int> getFirstEventStartMs()async{
    if(_cachedFirstMs != 0){
      return _cachedFirstMs;
    }
    final entries = <CalendarEntry>[];
    final done = Completer<void>();
    final converter = ICSStreamConverter(into: entries);
    final opened = await IcsImportHelper.streamIcsFileContent((stream){
      stream.transform(utf8.decoder).transform(const LineSplitter()).listen(
          converter.takeLine, onError: (_){}, onDone: done.complete, cancelOnError: false);
    });
    if(opened){
      await done.future;
    }
    for(final entry in entries){
      if(_cachedFirstMs == 0 || entry.startEpoch < _cachedFirstMs){
        _cachedFirstMs = entry.startEpoch;
      }
    }
    return _cachedFirstMs;
  }

  static List<CalendarEntry> getCalendarInterval(int startMs, int endMs){
    List<CalendarEntry> list = [];
    for(var item in ICSStreamConverter.calendarEntries){
      if(item.startEpoch < startMs || item.endEpoch > endMs){
        continue;
      }
      list.add(item);
    }
    list.sort((a, b) => a.startEpoch.compareTo(b.startEpoch));
    return list;
  }
}

class ICSStreamConverter{
  static List<CalendarEntry> calendarEntries = [];

  ICSStreamConverter({List<CalendarEntry>? into}) : _into = into ?? calendarEntries;

  final List<CalendarEntry> _into;
  List<String> _buffer = ['', '', '', ''];
  bool _isReading = false;

  static const String startKeyword = 'BEGIN:VEVENT';
  static const String startTimeKeyword = r'DTSTART(?:;[^:]*)?:(.*)';
  static const String endTimeKeyword = r'DTEND(?:;[^:]*)?:(.*)';
  static const String locationKeyword = r'LOCATION:(.*)';
  static const String summaryKeyword = r'SUMMARY:(.*)';
  static const List<String> rexpressions = [startTimeKeyword, endTimeKeyword, locationKeyword, summaryKeyword];
  static const String endKeyword = 'END:VEVENT';

  void takeLine(String line){
    if(line.contains(startKeyword)){
      _isReading = true;
      return;
    }
    else if(line.contains(endKeyword)){
      _isReading = false;
      final start = DateTime.tryParse(_buffer[0].trim());
      final finish = DateTime.tryParse(_buffer[1].trim());
      // One unreadable event must not stop the rest of the file from loading.
      if(start != null && finish != null){
        _into.add(CalendarEntry(start.millisecondsSinceEpoch.toString(), finish.millisecondsSinceEpoch.toString(), _buffer[2], RegExp(r'^[^\(]+').firstMatch(_buffer[3])?.group(0) ?? 'ERROR', false));
      }
      _buffer.clear();
      _buffer.addAll(['', '', '', '']);
      return;
    }
    else if(!_isReading){
      return;
    }

    for(int i = 0; i < 4; i++){
      final rexpression = rexpressions[i];
      if(RegExp(rexpression).hasMatch(line)){
        final value = RegExp(rexpression).firstMatch(line)?.group(1);
        _buffer[i] = value ?? '0';
        return;
      }
    }
  }
}