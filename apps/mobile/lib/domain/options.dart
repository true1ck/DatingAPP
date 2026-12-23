/// Choices the app offers for profile fields the server keeps as free text.
/// The stored value is the name itself, so it reads right wherever it is shown
/// and `preferences` match it (the server compares without case).
library;

const languageOptions = [
  'English',
  'Hindi',
  'Assamese',
  'Bengali',
  'Gujarati',
  'Kannada',
  'Kashmiri',
  'Konkani',
  'Malayalam',
  'Marathi',
  'Nepali',
  'Odia',
  'Punjabi',
  'Sindhi',
  'Tamil',
  'Telugu',
  'Tulu',
  'Urdu',
  'French',
  'German',
  'Spanish',
];

/// The server allows at most this many on a profile.
const maxLanguages = 10;

const religionOptions = [
  'Hindu',
  'Muslim',
  'Christian',
  'Sikh',
  'Jain',
  'Buddhist',
  'Parsi',
  'Jewish',
  'Spiritual',
  'Not religious',
  'Other',
];
