// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'playback_stat_entry.dart';

// **************************************************************************
// IsarCollectionGenerator
// **************************************************************************

// coverage:ignore-file
// ignore_for_file: duplicate_ignore, non_constant_identifier_names, constant_identifier_names, invalid_use_of_protected_member, unnecessary_cast, prefer_const_constructors, lines_longer_than_80_chars, require_trailing_commas, inference_failure_on_function_invocation, unnecessary_parenthesis, unnecessary_raw_strings, unnecessary_null_checks, join_return_with_assignment, prefer_final_locals, avoid_js_rounded_ints, avoid_positional_boolean_parameters, always_specify_types, experimental_member_use

extension GetPlaybackStatEntryCollection on Isar {
  IsarCollection<PlaybackStatEntry> get playbackStatEntrys => this.collection();
}

const PlaybackStatEntrySchema = CollectionSchema(
  name: r'PlaybackStatEntry',
  id: -379961357815347576,
  properties: {
    r'artist': PropertySchema(
      id: 0,
      name: r'artist',
      type: IsarType.string,
    ),
    r'completed': PropertySchema(
      id: 1,
      name: r'completed',
      type: IsarType.long,
    ),
    r'listenedMs': PropertySchema(
      id: 2,
      name: r'listenedMs',
      type: IsarType.long,
    ),
    r'plays': PropertySchema(
      id: 3,
      name: r'plays',
      type: IsarType.long,
    ),
    r'selected': PropertySchema(
      id: 4,
      name: r'selected',
      type: IsarType.long,
    ),
    r'shuffled': PropertySchema(
      id: 5,
      name: r'shuffled',
      type: IsarType.long,
    ),
    r'skipped': PropertySchema(
      id: 6,
      name: r'skipped',
      type: IsarType.long,
    ),
    r'songKey': PropertySchema(
      id: 7,
      name: r'songKey',
      type: IsarType.string,
    ),
    r'title': PropertySchema(
      id: 8,
      name: r'title',
      type: IsarType.string,
    )
  },
  estimateSize: _playbackStatEntryEstimateSize,
  serialize: _playbackStatEntrySerialize,
  deserialize: _playbackStatEntryDeserialize,
  deserializeProp: _playbackStatEntryDeserializeProp,
  idName: r'id',
  indexes: {
    r'songKey': IndexSchema(
      id: -7022907475203083158,
      name: r'songKey',
      unique: true,
      replace: false,
      properties: [
        IndexPropertySchema(
          name: r'songKey',
          type: IndexType.hash,
          caseSensitive: true,
        )
      ],
    )
  },
  links: {},
  embeddedSchemas: {},
  getId: _playbackStatEntryGetId,
  getLinks: _playbackStatEntryGetLinks,
  attach: _playbackStatEntryAttach,
  version: '3.4.1',
);

int _playbackStatEntryEstimateSize(
  PlaybackStatEntry object,
  List<int> offsets,
  Map<Type, List<int>> allOffsets,
) {
  var bytesCount = offsets.last;
  bytesCount += 3 + object.artist.length * 3;
  bytesCount += 3 + object.songKey.length * 3;
  bytesCount += 3 + object.title.length * 3;
  return bytesCount;
}

void _playbackStatEntrySerialize(
  PlaybackStatEntry object,
  IsarWriter writer,
  List<int> offsets,
  Map<Type, List<int>> allOffsets,
) {
  writer.writeString(offsets[0], object.artist);
  writer.writeLong(offsets[1], object.completed);
  writer.writeLong(offsets[2], object.listenedMs);
  writer.writeLong(offsets[3], object.plays);
  writer.writeLong(offsets[4], object.selected);
  writer.writeLong(offsets[5], object.shuffled);
  writer.writeLong(offsets[6], object.skipped);
  writer.writeString(offsets[7], object.songKey);
  writer.writeString(offsets[8], object.title);
}

PlaybackStatEntry _playbackStatEntryDeserialize(
  Id id,
  IsarReader reader,
  List<int> offsets,
  Map<Type, List<int>> allOffsets,
) {
  final object = PlaybackStatEntry();
  object.artist = reader.readString(offsets[0]);
  object.completed = reader.readLong(offsets[1]);
  object.id = id;
  object.listenedMs = reader.readLong(offsets[2]);
  object.plays = reader.readLong(offsets[3]);
  object.selected = reader.readLong(offsets[4]);
  object.shuffled = reader.readLong(offsets[5]);
  object.skipped = reader.readLong(offsets[6]);
  object.songKey = reader.readString(offsets[7]);
  object.title = reader.readString(offsets[8]);
  return object;
}

P _playbackStatEntryDeserializeProp<P>(
  IsarReader reader,
  int propertyId,
  int offset,
  Map<Type, List<int>> allOffsets,
) {
  switch (propertyId) {
    case 0:
      return (reader.readString(offset)) as P;
    case 1:
      return (reader.readLong(offset)) as P;
    case 2:
      return (reader.readLong(offset)) as P;
    case 3:
      return (reader.readLong(offset)) as P;
    case 4:
      return (reader.readLong(offset)) as P;
    case 5:
      return (reader.readLong(offset)) as P;
    case 6:
      return (reader.readLong(offset)) as P;
    case 7:
      return (reader.readString(offset)) as P;
    case 8:
      return (reader.readString(offset)) as P;
    default:
      throw IsarError('Unknown property with id $propertyId');
  }
}

Id _playbackStatEntryGetId(PlaybackStatEntry object) {
  return object.id;
}

List<IsarLinkBase<dynamic>> _playbackStatEntryGetLinks(
    PlaybackStatEntry object) {
  return [];
}

void _playbackStatEntryAttach(
    IsarCollection<dynamic> col, Id id, PlaybackStatEntry object) {
  object.id = id;
}

extension PlaybackStatEntryByIndex on IsarCollection<PlaybackStatEntry> {
  Future<PlaybackStatEntry?> getBySongKey(String songKey) {
    return getByIndex(r'songKey', [songKey]);
  }

  PlaybackStatEntry? getBySongKeySync(String songKey) {
    return getByIndexSync(r'songKey', [songKey]);
  }

  Future<bool> deleteBySongKey(String songKey) {
    return deleteByIndex(r'songKey', [songKey]);
  }

  bool deleteBySongKeySync(String songKey) {
    return deleteByIndexSync(r'songKey', [songKey]);
  }

  Future<List<PlaybackStatEntry?>> getAllBySongKey(List<String> songKeyValues) {
    final values = songKeyValues.map((e) => [e]).toList();
    return getAllByIndex(r'songKey', values);
  }

  List<PlaybackStatEntry?> getAllBySongKeySync(List<String> songKeyValues) {
    final values = songKeyValues.map((e) => [e]).toList();
    return getAllByIndexSync(r'songKey', values);
  }

  Future<int> deleteAllBySongKey(List<String> songKeyValues) {
    final values = songKeyValues.map((e) => [e]).toList();
    return deleteAllByIndex(r'songKey', values);
  }

  int deleteAllBySongKeySync(List<String> songKeyValues) {
    final values = songKeyValues.map((e) => [e]).toList();
    return deleteAllByIndexSync(r'songKey', values);
  }

  Future<Id> putBySongKey(PlaybackStatEntry object) {
    return putByIndex(r'songKey', object);
  }

  Id putBySongKeySync(PlaybackStatEntry object, {bool saveLinks = true}) {
    return putByIndexSync(r'songKey', object, saveLinks: saveLinks);
  }

  Future<List<Id>> putAllBySongKey(List<PlaybackStatEntry> objects) {
    return putAllByIndex(r'songKey', objects);
  }

  List<Id> putAllBySongKeySync(List<PlaybackStatEntry> objects,
      {bool saveLinks = true}) {
    return putAllByIndexSync(r'songKey', objects, saveLinks: saveLinks);
  }
}

extension PlaybackStatEntryQueryWhereSort
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QWhere> {
  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhere> anyId() {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(const IdWhereClause.any());
    });
  }
}

extension PlaybackStatEntryQueryWhere
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QWhereClause> {
  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      idEqualTo(Id id) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(IdWhereClause.between(
        lower: id,
        upper: id,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      idNotEqualTo(Id id) {
    return QueryBuilder.apply(this, (query) {
      if (query.whereSort == Sort.asc) {
        return query
            .addWhereClause(
              IdWhereClause.lessThan(upper: id, includeUpper: false),
            )
            .addWhereClause(
              IdWhereClause.greaterThan(lower: id, includeLower: false),
            );
      } else {
        return query
            .addWhereClause(
              IdWhereClause.greaterThan(lower: id, includeLower: false),
            )
            .addWhereClause(
              IdWhereClause.lessThan(upper: id, includeUpper: false),
            );
      }
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      idGreaterThan(Id id, {bool include = false}) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IdWhereClause.greaterThan(lower: id, includeLower: include),
      );
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      idLessThan(Id id, {bool include = false}) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IdWhereClause.lessThan(upper: id, includeUpper: include),
      );
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      idBetween(
    Id lowerId,
    Id upperId, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(IdWhereClause.between(
        lower: lowerId,
        includeLower: includeLower,
        upper: upperId,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      songKeyEqualTo(String songKey) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(IndexWhereClause.equalTo(
        indexName: r'songKey',
        value: [songKey],
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterWhereClause>
      songKeyNotEqualTo(String songKey) {
    return QueryBuilder.apply(this, (query) {
      if (query.whereSort == Sort.asc) {
        return query
            .addWhereClause(IndexWhereClause.between(
              indexName: r'songKey',
              lower: [],
              upper: [songKey],
              includeUpper: false,
            ))
            .addWhereClause(IndexWhereClause.between(
              indexName: r'songKey',
              lower: [songKey],
              includeLower: false,
              upper: [],
            ));
      } else {
        return query
            .addWhereClause(IndexWhereClause.between(
              indexName: r'songKey',
              lower: [songKey],
              includeLower: false,
              upper: [],
            ))
            .addWhereClause(IndexWhereClause.between(
              indexName: r'songKey',
              lower: [],
              upper: [songKey],
              includeUpper: false,
            ));
      }
    });
  }
}

extension PlaybackStatEntryQueryFilter
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QFilterCondition> {
  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistEqualTo(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'artist',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistGreaterThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'artist',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistLessThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'artist',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistBetween(
    String lower,
    String upper, {
    bool includeLower = true,
    bool includeUpper = true,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'artist',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistStartsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.startsWith(
        property: r'artist',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistEndsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.endsWith(
        property: r'artist',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistContains(String value, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.contains(
        property: r'artist',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistMatches(String pattern, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.matches(
        property: r'artist',
        wildcard: pattern,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistIsEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'artist',
        value: '',
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      artistIsNotEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        property: r'artist',
        value: '',
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      completedEqualTo(int value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'completed',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      completedGreaterThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'completed',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      completedLessThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'completed',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      completedBetween(
    int lower,
    int upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'completed',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      idEqualTo(Id value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'id',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      idGreaterThan(
    Id value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'id',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      idLessThan(
    Id value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'id',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      idBetween(
    Id lower,
    Id upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'id',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      listenedMsEqualTo(int value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'listenedMs',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      listenedMsGreaterThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'listenedMs',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      listenedMsLessThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'listenedMs',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      listenedMsBetween(
    int lower,
    int upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'listenedMs',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      playsEqualTo(int value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'plays',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      playsGreaterThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'plays',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      playsLessThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'plays',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      playsBetween(
    int lower,
    int upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'plays',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      selectedEqualTo(int value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'selected',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      selectedGreaterThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'selected',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      selectedLessThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'selected',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      selectedBetween(
    int lower,
    int upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'selected',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      shuffledEqualTo(int value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'shuffled',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      shuffledGreaterThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'shuffled',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      shuffledLessThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'shuffled',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      shuffledBetween(
    int lower,
    int upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'shuffled',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      skippedEqualTo(int value) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'skipped',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      skippedGreaterThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'skipped',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      skippedLessThan(
    int value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'skipped',
        value: value,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      skippedBetween(
    int lower,
    int upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'skipped',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyEqualTo(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'songKey',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyGreaterThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'songKey',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyLessThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'songKey',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyBetween(
    String lower,
    String upper, {
    bool includeLower = true,
    bool includeUpper = true,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'songKey',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyStartsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.startsWith(
        property: r'songKey',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyEndsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.endsWith(
        property: r'songKey',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyContains(String value, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.contains(
        property: r'songKey',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyMatches(String pattern, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.matches(
        property: r'songKey',
        wildcard: pattern,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyIsEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'songKey',
        value: '',
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      songKeyIsNotEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        property: r'songKey',
        value: '',
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleEqualTo(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'title',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleGreaterThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        include: include,
        property: r'title',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleLessThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.lessThan(
        include: include,
        property: r'title',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleBetween(
    String lower,
    String upper, {
    bool includeLower = true,
    bool includeUpper = true,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.between(
        property: r'title',
        lower: lower,
        includeLower: includeLower,
        upper: upper,
        includeUpper: includeUpper,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleStartsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.startsWith(
        property: r'title',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleEndsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.endsWith(
        property: r'title',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleContains(String value, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.contains(
        property: r'title',
        value: value,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleMatches(String pattern, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.matches(
        property: r'title',
        wildcard: pattern,
        caseSensitive: caseSensitive,
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleIsEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.equalTo(
        property: r'title',
        value: '',
      ));
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterFilterCondition>
      titleIsNotEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(FilterCondition.greaterThan(
        property: r'title',
        value: '',
      ));
    });
  }
}

extension PlaybackStatEntryQueryObject
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QFilterCondition> {}

extension PlaybackStatEntryQueryLinks
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QFilterCondition> {}

extension PlaybackStatEntryQuerySortBy
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QSortBy> {
  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByArtist() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'artist', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByArtistDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'artist', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByCompleted() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'completed', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByCompletedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'completed', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByListenedMs() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'listenedMs', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByListenedMsDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'listenedMs', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByPlays() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'plays', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByPlaysDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'plays', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortBySelected() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'selected', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortBySelectedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'selected', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByShuffled() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'shuffled', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByShuffledDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'shuffled', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortBySkipped() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'skipped', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortBySkippedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'skipped', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortBySongKey() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'songKey', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortBySongKeyDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'songKey', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByTitle() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'title', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      sortByTitleDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'title', Sort.desc);
    });
  }
}

extension PlaybackStatEntryQuerySortThenBy
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QSortThenBy> {
  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByArtist() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'artist', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByArtistDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'artist', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByCompleted() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'completed', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByCompletedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'completed', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy> thenById() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'id', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByIdDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'id', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByListenedMs() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'listenedMs', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByListenedMsDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'listenedMs', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByPlays() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'plays', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByPlaysDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'plays', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenBySelected() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'selected', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenBySelectedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'selected', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByShuffled() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'shuffled', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByShuffledDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'shuffled', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenBySkipped() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'skipped', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenBySkippedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'skipped', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenBySongKey() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'songKey', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenBySongKeyDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'songKey', Sort.desc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByTitle() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'title', Sort.asc);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QAfterSortBy>
      thenByTitleDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'title', Sort.desc);
    });
  }
}

extension PlaybackStatEntryQueryWhereDistinct
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct> {
  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctByArtist({bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'artist', caseSensitive: caseSensitive);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctByCompleted() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'completed');
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctByListenedMs() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'listenedMs');
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctByPlays() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'plays');
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctBySelected() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'selected');
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctByShuffled() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'shuffled');
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctBySkipped() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'skipped');
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct>
      distinctBySongKey({bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'songKey', caseSensitive: caseSensitive);
    });
  }

  QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QDistinct> distinctByTitle(
      {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'title', caseSensitive: caseSensitive);
    });
  }
}

extension PlaybackStatEntryQueryProperty
    on QueryBuilder<PlaybackStatEntry, PlaybackStatEntry, QQueryProperty> {
  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> idProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'id');
    });
  }

  QueryBuilder<PlaybackStatEntry, String, QQueryOperations> artistProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'artist');
    });
  }

  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> completedProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'completed');
    });
  }

  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> listenedMsProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'listenedMs');
    });
  }

  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> playsProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'plays');
    });
  }

  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> selectedProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'selected');
    });
  }

  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> shuffledProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'shuffled');
    });
  }

  QueryBuilder<PlaybackStatEntry, int, QQueryOperations> skippedProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'skipped');
    });
  }

  QueryBuilder<PlaybackStatEntry, String, QQueryOperations> songKeyProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'songKey');
    });
  }

  QueryBuilder<PlaybackStatEntry, String, QQueryOperations> titleProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'title');
    });
  }
}
