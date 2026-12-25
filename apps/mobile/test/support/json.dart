/// Server answers in the shapes of docs/api.md, for tests only.
library;

import 'package:mila/domain/json.dart';

const userId = '00000000-0000-4000-8000-000000000001';
const otherId = '00000000-0000-4000-8000-000000000002';
const introId = '00000000-0000-4000-8000-000000000003';
const dateId = '00000000-0000-4000-8000-000000000004';
const eventId = '00000000-0000-4000-8000-000000000005';

Json configJson({
  bool maintenance = false,
  String minVersion = '1.0.0',
  bool datePass = false,
}) => {
  'maintenance': maintenance,
  'maintenance_message': null,
  'min_app_version': {'ios': minVersion, 'android': minVersion},
  'store_url': {'ios': null, 'android': null},
  'min_join_age': 21,
  'consent_notice_version': 'v2',
  'notice_words_version': 'v2',
  'data_handling': handlingJson(),
  'drop_weekday': 4,
  'drop_time': '20:00',
  'intro_window_hours': 48,
  'note_max_chars': 140,
  'date_pass': {'enabled': datePass, 'price_paise': 39900},
  'verification_mode': 'manual',
  'site_url': 'https://site.test',
  'support_email': 'help@site.test',
  'privacy_contact': {'name': 'Privacy', 'email': 'privacy@site.test'},
  'grievance_officer': {'name': 'Officer', 'email': 'officer@site.test'},
  'emergency_number': '112',
};

/// A host that keeps the data itself and uses one company for texts.
Json handlingJson() => {
  'hosting': 'our own server in Bengaluru, India',
  'identity': 'our own staff',
  'photo': 'our own staff',
  'others': [
    'SMS codes and messages: MSG91.',
    'Payments, if you make any: Razorpay.',
    'In a browser, some fonts load from Google.',
  ],
  'delete_days': 30,
  'inactive_months': 12,
};

Json onboardingJson(String state, String nextRoute) => {
  'state': state,
  'next_route': nextRoute,
  'missing': <String>[],
};

Json profileJson({
  String state = 'active',
  String firstName = 'Asha',
  String? gender = 'woman',
  List<String> interestedIn = const ['man'],
  String? areaId = 'area-1',
  String? intent = 'serious',
}) => {
  'id': userId,
  'first_name': firstName,
  'gender': gender,
  'interested_in': interestedIn,
  'birth_date': '1996-04-02',
  'city_code': areaId == null ? null : 'pune',
  'area_id': areaId,
  'intent': intent,
  'job_title': null,
  'company': null,
  'education': null,
  'height_cm': 165,
  'languages': ['English'],
  'religion': null,
  'diet': 'veg',
  'smoking': 'never',
  'drinking': null,
  'has_children': null,
  'wants_children': 'open',
  'onboarding_state': state,
  'private_photos': false,
  'paused_at': null,
  'invites_left': 3,
  'review_note': null,
  'created_at': '2026-12-01T10:00:00+00:00',
  'updated_at': '2026-12-01T10:00:00+00:00',
};

Json personJson({String id = otherId, String name = 'Ravi'}) => {
  'id': id,
  'first_name': name,
  'age': 29,
  'area': 'Kothrud',
  'verified': true,
  'private_photos': false,
  'photo': {
    'id': 'photo-1',
    'path': '$id/photo-1.jpg',
    'locked': false,
    'width': 1080,
    'height': 1350,
  },
};

Json introJson({String status = 'open'}) => {
  'intro_id': introId,
  'source': 'weekly',
  'status': status,
  'sent_at': '2026-12-24T14:30:00+00:00',
  'expires_at': '2026-12-26T14:30:00+00:00',
  'other': personJson(),
  'note': 'You both like long walks.',
  'my_response': null,
  'their_yes_hint': {
    'target_type': 'prompt',
    'target_id': 'prompt-1',
    'prompt_question': 'A small joy',
    'note': null,
  },
  'date_id': null,
};

Json weekJson() => {
  'intros': [introJson()],
  'next_drop_at': '2026-12-31T14:30:00+00:00',
  'matching_open': true,
  'paused': false,
  'suspended': false,
  'last_drop': {'at': '2026-12-24T14:30:00+00:00', 'outcome': 'introduced'},
  'reveal': {
    'run_id': 'run-1',
    'intro_ids': [introId],
  },
};

Json publicProfileJson() => {
  'person': personJson(),
  'photos': [
    {'id': null, 'path': null, 'locked': true, 'width': null, 'height': null},
  ],
  'prompts': [
    {'id': 'prompt-1', 'question': 'A small joy', 'answer': 'Morning chai.'},
  ],
  'basics': {
    'intent': 'serious',
    'job_title': null,
    'company': null,
    'education': null,
    'height_cm': 171,
    'languages': ['Marathi'],
    'religion': null,
    'diet': null,
    'smoking': null,
    'drinking': null,
    'wants_children': null,
  },
  'intro': introJson(),
};

Json venueJson() => {
  'id': 'venue-1',
  'name': 'Corner Cafe',
  'address': '1 Lane Road',
  'area': 'Kothrud',
  'lat': 18.5,
  'lng': 73.8,
  'first_date_menu': null,
  'photo_url': null,
};

Json slotJson({String startsAt = '2026-12-27T11:30:00+00:00'}) => {
  'slot_id': 'slot-1',
  'venue': venueJson(),
  'starts_at': startsAt,
  'duration_min': 75,
  'my_travel_minutes': 20,
  'available': true,
};

Json dateCardJson({
  String step = 'booked',
  String status = 'booked',
  String startsAt = '2026-12-27T11:30:00+00:00',
  int unread = 0,
  bool feedbackGiven = false,
}) => {
  'date_id': dateId,
  'intro_id': introId,
  'other': personJson(),
  'status': status,
  'step': step,
  'slot': slotJson(startsAt: startsAt),
  'held_by_me': null,
  'held_until': null,
  'book_by': null,
  'payer': 'nobody',
  'payment': {
    'payment_id': null,
    'amount_paise': 39900,
    'currency': 'INR',
    'status': 'captured',
    'receipt_number': 'M-1',
    'refund': {'amount_paise': 39900, 'status': 'pending'},
  },
  'conversation_id': 'conversation-1',
  'chat_open': true,
  'unread': unread,
  'cancelled_by': null,
  'cancel_policy': {
    'can_cancel': true,
    'refund_if_i_cancel_now': 'full',
    'free_until': '2026-12-27T05:30:00+00:00',
  },
  'checkin': {
    'due_at': '2026-12-27T12:15:00+00:00',
    'answered_at': null,
    'answer': null,
  },
  'feedback_given': feedbackGiven,
  'created_at': '2026-12-24T15:00:00+00:00',
};

Json messageJson({
  String id = 'message-1',
  String body = 'See you there.',
  String at = '2026-12-25T09:00:00.123456+00:00',
}) => {
  'id': id,
  'conversation_id': 'conversation-1',
  'sender_id': otherId,
  'body': body,
  'created_at': at,
};

Json conversationJson() => {
  'id': 'conversation-1',
  'date_id': dateId,
  'other': personJson(),
  'is_open': true,
  'closes_at': null,
  'closed_at': null,
  'read_only_until': null,
};

Json eventJson() => {
  'event_id': eventId,
  'title': 'Board games',
  'description': 'Bring yourself.',
  'image_url': null,
  'host': 'Corner Cafe',
  'venue': venueJson(),
  'starts_at': '2027-01-02T12:30:00+00:00',
  'ends_at': '2027-01-02T15:30:00+00:00',
  'age_min': 23,
  'age_max': 35,
  'price_paise': 30000,
  'capacity': 30,
  'going': 12,
  'spots_left': 18,
  'my_rsvp': {
    'status': 'going',
    'ticket_code': 'ABCD1234',
    'checked_in': false,
  },
  'picks': {
    'open': false,
    'closes_at': '2027-01-04T15:30:00+00:00',
    'submitted': 0,
  },
};

Json verificationJson() => {
  'status': 'pending',
  'provider': 'manual',
  'step': 'call',
  'attempts_today': 1,
  'attempts_left': 2,
  'failure_reason': null,
  'call_window': '10:00-20:00',
  'started_at': '2026-12-23T08:00:00+00:00',
};
