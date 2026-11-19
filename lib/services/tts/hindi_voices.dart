/// Hindi (Devanagari) narration support.
///
/// Hindi books are narrated with Microsoft's Hindi neural voices through the
/// regular online engine — the backend forwards any edge-tts voice name, so
/// no backend change is needed. The on-device Kokoro model is English-only,
/// so Hindi paragraphs always go to the online engine.
library;

class HindiVoice {
  const HindiVoice(this.id, this.name, this.gender);
  final String id;
  final String name;
  final String gender;
}

const kHindiVoices = [
  HindiVoice('hi-IN-SwaraNeural', 'Swara', 'Female'),
  HindiVoice('hi-IN-MadhurNeural', 'Madhur', 'Male'),
];

const kDefaultHindiVoice = 'hi-IN-SwaraNeural';

bool isHindiVoice(String id) => kHindiVoices.any((v) => v.id == id);

// Devanagari letters and vowel signs only — not the danda (।॥) or digits.
final _devanagari = RegExp(r'[ऀ-ॣॱ-ॿ]');
final _latin = RegExp(r'[A-Za-z]');

/// True when Devanagari letters outnumber Latin ones — i.e. this text should
/// be read by a Hindi voice. Numbers and punctuation don't count either way.
bool isMostlyDevanagari(String text) {
  final deva = _devanagari.allMatches(text).length;
  if (deva == 0) return false;
  return deva > _latin.allMatches(text).length;
}

/// The spoken/displayed first line of a chapter (`content[0]`).
///
/// English chapters keep "Chapter N: Title". A Hindi title is used as-is:
/// a Hindi voice reading the English word "Chapter" sounds wrong, and Hindi
/// EPUB titles already carry their own numbering (e.g. "बालकाण्ड, सर्ग १: …").
String chapterTitleLine(int chapterNumber, String chapterTitle) =>
    isMostlyDevanagari(chapterTitle)
    ? chapterTitle
    : 'Chapter $chapterNumber: $chapterTitle';
