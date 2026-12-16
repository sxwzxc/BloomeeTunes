use super::{
    analysis::Analyzer, cache, decode, reaccent::Reaccent, render, AnalysisStyle, Band, Point,
    Pulse, RenderEvent, RenderProfile, Score, BANDS, STEP,
};
use std::ffi::{c_char, CStr};
use std::path::Path;
use std::ptr::null_mut;
use std::sync::atomic::{AtomicBool, Ordering};

struct NativeScore {
    base: Score,
    reaccented: Option<(Reaccent, Vec<Pulse>)>,
}

impl NativeScore {
    fn new(base: Score) -> Self {
        Self {
            base,
            reaccented: None,
        }
    }

    fn render(&self, profile: RenderProfile, from: u32, to: u32, follow: impl FnMut(RenderEvent)) {
        if let Some((_, beats)) = self.reaccented.as_ref().filter(|_| profile.melody == 0) {
            render(beats, profile, from, to, self.base.band.mode == 0, follow);
        } else {
            self.base.render(profile, from, to, follow);
        }
    }
}

unsafe fn text<'a>(raw: *const c_char) -> Option<&'a str> {
    if raw.is_null() {
        return None;
    }
    CStr::from_ptr(raw).to_str().ok()
}

fn into_handle<T>(value: Option<T>) -> *mut T {
    value
        .map(|value| Box::into_raw(Box::new(value)))
        .unwrap_or(null_mut())
}

fn ios_style(crisp: bool) -> AnalysisStyle {
    if crisp {
        AnalysisStyle::Crisp
    } else {
        AnalysisStyle::Original
    }
}

#[no_mangle]
extern "C" fn bh_task_new() -> *mut AtomicBool {
    into_handle(Some(AtomicBool::new(false)))
}

#[no_mangle]
unsafe extern "C" fn bh_task_cancel(task: *const AtomicBool) {
    if let Some(task) = task.as_ref() {
        task.store(true, Ordering::Relaxed);
    }
}

#[no_mangle]
unsafe extern "C" fn bh_task_is_cancelled(task: *const AtomicBool) -> bool {
    task.as_ref()
        .is_none_or(|task| task.load(Ordering::Relaxed))
}

#[no_mangle]
unsafe extern "C" fn bh_task_free(task: *mut AtomicBool) {
    if !task.is_null() {
        drop(Box::from_raw(task));
    }
}

#[no_mangle]
unsafe extern "C" fn bh_decode(
    path: *const c_char,
    mode: u32,
    low: u32,
    high: u32,
    crisp: bool,
    task: *const AtomicBool,
) -> *mut NativeScore {
    into_handle(
        text(path)
            .zip(task.as_ref())
            .and_then(|(path, task)| {
                decode(
                    Path::new(path),
                    Band::new(mode, low, high),
                    task,
                    ios_style(crisp),
                )
            })
            .map(NativeScore::new),
    )
}

#[no_mangle]
extern "C" fn bh_pcm_new(rate: u32, mode: u32, low: u32, high: u32, crisp: bool) -> *mut Analyzer {
    into_handle(Analyzer::with_style(
        rate,
        Band::new(mode, low, high),
        ios_style(crisp),
    ))
}

#[no_mangle]
unsafe extern "C" fn bh_pcm_push(
    pcm: *mut Analyzer,
    samples: *const f32,
    len: usize,
    channels: u32,
    task: *const AtomicBool,
) -> bool {
    if samples.is_null() || len > 8 * 1024 * 1024 {
        return false;
    }
    pcm.as_mut().zip(task.as_ref()).is_some_and(|(pcm, task)| {
        pcm.push(
            std::slice::from_raw_parts(samples, len),
            channels as usize,
            task,
        )
    })
}

#[no_mangle]
unsafe extern "C" fn bh_pcm_finish(pcm: *mut Analyzer) -> *mut NativeScore {
    if pcm.is_null() {
        return null_mut();
    }
    into_handle(Box::from_raw(pcm).finish().map(NativeScore::new))
}

#[no_mangle]
unsafe extern "C" fn bh_pcm_free(pcm: *mut Analyzer) {
    if !pcm.is_null() {
        drop(Box::from_raw(pcm));
    }
}

#[no_mangle]
unsafe extern "C" fn bh_load(
    dir: *const c_char,
    key: *const c_char,
    version: *const c_char,
    mode: u32,
    low: u32,
    high: u32,
) -> *mut NativeScore {
    into_handle(
        text(dir)
            .zip(text(key))
            .zip(text(version))
            .and_then(|((dir, key), version)| {
                cache::load(Path::new(dir), key, version, Band::new(mode, low, high))
            })
            .map(NativeScore::new),
    )
}

#[no_mangle]
unsafe extern "C" fn bh_store(
    score: *const NativeScore,
    dir: *const c_char,
    key: *const c_char,
    version: *const c_char,
) {
    if let Some((((dir, key), version), score)) = text(dir)
        .zip(text(key))
        .zip(text(version))
        .zip(score.as_ref())
    {
        cache::store(Path::new(dir), key, version, &score.base);
    }
}

#[no_mangle]
unsafe extern "C" fn bh_score_free(score: *mut NativeScore) {
    if !score.is_null() {
        drop(Box::from_raw(score));
    }
}

#[no_mangle]
unsafe extern "C" fn bh_score_set_reaccent(
    score: *mut NativeScore,
    profile: RenderProfile,
    enabled: bool,
) {
    let Some(score) = score.as_mut() else { return };
    if !enabled || profile.melody != 0 {
        score.reaccented = None;
        return;
    }
    let config = Reaccent::core_haptics(profile);
    if score
        .reaccented
        .as_ref()
        .is_some_and(|(old, _)| *old == config)
    {
        return;
    }
    // Rebuild only when shaping settings change, not for every render window.
    let mut beats = score.base.beats.clone();
    config.shape(&mut beats);
    score.reaccented = Some((config, beats));
}

#[no_mangle]
unsafe extern "C" fn bh_summary(
    score: *const NativeScore,
    profile: RenderProfile,
    levels: *mut u32,
) -> u32 {
    let Some(score) = score.as_ref() else {
        return 0;
    };
    let threshold = profile.threshold();
    let mut count = 0;
    let mut used = 0u32;
    // Reaccent changes only durations, not which pulses or levels are used.
    for pulse in score.base.pulses(profile) {
        if pulse.intensity >= threshold {
            count += 1;
            used |= 1u32 << (pulse.level - 1);
        }
    }
    if let Some(levels) = levels.as_mut() {
        *levels = used.count_ones();
    }
    count
}

#[no_mangle]
unsafe extern "C" fn bh_render(
    score: *const NativeScore,
    profile: RenderProfile,
    from: u32,
    to: u32,
    output: *mut RenderEvent,
    capacity: usize,
) -> usize {
    let Some(score) = score.as_ref() else {
        return 0;
    };
    if output.is_null() || to <= from || to - from > 3000 {
        return 0;
    }
    let mut count = 0;
    score.render(profile, from, to, |event| {
        if count < capacity {
            output.add(count).write(event);
            count += 1;
        }
    });
    count
}

#[no_mangle]
unsafe extern "C" fn bh_preview(
    mut profile: RenderProfile,
    crisp: bool,
    output: *mut RenderEvent,
    capacity: usize,
) -> usize {
    if output.is_null() {
        return 0;
    }
    let mut soft = Pulse {
        ms: 0,
        duration: 24,
        intensity: 0.62,
        sharpness: 0.65,
        attack: 0.75,
        decay: 0.65,
        texture: 0,
        level: 20,
        points: Vec::new(),
    };
    let mut strong = Pulse {
        ms: 130,
        duration: 110,
        intensity: 1.0,
        sharpness: 0.46,
        attack: 0.78,
        decay: 0.65,
        texture: 1,
        level: 32,
        points: Vec::new(),
    };
    if profile.melody != 0 {
        soft.texture = 1;
        let duration = (145 * profile.length.clamp(50, 175) / 100) as u16;
        strong.texture = 2;
        strong.duration = duration;
        strong.points = vec![
            Point {
                ms: 0,
                intensity: 0.35,
                sharpness: 0.35,
            },
            Point {
                ms: duration / 3,
                intensity: 1.0,
                sharpness: 0.75,
            },
            Point {
                ms: duration,
                intensity: 0.0,
                sharpness: 0.35,
            },
        ];
    }
    // Preview the settings immediately, including a wide range of strengths.
    profile.offset = 0;
    profile.sensitivity = 100;
    let mut count = 0;
    let extra = (crisp && profile.melody == 0).then(|| Pulse {
        ms: 370,
        duration: 16,
        intensity: 0.82,
        sharpness: 0.86,
        attack: 0.92,
        level: 27,
        ..soft.clone()
    });
    let mut pulses = vec![soft, strong];
    pulses.extend(extra);
    render(&pulses, profile, 0, 500, false, |event| {
        if count < capacity {
            output.add(count).write(event);
            count += 1;
        }
    });
    count
}

#[no_mangle]
unsafe extern "C" fn bh_telemetry(
    score: *const NativeScore,
    profile: RenderProfile,
    position: u32,
    start: i64,
    wave: *mut u8,
    len: usize,
    spectrum: *mut u8,
    columns: usize,
    high_hz: *mut u32,
) -> u32 {
    let Some(score) = score.as_ref() else {
        return 0;
    };
    if wave.is_null()
        || len == 0
        || len > 512
        || spectrum.is_null()
        || columns > 256
        || !(-10_000..=i64::from(u32::MAX) - 20_000).contains(&start)
    {
        return 0;
    }
    let wave = std::slice::from_raw_parts_mut(wave, len);
    wave.fill(0);
    let from = start.max(0) as u32;
    let until = (start + len as i64 * 20).max(0) as u32;
    score.render(profile, from, until, |event| {
        let begin = ((i64::from(event.start) - start) / 20) as usize;
        let end =
            (((i64::from(event.start + event.duration - 1) - start) / 20) as usize).min(len - 1);
        for (i, point) in wave.iter_mut().enumerate().take(end + 1).skip(begin) {
            let at = |t: i64| {
                let t = ((t - i64::from(event.start)) as f32 / event.duration as f32).clamp(0., 1.);
                event.intensity + t * (event.end_intensity - event.intensity)
            };
            let left = start + i as i64 * 20;
            let amp = at(left).max(at(left + 20));
            *point = (*point).max((amp * 255.0).round() as u8);
        }
    });
    let spectrum = std::slice::from_raw_parts_mut(spectrum, columns * BANDS);
    for (column, out) in spectrum.chunks_exact_mut(BANDS).enumerate() {
        let time = start + column as i64 * 50;
        let band = if time >= 0 {
            score.base.spectrum.get((time / i64::from(STEP)) as usize)
        } else {
            None
        };
        out.copy_from_slice(band.unwrap_or(&[0; BANDS]));
    }
    if let Some(hz) = high_hz.as_mut() {
        *hz = score.base.spectrum_high_hz;
    }
    let index = (i64::from(position) - start) / 20;
    usize::try_from(index)
        .ok()
        .and_then(|index| wave.get(index))
        .map_or(0, |value| u32::from(*value) * 100 / 255)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> (NativeScore, RenderProfile) {
        let pulse = Pulse {
            ms: 100,
            duration: 128,
            intensity: 0.9,
            sharpness: 0.4,
            attack: 0.7,
            decay: 0.65,
            texture: 1,
            level: 30,
            points: vec![],
        };
        let score = Score {
            band: Band::new(0, 0, 0),
            duration: 500,
            beats: vec![
                pulse.clone(),
                Pulse {
                    ms: 220,
                    intensity: 0.84,
                    ..pulse.clone()
                },
            ],
            melody: vec![pulse],
            spectrum: vec![[12; BANDS]; 20],
            spectrum_high_hz: 8000,
        };
        let profile = RenderProfile {
            melody: 0,
            linear: 1,
            strength: 100,
            sensitivity: 85,
            length: 100,
            offset: 0,
        };
        (NativeScore::new(score), profile)
    }

    fn window(score: &NativeScore, profile: RenderProfile, from: u32, to: u32) -> Vec<RenderEvent> {
        let mut events = Vec::new();
        score.render(profile, from, to, |e| events.push(e));
        events
    }

    fn waveform(score: &NativeScore, profile: RenderProfile) -> [u8; 25] {
        let mut wave = [0; 25];
        let mut spectrum = [0; BANDS];
        unsafe {
            bh_telemetry(
                score,
                profile,
                0,
                0,
                wave.as_mut_ptr(),
                wave.len(),
                spectrum.as_mut_ptr(),
                1,
                null_mut(),
            );
        }
        assert_eq!(spectrum, [12; BANDS]);
        wave
    }

    #[test]
    fn ios_reaccent_cuts_the_old_tail_in_output_and_telemetry() {
        let (mut score, profile) = fixture();
        let base = window(&score, profile, 0, 500);
        let original = score.base.clone();
        assert!(waveform(&score, profile)[10] > 0);

        unsafe { bh_score_set_reaccent(&mut score, profile, true) };
        // Simulate a window boundary in the previous tail and one in the gap.
        let tail = window(&score, profile, 160, 200);
        let last = tail.last().unwrap();
        assert_eq!(last.start + last.duration, 184);
        assert!(window(&score, profile, 200, 220).is_empty());
        let hits = window(&score, profile, 200, 500);
        let next_beat = base.iter().position(|e| e.start == 220).unwrap();
        assert_eq!(hits, base[next_beat..]);
        assert_eq!(waveform(&score, profile)[10], 0);
        assert_eq!(score.base, original);

        unsafe { bh_score_set_reaccent(&mut score, profile, false) };
        assert_eq!(window(&score, profile, 0, 500), base);
    }

    #[test]
    fn ios_reaccent_refreshes_for_profile_changes_but_does_not_affect_melody() {
        let (mut score, profile) = fixture();
        unsafe { bh_score_set_reaccent(&mut score, profile, true) };
        assert!(window(&score, profile, 184, 220).is_empty());

        let long = RenderProfile {
            length: 175,
            offset: 20,
            ..profile
        };
        unsafe { bh_score_set_reaccent(&mut score, long, true) };
        let next = window(&score, long, 220, 300);
        assert_eq!(next[0].start, 240);
        assert_eq!(next[0].onset, 1);
        assert!(window(&score, long, 204, 240).is_empty());

        let melody = RenderProfile {
            melody: 1,
            ..profile
        };
        let base_melody = window(&fixture().0, melody, 0, 500);
        assert_eq!(window(&score, melody, 0, 500), base_melody);
        unsafe { bh_score_set_reaccent(&mut score, melody, true) };
        assert!(score.reaccented.is_none());
        assert_eq!(window(&score, melody, 0, 500), base_melody);
    }

    #[test]
    fn ios_transient_can_trigger_reaccent_but_has_no_tail_to_trim() {
        let (mut score, profile) = fixture();
        score.base.beats[1].texture = 0;
        unsafe { bh_score_set_reaccent(&mut score, profile, true) };
        assert!(window(&score, profile, 184, 220).is_empty());
        assert_eq!(window(&score, profile, 220, 500)[0].texture, 0);

        score.base.beats[0].texture = 0;
        unsafe { bh_score_set_reaccent(&mut score, profile, false) };
        unsafe { bh_score_set_reaccent(&mut score, profile, true) };
        assert_eq!(score.reaccented.as_ref().unwrap().1, score.base.beats);
    }
}

#[cfg(target_os = "android")]
mod android {
    use super::*;
    use crate::haptics::reaccent::ReaccentOutput;
    use jni::objects::{JByteArray, JClass, JFloatArray, JString};
    use jni::sys::{jboolean, jbyteArray, jint, jlong};
    use jni::JNIEnv;

    fn analysis_style(enhanced: jboolean) -> AnalysisStyle {
        if enhanced != 0 {
            AnalysisStyle::Enhanced
        } else {
            AnalysisStyle::Original
        }
    }

    #[no_mangle]
    extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeReaccent(
        env: JNIEnv,
        _: JClass,
        score: JByteArray,
        length: jint,
        sensitivity: jint,
        strength: jint,
        timing: jint,
        continuous: jboolean,
    ) -> jbyteArray {
        let result = (|| -> Option<jbyteArray> {
            if env.get_array_length(&score).ok()? as u64 > cache::MAX_BYTES {
                return None;
            }
            let config = Reaccent {
                length: length.clamp(50, 175) as u32,
                sensitivity: sensitivity.clamp(0, 100) as u32,
                strength: strength.clamp(10, 200) as u32,
                timing,
                output: if continuous != 0 {
                    ReaccentOutput::AndroidEnvelope
                } else {
                    ReaccentOutput::AndroidDirect
                },
            };
            let bytes = env.convert_byte_array(score).ok()?;
            let result = config.apply(&bytes)?;
            Some(env.byte_array_from_slice(&result).ok()?.into_raw())
        })();
        result.unwrap_or(null_mut())
    }

    #[no_mangle]
    extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeTask(
        _: JNIEnv,
        _: JClass,
    ) -> jlong {
        bh_task_new() as jlong
    }

    #[no_mangle]
    unsafe extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeCancel(
        _: JNIEnv,
        _: JClass,
        task: jlong,
    ) {
        bh_task_cancel(task as *const AtomicBool);
    }

    #[no_mangle]
    unsafe extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeFreeTask(
        _: JNIEnv,
        _: JClass,
        task: jlong,
    ) {
        bh_task_free(task as *mut AtomicBool);
    }

    #[no_mangle]
    unsafe extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeFile(
        mut env: JNIEnv,
        _: JClass,
        path: JString,
        dir: JString,
        key: JString,
        version: JString,
        mode: jint,
        low: jint,
        high: jint,
        task: jlong,
        enhanced: jboolean,
    ) -> jbyteArray {
        let value = (|| -> Option<jbyteArray> {
            let task = (task as *const AtomicBool).as_ref()?;
            let path: String = env.get_string(&path).ok()?.into();
            let dir: String = env.get_string(&dir).ok()?.into();
            let key: String = env.get_string(&key).ok()?.into();
            let version: String = env.get_string(&version).ok()?.into();
            let band = Band::new(mode as u32, low as u32, high as u32);
            let dir = (!dir.is_empty()).then(|| Path::new(&dir));
            let score =
                if let Some(cached) = dir.and_then(|dir| cache::load(dir, &key, &version, band)) {
                    cached
                } else {
                    let score = decode(Path::new(&path), band, task, analysis_style(enhanced))?;
                    if let Some(dir) = dir.filter(|_| !task.load(Ordering::Relaxed)) {
                        cache::store(dir, &key, &version, &score);
                    }
                    score
                };
            if task.load(Ordering::Relaxed) {
                return None;
            }
            Some(
                env.byte_array_from_slice(&cache::encode(&score))
                    .ok()?
                    .into_raw(),
            )
        })();
        value.unwrap_or(null_mut())
    }

    #[no_mangle]
    extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativePcm(
        _: JNIEnv,
        _: JClass,
        rate: jint,
        mode: jint,
        low: jint,
        high: jint,
        enhanced: jboolean,
    ) -> jlong {
        into_handle(Analyzer::with_style(
            rate as u32,
            Band::new(mode as u32, low as u32, high as u32),
            analysis_style(enhanced),
        )) as jlong
    }

    #[no_mangle]
    unsafe extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativePush(
        env: JNIEnv,
        _: JClass,
        pcm: jlong,
        samples: JFloatArray,
        task: jlong,
    ) -> jboolean {
        let Ok(len) = env.get_array_length(&samples) else {
            return 0;
        };
        if !(1..=1_000_000).contains(&len) {
            return 0;
        }
        let mut values = vec![0.0; len as usize];
        if env
            .get_float_array_region(&samples, 0, &mut values)
            .is_err()
        {
            return 0;
        }
        u8::from(bh_pcm_push(
            pcm as *mut Analyzer,
            values.as_ptr(),
            values.len(),
            1,
            task as *const AtomicBool,
        ))
    }

    #[no_mangle]
    unsafe extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeFinish(
        mut env: JNIEnv,
        _: JClass,
        pcm: jlong,
        dir: JString,
        key: JString,
        version: JString,
    ) -> jbyteArray {
        if pcm == 0 {
            return null_mut();
        }
        let score = Box::from_raw(pcm as *mut Analyzer).finish();
        score
            .and_then(|s| {
                let dir: String = env.get_string(&dir).ok()?.into();
                if !dir.is_empty() {
                    let key: String = env.get_string(&key).ok()?.into();
                    let version: String = env.get_string(&version).ok()?.into();
                    cache::store(Path::new(&dir), &key, &version, &s);
                }
                env.byte_array_from_slice(&cache::encode(&s)).ok()
            })
            .map(|array| array.into_raw())
            .unwrap_or(null_mut())
    }

    #[no_mangle]
    unsafe extern "system" fn Java_ls_bloomee_musicplayer_haptics_RustHapticAnalyzer_nativeFreePcm(
        _: JNIEnv,
        _: JClass,
        pcm: jlong,
    ) {
        bh_pcm_free(pcm as *mut Analyzer);
    }
}
