import 'package:isar_community/isar.dart';

part 'playback_stat_entry.g.dart';

@collection
class PlaybackStatEntry {
  Id id = Isar.autoIncrement;

  @Index(unique: true)
  late String songKey;
  late String title;
  late String artist;
  int plays = 0;
  int shuffled = 0;
  int selected = 0;
  int completed = 0;
  int skipped = 0;
  int listenedMs = 0;
}
