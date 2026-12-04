import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/storage.dart';

Transfer transfer(
  String id, {
  String? batch,
  TransferStatus status = TransferStatus.waiting,
  int received = 0,
  int total = 100,
}) {
  final item = Transfer(
    id,
    TransferKind.upload,
    Uri.parse('https://example.org/dav/$id'),
    id,
    '/tmp/$id',
    batch: batch,
  );
  item.status = status;
  item.received = received;
  item.total = total;
  return item;
}

void main() {
  test('groups archive uploads with aggregate progress and status', () {
    final batches = groupTransfers([
      transfer('a', batch: 'photos.zip', received: 25),
      transfer('b', batch: 'photos.zip', received: 75),
      transfer('c', received: 10),
    ]);
    expect(batches, hasLength(2));
    final archive = batches.first;
    expect(archive.name, 'photos.zip');
    expect(archive.progress, .5);
    expect(archive.status, TransferStatus.waiting);
    expect(archive.single, isNull);
    expect(batches.last.single, isNotNull);
  });

  test('completes an archive batch and preserves it in storage', () {
    final first = transfer(
      'a',
      batch: 'photos.zip',
      status: TransferStatus.done,
      received: 100,
    );
    final second = transfer(
      'b',
      batch: 'photos.zip',
      status: TransferStatus.done,
      received: 100,
    );
    final batch = TransferBatch([first, second]);
    expect(batch.status, TransferStatus.done);
    expect(batch.progress, 1);
    expect(batch.finished, isTrue);
    expect(Transfer.fromJson(first.toJson()).batch, 'photos.zip');
  });
}
