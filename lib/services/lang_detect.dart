/// Detección de idioma sin conexión: por alfabeto y por palabras muy frecuentes.
class LangDetect {
  static const flags = {
    'es': '🇪🇸', 'en': '🇺🇸', 'fr': '🇫🇷', 'de': '🇩🇪', 'it': '🇮🇹', 'pt': '🇧🇷', 'nl': '🇳🇱',
    'pl': '🇵🇱', 'sv': '🇸🇪', 'tr': '🇹🇷', 'ru': '🇷🇺', 'uk': '🇺🇦', 'el': '🇬🇷', 'ar': '🇸🇦',
    'he': '🇮🇱', 'zh': '🇨🇳', 'ja': '🇯🇵', 'ko': '🇰🇷', 'hi': '🇮🇳',
  };

  static const _words = {
    'es': 'el la los las de del que y en un una unos por con para su sus es al lo como más pero o no se le les ha han fue muy sin sobre también entre cuando esto esta este ese todo porque hay donde desde nos ni ya sí qué yo él ella ser son está están',
    'en': 'the of and to in is you that it he was for on are as with his they be at this have from or had by not but what all were we when your can said there an which she do how their if will each about out many then them',
    'fr': 'le les des et est une un du que qui dans pour ce il elle sur pas ne se au aux par plus avec son sa ses nous vous ils mais ou comme je tu leur cette être été sont ont fait tout très même aussi',
    'de': 'der die das und den von zu mit sich des auf für ist im dem nicht ein eine als auch es an werden aus er hat dass sie nach wird bei einer um am sind noch wie einem über einen so zum war haben nur oder aber vor',
    'it': 'il di che e la per un una in è non sono da con si le i del gli della lo al nel più ma come alla ha anche dei se o questo essere quando molto tutto sua suo nella degli loro erano',
    'pt': 'o os a as de que e do da dos das em um uma para é com não no na se por mais ao foi ele ela tem à seu sua ou ser quando muito há nos já está também pelo pela você isso são',
    'nl': 'de het een van en in is dat op te zijn voor met die niet aan er om ook als maar dan bij uit nog naar heeft hij ze wat door over worden wordt deze',
    'pl': 'i w nie na się z do to że jest jak ale po co tak od przez dla o za był czy jego jej oraz może który która które tylko już',
    'sv': 'och att det som på en är av för med den till inte om ett han de har var jag sig från vi så kan men hon när',
    'tr': 'bir ve bu için ile da de ne gibi daha çok en olarak ama sonra kadar olan var yok ben sen biz siz',
  };

  static String? detect(String text) {
    final sample = text.length > 40000 ? text.substring(0, 40000) : text;
    var latin = 0, cyr = 0, greek = 0, arabic = 0, hebrew = 0, han = 0, kana = 0, hangul = 0, deva = 0, ukr = 0;
    for (final r in sample.runes) {
      if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) {
        latin++;
      } else if (r >= 0x400 && r <= 0x4FF) {
        cyr++;
        if (r == 0x456 || r == 0x457 || r == 0x454 || r == 0x491) ukr++;
      } else if (r >= 0x370 && r <= 0x3FF) {
        greek++;
      } else if (r >= 0x600 && r <= 0x6FF) {
        arabic++;
      } else if (r >= 0x590 && r <= 0x5FF) {
        hebrew++;
      } else if (r >= 0x4E00 && r <= 0x9FFF) {
        han++;
      } else if (r >= 0x3040 && r <= 0x30FF) {
        kana++;
      } else if (r >= 0xAC00 && r <= 0xD7AF) {
        hangul++;
      } else if (r >= 0x900 && r <= 0x97F) {
        deva++;
      }
    }
    final total = latin + cyr + greek + arabic + hebrew + han + kana + hangul + deva;
    if (total < 30) return null;
    if (kana > total * .05) return 'ja';
    if (hangul > total * .3) return 'ko';
    if (han > total * .3) return 'zh';
    if (cyr > latin) return ukr > cyr * .02 ? 'uk' : 'ru';
    if (greek > latin) return 'el';
    if (arabic > latin) return 'ar';
    if (hebrew > latin) return 'he';
    if (deva > latin) return 'hi';

    final sets = _words.map((k, v) => MapEntry(k, v.split(' ').toSet()));
    final score = {for (final k in sets.keys) k: 0};
    var tokens = 0;
    for (final m in RegExp(r'\p{L}+', unicode: true).allMatches(sample.toLowerCase())) {
      final w = m[0]!;
      tokens++;
      sets.forEach((k, s) {
        if (s.contains(w)) score[k] = score[k]! + 1;
      });
    }
    if (tokens < 12) return null;
    final ranked = score.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked[0], second = ranked[1];
    if (best.value < 4 || best.value < tokens * .12 || best.value < second.value * 1.15) return null;
    return best.key;
  }

  /// Convierte el idioma declarado en el archivo (es-ES, eng…) a nuestro código.
  static String? normalize(String declared) {
    const long = {'spa': 'es', 'eng': 'en', 'fre': 'fr', 'fra': 'fr', 'ger': 'de', 'deu': 'de', 'ita': 'it', 'por': 'pt'};
    var c = declared.trim().toLowerCase().split(RegExp('[-_]')).first;
    c = long[c] ?? c;
    return flags.containsKey(c) ? c : null;
  }

  static String? flag(String? code) => code == null ? null : flags[code];
}
