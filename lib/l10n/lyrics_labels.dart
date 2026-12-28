import 'app_localizations.dart';

extension LyricsLabels on AppLocalizations {
  String get lyricsTextSize => switch (localeName.split(RegExp('[_-]')).first) {
        'de' => 'Liedtextgr\u00f6\u00dfe',
        'es' => 'Tama\u00f1o de la letra',
        'fr' => 'Taille des paroles',
        'hi' => '\u092c\u094b\u0932\u094b\u0902 \u0915\u093e \u0906\u0915\u093e\u0930',
        'ja' => '\u6b4c\u8a5e\u306e\u6587\u5b57\u30b5\u30a4\u30ba',
        'ko' => '\uac00\uc0ac \uae00\uc790 \ud06c\uae30',
        'pt' => 'Tamanho da letra',
        'tr' => '\u015eark\u0131 s\u00f6z\u00fc boyutu',
        'zh' => '\u6b4c\u8bcd\u5b57\u53f7',
        _ => 'Lyric text size',
      };
}
