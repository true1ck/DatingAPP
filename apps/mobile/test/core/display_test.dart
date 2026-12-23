import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/core/photo_urls.dart';

import '../support/platform.dart';

void main() {
  test('times are read in India, across midnight', () {
    // 7 PM UTC on the 23rd is half past midnight on the 24th.
    final instant = DateTime.utc(2026, 12, 23, 19);
    expect(formatDay(instant), 'Thu, 24 Dec');
    expect(formatTime(instant), '12:30 AM');
    expect(istToUtc(2026, 12, 24, 0, 30), instant);
    expect(formatPlainDate('2027-01-22'), '22 January');
  });

  test('money is shown in rupees', () {
    expect(formatPaise(39900), '₹399');
    expect(formatPaise(39950), '₹399.50');
    expect(formatPaise(12500000), '₹1,25,000');
  });

  test('versions compare by number', () {
    expect(isOlder('1.2.0', '1.10.0'), isTrue);
    expect(isOlder('1.10.0', '1.2.0'), isFalse);
    expect(isOlder('1.0.0+7', '1.0.0'), isFalse);
    expect(isOlder('1.0', '1.0.1'), isTrue);
    expect(isOlder('1.0.0', null), isFalse);
  });

  test('pictures asked for together are signed once, until they age', () async {
    final signer = FakePhotoSigner();
    var now = DateTime.utc(2026, 12, 23);
    final urls = PhotoUrls(signer, () => now);

    final links = await Future.wait([urls.large('u1/a'), urls.large('u2/b')]);
    expect(links, ['https://files.test/u1/a', 'https://files.test/u2/b']);
    await urls.large('u1/a');
    expect(signer.batches, [
      ['u1/a', 'u2/b'],
    ]);

    now = now.add(const Duration(minutes: 56));
    await urls.large('u1/a');
    expect(signer.batches.length, 2);
  });

  test('a picture that may not be seen has no link', () async {
    final signer = FakePhotoSigner()..hidden = {'u1/a'};
    final urls = PhotoUrls(signer, DateTime.now);
    expect(await urls.large('u1/a'), isNull);
    expect(await urls.image('u1/a'), isNull);
  });

  test('without resizing, the small picture is the full one', () async {
    final signer = FakePhotoSigner()..thumbnailsFail = true;
    final urls = PhotoUrls(signer, DateTime.now);
    expect(await urls.thumbnail('u1/a'), 'https://files.test/u1/a');
  });

  test('blocking someone forgets their links only', () async {
    final signer = FakePhotoSigner();
    final urls = PhotoUrls(signer, DateTime.now);
    await Future.wait([urls.large('u1/a'), urls.large('u2/b')]);
    await urls.forget('u1');
    await Future.wait([urls.large('u1/a'), urls.large('u2/b')]);
    expect(signer.batches.last, ['u1/a']);
  });
}
