import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/core/validation/domain_validation.dart';
import 'package:my_look_planner/data/database/app_database.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/mappers/sqflite_model_mapper.dart';
import 'package:my_look_planner/data/repositories/collection_repository.dart';
import 'package:my_look_planner/data/repositories/metadata_repository.dart';
import 'package:my_look_planner/models/collection_object.dart';
import 'package:my_look_planner/models/system_group.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDirectory;
  late AppDatabase appDatabase;
  late MetadataRepository metadataRepository;
  late CollectionRepository repository;

  const objectCounter = DatabaseSchema.nextObjectIdKey;
  const planCounter = DatabaseSchema.nextPlanIdKey;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'mlp_collection_repository_',
    );

    appDatabase = AppDatabase(
      factory: databaseFactoryFfi,
      databasePath: p.join(tempDirectory.path, 'collection_test.db'),
      schemaVersion: DatabaseSchema.version,
      onCreate: DatabaseSchema.create,
    );

    await appDatabase.open();

    metadataRepository = MetadataRepository(appDatabase);

    repository = CollectionRepository(appDatabase, metadataRepository);
  });

  tearDown(() async {
    await appDatabase.close();

    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  // --------------------------------------------------
  // Test helpers
  // --------------------------------------------------

  Future<CollectionObject> createItem({
    SystemGroup group = SystemGroup.clothes,
    String name = 'Test Item',
  }) {
    return repository.createObject(group: group, name: name);
  }

  Future<CollectionObject> createFullItem() {
    return repository.createObject(
      group: SystemGroup.clothes,
      name: 'White T-shirt',
      note: 'Original note',
      imageRef: 'original-image.jpg',
      purchaseValue: 250000000,
      purchaseCurrency: 'VND',
      purchaseDate: '2026-12-31',
    );
  }

  Future<List<Map<String, Object?>>> readRawObjects() {
    return appDatabase.database.query(
      DatabaseSchema.collectionTable,
      orderBy: 'object_id ASC',
    );
  }

  Future<List<int>> readObjectIds() async {
    final rows = await readRawObjects();

    return rows.map((row) => row['object_id'] as int).toList();
  }

  Future<void> expectCounters({
    required String object,
    String plan = '1',
  }) async {
    expect(await metadataRepository.requireValue(objectCounter), object);

    expect(await metadataRepository.requireValue(planCounter), plan);
  }

  void expectSameObject(CollectionObject actual, CollectionObject expected) {
    expect(
      SqfliteModelMapper.collectionToRow(actual),
      SqfliteModelMapper.collectionToRow(expected),
    );
  }

  // Test-only lifecycle fixtures.
  //
  // Production End Object and Disable Group operations
  // will be implemented in B.06.

  Future<void> forceObjectEnded(int objectId) async {
    final updatedCount = await appDatabase.database.update(
      DatabaseSchema.collectionTable,
      {'status': 1},
      where: 'object_id = ?',
      whereArgs: [objectId],
    );

    expect(updatedCount, 1);
  }

  Future<void> forceGroupEnabled(SystemGroup group, bool enabled) async {
    final updatedCount = await appDatabase.database.update(
      DatabaseSchema.configurationTable,
      {'enabled': enabled ? 1 : 0},
      where: 'group_id = ?',
      whereArgs: [group.id],
    );

    expect(updatedCount, 1);
  }

  Future<void> forceObjectCounter(String value) async {
    final updatedCount = await appDatabase.database.update(
      DatabaseSchema.metadataTable,
      {'value': value},
      where: 'key = ?',
      whereArgs: [objectCounter],
    );

    expect(updatedCount, 1);
  }

  // --------------------------------------------------
  // Object retrieval and filtering
  // --------------------------------------------------

  group('Object retrieval and filtering', () {
    test('CRT-01 - Read empty collections', () async {
      for (final group in SystemGroup.values) {
        expect(await repository.getAvailableObjects(group), isEmpty);

        expect(await repository.getEndedObjects(group), isEmpty);
      }

      expect(await readRawObjects(), isEmpty);
      await expectCounters(object: '1');
    });

    test('CRT-02 - Retrieve an existing object by ID', () async {
      final created = await createFullItem();

      final optional = await repository.getObject(created.objectId);

      final requiredObject = await repository.requireObject(created.objectId);

      expect(optional, isNotNull);

      expectSameObject(optional!, created);
      expectSameObject(requiredObject, created);
    });

    test('CRT-03 - Handle missing and invalid object IDs', () async {
      expect(await repository.getObject(999), isNull);

      await expectLater(repository.requireObject(999), throwsStateError);

      for (final id in [0, -1, -999]) {
        await expectLater(repository.getObject(id), throwsArgumentError);

        await expectLater(repository.requireObject(id), throwsArgumentError);
      }

      await expectCounters(object: '1');
    });

    test('CRT-04 - Filter objects by group and status', () async {
      final first = await createItem(name: 'First');

      final second = await createItem(name: 'Second');

      final footwear = await createItem(
        group: SystemGroup.footwear,
        name: 'Shoes',
      );

      final hair = await createItem(group: SystemGroup.hair, name: 'Hairstyle');

      await forceObjectEnded(second.objectId);

      final availableClothes = await repository.getAvailableObjects(
        SystemGroup.clothes,
      );

      final endedClothes = await repository.getEndedObjects(
        SystemGroup.clothes,
      );

      expect(availableClothes.map((item) => item.objectId).toList(), [
        first.objectId,
      ]);

      expect(endedClothes.map((item) => item.objectId).toList(), [
        second.objectId,
      ]);

      expect(
        (await repository.getAvailableObjects(SystemGroup.footwear))
            .single
            .objectId,
        footwear.objectId,
      );

      expect(
        (await repository.getAvailableObjects(SystemGroup.hair))
            .single
            .objectId,
        hair.objectId,
      );

      expect(endedClothes.single.isEnded, isTrue);
    });

    test('CRT-05 - Preserve deterministic ID ordering', () async {
      for (final name in ['Zulu', 'Alpha', 'Charlie', 'Bravo', 'Delta']) {
        await createItem(name: name);
      }

      await forceObjectEnded(2);
      await forceObjectEnded(4);

      final available = await repository.getAvailableObjects(
        SystemGroup.clothes,
      );

      final ended = await repository.getEndedObjects(SystemGroup.clothes);

      expect(available.map((item) => item.objectId).toList(), [1, 3, 5]);

      expect(ended.map((item) => item.objectId).toList(), [2, 4]);

      expect(() => available.clear(), throwsUnsupportedError);

      expect(() => ended.clear(), throwsUnsupportedError);
    });

    test('CRT-06 - Read objects belonging to disabled groups', () async {
      final available = await createItem();
      final ended = await createItem();

      await forceObjectEnded(ended.objectId);

      await forceGroupEnabled(SystemGroup.clothes, false);

      expectSameObject(
        await repository.requireObject(available.objectId),
        available,
      );

      expect((await repository.requireObject(ended.objectId)).isEnded, isTrue);

      expect(
        (await repository.getAvailableObjects(SystemGroup.clothes))
            .single
            .objectId,
        available.objectId,
      );

      expect(
        (await repository.getEndedObjects(SystemGroup.clothes)).single.objectId,
        ended.objectId,
      );
    });
  });

  // --------------------------------------------------
  // Object creation
  // --------------------------------------------------

  group('Object creation', () {
    test('CRT-07 - Create a minimal item with correct defaults', () async {
      final before = DateTime.now().millisecondsSinceEpoch;

      final object = await createItem();

      final after = DateTime.now().millisecondsSinceEpoch;

      expect(object.objectId, 1);
      expect(object.group, SystemGroup.clothes);
      expect(object.name, 'Test Item');
      expect(object.isAvailable, isTrue);

      expect(object.note, isNull);
      expect(object.imageRef, isNull);
      expect(object.purchaseValue, isNull);
      expect(object.purchaseCurrency, isNull);
      expect(object.purchaseDate, isNull);

      expect(object.createdAt, inInclusiveRange(before, after));

      expectSameObject(await repository.requireObject(1), object);

      await expectCounters(object: '2');
    });

    test('CRT-08 - Create an item with all optional fields', () async {
      final object = await createFullItem();

      expect(object.objectId, 1);
      expect(object.name, 'White T-shirt');
      expect(object.note, 'Original note');
      expect(object.imageRef, 'original-image.jpg');
      expect(object.purchaseValue, 250000000);
      expect(object.purchaseCurrency, 'VND');
      expect(object.purchaseDate, '2026-12-31');

      expectSameObject(await repository.requireObject(1), object);

      final row = (await readRawObjects()).single;

      expect(row['purchase_value'], isA<int>());
      expect(row['status'], 0);

      await expectCounters(object: '2');
    });

    test('CRT-09 - Create objects in all ten system groups', () async {
      var expectedId = 1;

      for (final group in SystemGroup.values) {
        final object = await repository.createObject(
          group: group,
          name: 'Object ${group.id}',
        );

        expect(object.objectId, expectedId);
        expect(object.group, group);
        expect(object.isAvailable, isTrue);

        expectSameObject(
          (await repository.getAvailableObjects(group)).single,
          object,
        );

        expectedId++;
      }

      expect(await readObjectIds(), List.generate(10, (index) => index + 1));

      await expectCounters(object: '11');
    });

    test('CRT-10 - Preserve valid Unicode and whitespace exactly', () async {
      const name = '  Áo 👩‍💻 日本語  ';
      const note = '  Ghi chú\nSecond line  ';
      const currency = 'Custom Coin';

      final object = await repository.createObject(
        group: SystemGroup.clothes,
        name: name,
        note: note,
        purchaseValue: 123456,
        purchaseCurrency: currency,
      );

      final stored = await repository.requireObject(object.objectId);

      expect(stored.name, name);
      expect(stored.note, note);
      expect(stored.purchaseCurrency, currency);
      expect(stored.purchaseValue, 123456);

      expectSameObject(stored, object);
    });

    test('CRT-11 - Accept valid optional purchase combinations', () async {
      final combinations = <(int?, String?, String?)>[
        (null, null, null),
        (null, 'VND', null),
        (null, null, '2026-12-31'),
        (null, 'USD', '2026-12-31'),
        (0, 'VND', null),
        (1000, 'USD', null),
        (1000, 'USD', '2026-12-31'),
        (DomainValidation.maxMonetaryValue, 'VND', '2026-12-31'),
      ];

      for (final (value, currency, date) in combinations) {
        final object = await repository.createObject(
          group: SystemGroup.clothes,
          name: 'Purchase combination',
          purchaseValue: value,
          purchaseCurrency: currency,
          purchaseDate: date,
        );

        final stored = await repository.requireObject(object.objectId);

        expect(stored.purchaseValue, value);
        expect(stored.purchaseCurrency, currency);
        expect(stored.purchaseDate, date);
      }

      expect((await readRawObjects()).length, 8);

      await expectCounters(object: '9');
    });
  });

  // --------------------------------------------------
  // Domain validation
  // --------------------------------------------------

  group('Domain validation', () {
    test('CRT-12 - Reject invalid names without consuming IDs', () async {
      final invalidNames = [
        '',
        ' ',
        '\n\t',
        List.filled(41, 'a').join(),
        List.filled(41, '👩‍💻').join(),
      ];

      for (final name in invalidNames) {
        await expectLater(
          repository.createObject(group: SystemGroup.clothes, name: name),
          throwsArgumentError,
        );
      }

      expect(await readRawObjects(), isEmpty);
      await expectCounters(object: '1');
    });

    test('CRT-13 - Enforce grapheme-safe name and note limits', () async {
      final validName = List.filled(40, '👩‍💻').join();
      final validNote = List.filled(320, '🇻🇳').join();

      final object = await repository.createObject(
        group: SystemGroup.clothes,
        name: validName,
        note: validNote,
      );

      expect(object.name, validName);
      expect(object.note, validNote);

      expectSameObject(await repository.requireObject(object.objectId), object);

      await expectLater(
        repository.createObject(
          group: SystemGroup.clothes,
          name: 'Invalid note',
          note: List.filled(321, '🇻🇳').join(),
        ),
        throwsArgumentError,
      );

      expect(await readObjectIds(), [1]);
      await expectCounters(object: '2');
    });

    test('CRT-14 - Reject invalid monetary values', () async {
      for (final value in [-1, DomainValidation.maxMonetaryValue + 1]) {
        await expectLater(
          repository.createObject(
            group: SystemGroup.clothes,
            name: 'Invalid monetary value',
            purchaseValue: value,
            purchaseCurrency: 'VND',
          ),
          throwsArgumentError,
        );
      }

      expect(await readRawObjects(), isEmpty);
      await expectCounters(object: '1');
    });

    test('CRT-15 - Reject invalid currency combinations', () async {
      final combinations = <(int?, String?)>[
        (1000, null),
        (0, null),
        (1000, ''),
        (1000, '   '),
        (null, ''),
        (null, '\t'),
        (1000, List.filled(13, 'a').join()),
        (null, List.filled(13, '🇻🇳').join()),
      ];

      for (final (value, currency) in combinations) {
        await expectLater(
          repository.createObject(
            group: SystemGroup.clothes,
            name: 'Invalid currency',
            purchaseValue: value,
            purchaseCurrency: currency,
          ),
          throwsArgumentError,
        );
      }

      expect(await readRawObjects(), isEmpty);
      await expectCounters(object: '1');
    });

    test('CRT-16 - Reject invalid purchase calendar dates', () async {
      final invalidDates = [
        '',
        '2026-2-01',
        '2026-02-29',
        '2026-04-31',
        '2026-13-01',
        '2026-01-00',
        '0000-01-01',
        '2026-12-31 ',
        '2026-12-31T00:00:00',
      ];

      for (final date in invalidDates) {
        await expectLater(
          repository.createObject(
            group: SystemGroup.clothes,
            name: 'Invalid date',
            purchaseDate: date,
          ),
          throwsArgumentError,
        );
      }

      expect(await readRawObjects(), isEmpty);
      await expectCounters(object: '1');
    });

    test('CRT-17 - Reject purchase information in all style groups', () async {
      final combinations = <(int?, String?, String?)>[
        (1000, 'VND', null),
        (0, 'VND', null),
        (null, 'VND', null),
        (null, null, '2026-12-31'),
        (1000, 'VND', '2026-12-31'),
      ];

      for (final group in SystemGroup.values.where((group) => group.isStyle)) {
        for (final (value, currency, date) in combinations) {
          await expectLater(
            repository.createObject(
              group: group,
              name: 'Invalid style object',
              purchaseValue: value,
              purchaseCurrency: currency,
              purchaseDate: date,
            ),
            throwsArgumentError,
          );
        }
      }

      expect(await readRawObjects(), isEmpty);
      await expectCounters(object: '1');
    });
  });

  // --------------------------------------------------
  // Object update
  // --------------------------------------------------

  group('Object update', () {
    test('CRT-18 - Update all editable item attributes', () async {
      final original = await createFullItem();

      final requested = original.copyWith(
        name: 'Updated T-shirt',
        note: 'Updated note',
        imageRef: 'updated-image.jpg',
        purchaseValue: 350000000,
        purchaseCurrency: 'USD',
        purchaseDate: '2027-01-01',
      );

      final updated = await repository.updateObject(requested);

      expectSameObject(updated, requested);

      expectSameObject(
        await repository.requireObject(original.objectId),
        requested,
      );

      expect(updated.objectId, original.objectId);
      expect(updated.group, original.group);
      expect(updated.createdAt, original.createdAt);
      expect(updated.status, original.status);

      expect((await readRawObjects()).length, 1);

      await expectCounters(object: '2');
    });

    test('CRT-19 - Explicitly clear nullable fields', () async {
      final original = await createFullItem();

      final updated = await repository.updateObject(
        original.copyWith(
          note: null,
          imageRef: null,
          purchaseValue: null,
          purchaseCurrency: null,
          purchaseDate: null,
        ),
      );

      final stored = await repository.requireObject(original.objectId);

      expectSameObject(stored, updated);

      expect(stored.note, isNull);
      expect(stored.imageRef, isNull);
      expect(stored.purchaseValue, isNull);
      expect(stored.purchaseCurrency, isNull);
      expect(stored.purchaseDate, isNull);

      final row = (await readRawObjects()).single;

      for (final key in [
        'note',
        'image_ref',
        'purchase_value',
        'purchase_currency',
        'purchase_date',
      ]) {
        expect(row[key], isNull);
      }

      await expectCounters(object: '2');
    });

    test(
      'CRT-20 - Preserve omitted fields and accept repeated updates',
      () async {
        final original = await createFullItem();

        final requested = original.copyWith(name: 'New name');

        for (var i = 0; i < 3; i++) {
          final updated = await repository.updateObject(requested);

          expectSameObject(updated, requested);
        }

        final stored = await repository.requireObject(original.objectId);

        expect(stored.name, 'New name');
        expect(stored.note, original.note);
        expect(stored.imageRef, original.imageRef);
        expect(stored.purchaseValue, original.purchaseValue);
        expect(stored.purchaseCurrency, original.purchaseCurrency);
        expect(stored.purchaseDate, original.purchaseDate);

        expect((await readRawObjects()).length, 1);

        await expectCounters(object: '2');
      },
    );

    test(
      'CRT-21 - Validate item updates without mutating stored data',
      () async {
        final original = await createFullItem();

        final invalidUpdates = [
          original.copyWith(name: ''),
          original.copyWith(name: List.filled(41, '👩‍💻').join()),
          original.copyWith(note: List.filled(321, 'a').join()),
          original.copyWith(purchaseValue: -1),
          original.copyWith(
            purchaseValue: DomainValidation.maxMonetaryValue + 1,
          ),
          original.copyWith(purchaseCurrency: null),
          original.copyWith(purchaseCurrency: ' '),
          original.copyWith(purchaseCurrency: List.filled(13, 'a').join()),
          original.copyWith(purchaseDate: '2026-02-29'),
        ];

        final before = await readRawObjects();

        for (final invalid in invalidUpdates) {
          await expectLater(
            repository.updateObject(invalid),
            throwsArgumentError,
          );

          expect(await readRawObjects(), before);
        }

        await expectCounters(object: '2');
      },
    );

    test(
      'CRT-22 - Update style objects without purchase information',
      () async {
        final original = await repository.createObject(
          group: SystemGroup.hair,
          name: 'Original hairstyle',
        );

        final updated = await repository.updateObject(
          original.copyWith(
            name: 'Updated hairstyle',
            note: 'New style note',
            imageRef: 'hairstyle.jpg',
          ),
        );

        expect(updated.name, 'Updated hairstyle');
        expect(updated.note, 'New style note');
        expect(updated.imageRef, 'hairstyle.jpg');

        final before = await readRawObjects();

        for (final invalid in [
          updated.copyWith(purchaseValue: 1000, purchaseCurrency: 'VND'),
          updated.copyWith(purchaseCurrency: 'VND'),
          updated.copyWith(purchaseDate: '2026-12-31'),
        ]) {
          await expectLater(
            repository.updateObject(invalid),
            throwsArgumentError,
          );

          expect(await readRawObjects(), before);
        }

        expectSameObject(
          await repository.requireObject(original.objectId),
          updated,
        );

        await expectCounters(object: '2');
      },
    );
  });

  // --------------------------------------------------
  // Protected attributes and availability
  // --------------------------------------------------

  group('Protected attributes and availability', () {
    test('CRT-23 - Reject invalid or nonexistent update identities', () async {
      for (final id in [0, -1]) {
        await expectLater(
          repository.updateObject(
            CollectionObject(
              objectId: id,
              group: SystemGroup.clothes,
              name: 'Invalid identity',
              createdAt: 1798588800000,
            ),
          ),
          throwsArgumentError,
        );
      }

      await expectLater(
        repository.updateObject(
          const CollectionObject(
            objectId: 999,
            group: SystemGroup.clothes,
            name: 'Missing object',
            createdAt: 1798588800000,
          ),
        ),
        throwsStateError,
      );

      expect(await readRawObjects(), isEmpty);

      await expectCounters(object: '1');
    });

    test(
      'CRT-24 - Reject protected group, timestamp and status changes',
      () async {
        final original = await createItem();

        final invalidUpdates = [
          original.copyWith(group: SystemGroup.footwear),
          original.copyWith(group: SystemGroup.hair),
          original.copyWith(status: CollectionObjectStatus.ended),
          CollectionObject(
            objectId: original.objectId,
            group: original.group,
            name: original.name,
            createdAt: original.createdAt + 1,
          ),
        ];

        final before = await readRawObjects();

        for (final invalid in invalidUpdates) {
          await expectLater(
            repository.updateObject(invalid),
            throwsArgumentError,
          );

          expect(await readRawObjects(), before);
        }

        await expectCounters(object: '2');
      },
    );

    test('CRT-25 - Reject updates to ended objects', () async {
      final original = await createItem();

      await forceObjectEnded(original.objectId);

      final ended = await repository.requireObject(original.objectId);

      final before = await readRawObjects();

      await expectLater(
        repository.updateObject(ended.copyWith(name: 'Updated ended object')),
        throwsStateError,
      );

      // A stale available model cannot reactivate the object.

      await expectLater(repository.updateObject(original), throwsArgumentError);

      expect(await readRawObjects(), before);

      await expectCounters(object: '2');
    });

    test('CRT-26 - Reject create and update in disabled groups', () async {
      final original = await createItem();

      await forceGroupEnabled(SystemGroup.clothes, false);

      final before = await readRawObjects();

      await expectLater(
        createItem(name: 'Rejected creation'),
        throwsStateError,
      );

      await expectLater(
        repository.updateObject(original.copyWith(name: 'Rejected update')),
        throwsStateError,
      );

      expect(await readRawObjects(), before);

      await expectCounters(object: '2');

      // Other enabled groups remain writable.

      final other = await createItem(group: SystemGroup.footwear);

      expect(other.objectId, 2);

      // Re-enable the original group using a test fixture.

      await forceGroupEnabled(SystemGroup.clothes, true);

      final updated = await repository.updateObject(
        original.copyWith(name: 'Accepted update'),
      );

      expect(updated.name, 'Accepted update');

      await expectCounters(object: '3');
    });

    test('CRT-27 - Reject creation with missing group configuration', () async {
      await appDatabase.database.delete(
        DatabaseSchema.configurationTable,
        where: 'group_id = ?',
        whereArgs: [SystemGroup.clothes.id],
      );

      await expectLater(createItem(), throwsStateError);

      expect(await readRawObjects(), isEmpty);

      await expectCounters(object: '1');
    });
  });

  // --------------------------------------------------
  // Atomic integrity
  // --------------------------------------------------

  group('Atomic integrity', () {
    test(
      'CRT-28 - Roll back counter after actual SQLite insert failure',
      () async {
        final db = appDatabase.database;

        // Test-only failure injection.
        //
        // The trigger rejects insertion after the repository
        // has allocated an ID inside its transaction.

        await db.execute('''
        CREATE TRIGGER test_reject_object_insert
        BEFORE INSERT ON ${DatabaseSchema.collectionTable}
        BEGIN
          SELECT RAISE(ABORT, 'Simulated insertion failure');
        END
      ''');

        try {
          await expectLater(createItem(), throwsA(isA<DatabaseException>()));

          expect(await readRawObjects(), isEmpty);

          await expectCounters(object: '1');
        } finally {
          await db.execute('DROP TRIGGER test_reject_object_insert');
        }

        final created = await createItem();

        expect(created.objectId, 1);
        expect(await readObjectIds(), [1]);

        await expectCounters(object: '2');
      },
    );

    test(
      'CRT-29 - Reject corrupted counters without repair or overwrite',
      () async {
        final original = await createItem();

        final before = await readRawObjects();

        for (final invalid in [
          '0',
          '-1',
          '001',
          'abc',
          '9223372036854775808',
          MetadataRepository.maxEntityId.toString(),
        ]) {
          await forceObjectCounter(invalid);

          await expectLater(createItem(), throwsStateError);

          expect(await readRawObjects(), before);

          await expectCounters(object: invalid);
        }

        // A valid-format counter pointing to an existing ID
        // must not overwrite that existing entity.

        await forceObjectCounter(original.objectId.toString());

        await expectLater(
          createItem(name: 'Conflicting object'),
          throwsA(isA<DatabaseException>()),
        );

        expect(await readRawObjects(), before);

        await expectCounters(object: '1');

        expectSameObject(
          await repository.requireObject(original.objectId),
          original,
        );
      },
    );
  });

  // --------------------------------------------------
  // Persistence, concurrency and isolation
  // --------------------------------------------------

  group('Persistence, concurrency and isolation', () {
    test('CRT-30 - Preserve objects and monotonic IDs after reopen', () async {
      final first = await createFullItem();
      final second = await createItem();

      // Test-only deletion to verify identity non-reuse.
      // Production lifecycle deletion belongs to B.06.

      await appDatabase.database.delete(
        DatabaseSchema.collectionTable,
        where: 'object_id = ?',
        whereArgs: [second.objectId],
      );

      await appDatabase.close();
      await appDatabase.open();

      metadataRepository = MetadataRepository(appDatabase);

      repository = CollectionRepository(appDatabase, metadataRepository);

      expectSameObject(await repository.requireObject(first.objectId), first);

      expect(await repository.getObject(second.objectId), isNull);

      final third = await createItem();

      expect(third.objectId, 3);

      expect(await readObjectIds(), [1, 3]);

      await expectCounters(object: '4');
    });

    test('CRT-31 - Allocate unique IDs across concurrent creations', () async {
      const operationCount = 30;

      final requests = List.generate(
        operationCount,
        (index) => repository.createObject(
          group: SystemGroup.values[index % SystemGroup.values.length],
          name: 'Concurrent Object $index',
        ),
      );

      final objects = await Future.wait(requests);

      final ids = objects.map((object) => object.objectId).toList();

      final expectedIds = List.generate(operationCount, (index) => index + 1);

      expect(ids.toSet().length, operationCount);

      expect(ids.toList()..sort(), expectedIds);

      expect(await readObjectIds(), expectedIds);

      for (final object in objects) {
        expectSameObject(
          await repository.requireObject(object.objectId),
          object,
        );
      }

      await expectCounters(object: '31');
    });

    test(
      'CRT-32 - Preserve existing plan references during object update',
      () async {
        final object = await createFullItem();

        final db = appDatabase.database;

        // Test-only planning fixture using the real schema
        // and persistent Plan ID allocator.

        final planId = await db.transaction((txn) async {
          final id = await metadataRepository.allocatePlanId(txn);

          await txn.insert(DatabaseSchema.planTable, {
            'plan_id': id,
            'plan_date': '2026-12-31',
            'name': 'Existing Plan',
            'rating': 5,
            'created_at': object.createdAt,
          });

          await txn.insert(DatabaseSchema.selectionTable, {
            'plan_id': id,
            'object_id': object.objectId,
          });

          return id;
        });

        final beforePlans = await db.query(
          DatabaseSchema.planTable,
          orderBy: 'plan_id ASC',
        );

        final beforeSelections = await db.query(
          DatabaseSchema.selectionTable,
          orderBy: 'plan_id ASC, object_id ASC',
        );

        final beforeConfigurations = await db.query(
          DatabaseSchema.configurationTable,
          orderBy: 'group_id ASC',
        );

        final beforeMetadata = await db.query(
          DatabaseSchema.metadataTable,
          orderBy: 'key ASC',
        );

        final updated = await repository.updateObject(
          object.copyWith(name: 'Renamed item', purchaseValue: 500000000),
        );

        expect(updated.name, 'Renamed item');
        expect(updated.purchaseValue, 500000000);

        expectSameObject(
          await repository.requireObject(object.objectId),
          updated,
        );

        expect(
          await db.query(DatabaseSchema.planTable, orderBy: 'plan_id ASC'),
          beforePlans,
        );

        expect(
          await db.query(
            DatabaseSchema.selectionTable,
            orderBy: 'plan_id ASC, object_id ASC',
          ),
          beforeSelections,
        );

        expect(
          await db.query(
            DatabaseSchema.configurationTable,
            orderBy: 'group_id ASC',
          ),
          beforeConfigurations,
        );

        expect(
          await db.query(DatabaseSchema.metadataTable, orderBy: 'key ASC'),
          beforeMetadata,
        );

        expect(beforeSelections.single['plan_id'], planId);

        expect(beforeSelections.single['object_id'], object.objectId);

        await expectCounters(object: '2', plan: '2');
      },
    );
  });
}
