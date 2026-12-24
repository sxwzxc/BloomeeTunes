const annotatedTtml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tt xmlns="http://www.w3.org/ns/ttml"
    xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
    xmlns:tts="http://www.w3.org/ns/ttml#styling"
    xmlns:itunes="http://music.apple.com/lyric-ttml-internal"
    xml:lang="ja" itunes:timing="Word">
  <head><metadata>
    <iTunesMetadata xmlns="http://music.apple.com/lyric-ttml-internal">
      <translations>
        <translation xml:lang="fr"><text for="L1">Une traduction</text></translation>
        <translation xml:lang="en"><text for="L1">The sky &amp; stars</text></translation>
      </translations>
      <transliterations>
        <transliteration xml:lang="ja-Latn"><text for="L1">sora to hoshi</text></transliteration>
      </transliterations>
    </iTunesMetadata>
  </metadata></head>
  <body><div begin="10.0" end="30.0">
    <p begin="10.0" end="13.0" itunes:key="L1"><span begin="10.0" end="11.1">\u7a7a</span>\u3068<span begin="11.7" end="13.0">\u661f</span></p>
    <p begin="20.0" end="23.0" itunes:key="L2">
      <span tts:ruby="container">
        <span tts:ruby="base">\u591c</span>
        <span tts:ruby="textContainer">
          <span tts:ruby="text" begin="20.1" end="20.2">\u3088</span>
          <span tts:ruby="text" begin="20.2" end="20.4">\u308b</span>
        </span>
      </span>
      <span ttm:role="x-translation" xml:lang="en"><span>Night</span></span>
    </p>
  </div></body>
</tt>''';

const untimedTtml = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
  <body><div><p>Original without time<span ttm:role="x-roman">Reading</span>
    <span ttm:role="x-translation">Translation without time</span></p></div></body>
</tt>''';
