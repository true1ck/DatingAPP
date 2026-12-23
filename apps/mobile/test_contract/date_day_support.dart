/// A booked date between two test members, made from the server's side, for
/// the safety contract tests. Local stack only.
library;

import 'dart:math';

import 'package:supabase/supabase.dart';

/// The ids of a booked date.
final class Booked {
  const new(this.dateId, this.introId, this.slotId);

  final String dateId;
  final String introId;
  final String slotId;

  /// Moves the date to another time, to reach a later rule.
  Future<void> startAt(SupabaseClient service, DateTime startsAt) => service
      .from('venue_slots')
      .update({'starts_at': startsAt.toUtc().toIso8601String()})
      .eq('id', slotId);
}

/// A café that only test members see.
Future<String> testVenue(SupabaseClient service) async {
  final area = await service
      .from('areas')
      .select('id')
      .eq('city_code', 'blr')
      .order('name')
      .limit(1)
      .single();
  final venue = await service
      .from('venues')
      .insert({
        'name': 'Contract Cafe ${Random().nextInt(1 << 30)}',
        'city_code': 'blr',
        'area_id': area['id'],
        'address': '4 Museum Road',
        'is_test': true,
      })
      .select('id')
      .single();
  return venue['id'] as String;
}

Future<Booked> bookedDate(
  SupabaseClient service,
  String venueId,
  String one,
  String two, {
  required DateTime startsAt,
}) async {
  final slot = await service
      .from('venue_slots')
      .insert({
        'venue_id': venueId,
        'starts_at': startsAt.toUtc().toIso8601String(),
        'capacity': 5,
      })
      .select('id')
      .single();
  final now = DateTime.now().toUtc();
  final pair = [one, two]..sort();
  final intro = await service
      .from('introductions')
      .insert({
        'city_code': 'blr',
        'a_id': pair.first,
        'b_id': pair.last,
        'status': 'mutual',
        'note_for_a': 'a',
        'note_for_b': 'b',
        'sent_at': now.toIso8601String(),
        'expires_at': now.add(const Duration(hours: 48)).toIso8601String(),
        'mutual_at': now.toIso8601String(),
      })
      .select('id')
      .single();
  final date = await service
      .from('dates')
      .insert({
        'intro_id': intro['id'],
        'offered_slot_ids': <String>[],
        'mutual_at': now.toIso8601String(),
        'book_by': now.add(const Duration(hours: 72)).toIso8601String(),
      })
      .select('id')
      .single();
  await service
      .from('dates')
      .update({
        'status': 'booked',
        'confirmed_at': now.toIso8601String(),
        'slot_id': slot['id'],
      })
      .eq('id', date['id'] as String);
  return Booked(
    date['id'] as String,
    intro['id'] as String,
    slot['id'] as String,
  );
}
