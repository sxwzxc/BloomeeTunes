use flutter_rust_bridge::frb;
use lofty::config::ParseOptions;
use lofty::file::{AudioFile, FileType, TaggedFileExt};
use lofty::iff::wav::{WavFile, WavFormat};
use lofty::mp4::{Mp4Codec, Mp4File};
use lofty::mpeg::{Layer, MpegFile};
use lofty::probe::Probe;
use std::fs::File;
use std::io::{BufReader, Read, Seek};

#[frb]
pub struct AudioFileProperties {
    pub format: Option<String>,
    pub codec: Option<String>,
    pub audio_bitrate_kbps: Option<u32>,
    pub total_bitrate_kbps: Option<u32>,
    pub sample_rate_hz: Option<u32>,
    pub bit_depth: Option<u8>,
    pub channels: Option<u8>,
}

#[frb]
pub fn read_audio_file_properties(file_path: String) -> Result<AudioFileProperties, String> {
    let file = File::open(file_path).map_err(|err| err.to_string())?;
    inspect(BufReader::new(file)).map_err(|err| err.to_string())
}

fn inspect(reader: impl Read + Seek) -> lofty::error::Result<AudioFileProperties> {
    let options = ParseOptions::new().read_tags(false).read_cover_art(false);
    let probe = Probe::new(reader).options(options).guess_file_type()?;
    let (format, codec, properties) = match probe.file_type() {
        Some(FileType::Mpeg) => {
            let mpeg = MpegFile::read_from(&mut probe.into_inner(), options)?;
            let properties = *mpeg.properties();
            let codec = match properties.layer() {
                Layer::Layer1 => "MP1",
                Layer::Layer2 => "MP2",
                Layer::Layer3 => "MP3",
            };
            (Some("MPEG Audio"), Some(codec), properties.into())
        }
        Some(FileType::Mp4) => {
            let mp4 = Mp4File::read_from(&mut probe.into_inner(), options)?;
            let properties = mp4.properties();
            let codec = match properties.codec() {
                Mp4Codec::AAC => Some("AAC"),
                Mp4Codec::ALAC => Some("ALAC"),
                Mp4Codec::MP3 => Some("MP3"),
                Mp4Codec::FLAC => Some("FLAC"),
                _ => None,
            };
            (Some("MPEG-4"), codec, properties.clone().into())
        }
        Some(FileType::Wav) => {
            let wav = WavFile::read_from(&mut probe.into_inner(), options)?;
            let properties = *wav.properties();
            let codec = match properties.format() {
                WavFormat::PCM => Some("PCM"),
                WavFormat::IEEE_FLOAT => Some("IEEE Float"),
                WavFormat::Other(_) => None,
            };
            (Some("WAV"), codec, properties.into())
        }
        _ => {
            let tagged = probe.read()?;
            let (format, codec) = match tagged.file_type() {
                FileType::Aac => (Some("ADTS"), Some("AAC")),
                FileType::Aiff => (Some("AIFF"), None),
                FileType::Ape => (Some("APE"), None),
                FileType::Flac => (Some("FLAC"), None),
                FileType::Mpc => (Some("Musepack"), None),
                FileType::Opus => (Some("Ogg"), Some("Opus")),
                FileType::Vorbis => (Some("Ogg"), Some("Vorbis")),
                FileType::Speex => (Some("Ogg"), Some("Speex")),
                FileType::WavPack => (Some("WavPack"), None),
                _ => (None, None),
            };
            (format, codec, tagged.properties().clone())
        }
    };

    let bit_depth = match (format, codec) {
        (Some("MPEG-4"), Some("ALAC" | "FLAC")) | (Some("WAV"), Some(_)) => {
            properties.bit_depth().filter(|&v| v > 0)
        }
        (Some("MPEG-4" | "WAV"), _) => None,
        _ => properties.bit_depth().filter(|&v| v > 0),
    };
    Ok(AudioFileProperties {
        format: format.map(str::to_owned),
        codec: codec.map(str::to_owned),
        audio_bitrate_kbps: properties.audio_bitrate().filter(|&v| v > 0),
        total_bitrate_kbps: properties.overall_bitrate().filter(|&v| v > 0),
        sample_rate_hz: properties.sample_rate().filter(|&v| v > 0),
        bit_depth,
        channels: properties.channels().filter(|&v| v > 0),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    #[test]
    fn reads_the_source_format_and_pcm_properties_without_a_file_extension() {
        let sample_rate = 96_000_u32;
        let channels = 2_u16;
        let depth = 24_u16;
        let block = channels * (depth / 8);
        let bytes_per_second = sample_rate * u32::from(block);
        let data_len = bytes_per_second / 10;
        let mut wave = b"RIFF".to_vec();
        wave.extend((36 + data_len).to_le_bytes());
        wave.extend(b"WAVEfmt ");
        wave.extend(16_u32.to_le_bytes());
        wave.extend(1_u16.to_le_bytes());
        wave.extend(channels.to_le_bytes());
        wave.extend(sample_rate.to_le_bytes());
        wave.extend(bytes_per_second.to_le_bytes());
        wave.extend(block.to_le_bytes());
        wave.extend(depth.to_le_bytes());
        wave.extend(b"data");
        wave.extend(data_len.to_le_bytes());
        wave.resize(44 + data_len as usize, 0);

        let info = inspect(Cursor::new(wave)).unwrap();
        assert_eq!(info.format.as_deref(), Some("WAV"));
        assert_eq!(info.codec.as_deref(), Some("PCM"));
        assert_eq!(info.sample_rate_hz, Some(96_000));
        assert_eq!(info.channels, Some(2));
        assert_eq!(info.bit_depth, Some(24));
        assert_eq!(info.audio_bitrate_kbps, Some(4608));
    }

    #[test]
    fn reads_mp3_properties_without_inventing_a_source_bit_depth() {
        let mut frame = [0; 417];
        frame[..4].copy_from_slice(&[0xff, 0xfb, 0x90, 0xc4]);
        let info = inspect(Cursor::new(frame.repeat(4))).unwrap();
        assert_eq!(info.codec.as_deref(), Some("MP3"));
        assert_eq!(info.sample_rate_hz, Some(44_100));
        assert_eq!(info.audio_bitrate_kbps, Some(128));
        assert_eq!(info.bit_depth, None);
    }

    #[test]
    fn rejects_non_audio_bytes() {
        assert!(inspect(Cursor::new(b"not an audio file")).is_err());
    }
}
