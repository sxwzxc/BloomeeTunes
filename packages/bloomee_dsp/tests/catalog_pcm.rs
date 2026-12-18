use bloomee_dsp::{catalog_ids, catalog_parameters, Error, StereoDsp};
use std::collections::HashSet;

#[test]
fn catalog_exercises_every_imported_algorithm_on_stereo_pcm() {
    let ids: Vec<_> = catalog_ids().collect();
    assert_eq!(ids.iter().copied().collect::<HashSet<_>>().len(), ids.len());
    assert_eq!(
        ids.iter()
            .filter(|id| id.starts_with("airwindows."))
            .count(),
        567
    );
    assert_eq!(
        ids.iter().filter(|id| id.starts_with("daisysp.")).count(),
        24
    );
    for rate in [44_100, 48_000, 192_000] {
        let dry: Vec<f32> = (0..16_384)
            .map(|i| ((i as f32 * 0.021).sin() + (i as f32 * 0.11).cos()) * 0.2)
            .collect();
        let mut dsp = StereoDsp::new(rate).unwrap();
        for id in &ids {
            let options = catalog_parameters(id).unwrap();
            assert!(options
                .iter()
                .all(|(label, default)| !label.is_empty() && default.is_finite()));
            // Send explicit parameters at the ordinary default sample rate.
            let values = if rate == 48_000 {
                options
                    .iter()
                    .enumerate()
                    .map(|(i, _)| format!("{:.2}", 0.1 + (i % 9) as f32 * 0.1))
                    .collect::<Vec<_>>()
                    .join("/")
            } else {
                String::new()
            };
            dsp.configure_catalog(&format!("{id}={values}"))
                .unwrap_or_else(|_| panic!("{id} at {rate}"));
            let mut pcm = dry.clone();
            dsp.process(&mut pcm).unwrap();
            assert!(
                pcm.iter().all(|x| x.is_finite() && x.abs() <= 1.001),
                "{id} at {rate}"
            );
        }
    }
}

#[test]
fn rack_validates_transactionally_and_resets_delay_per_deck() {
    let mut a = StereoDsp::new(48_000).unwrap();
    let mut b = StereoDsp::new(48_000).unwrap();
    let delay = "daisysp.delayline=0/0/1";
    a.configure_catalog(delay).unwrap();
    b.configure_catalog(delay).unwrap();
    for invalid in [
        "unknown=",
        "daisysp.delayline=0",
        "daisysp.delayline=NaN/0/1",
        "daisysp.dcblock=;daisysp.dcblock=",
    ] {
        assert_eq!(a.configure_catalog(invalid), Err(Error::Settings));
    }
    let mut impulse = vec![0.0; 2048];
    impulse[0] = 0.5;
    a.process(&mut impulse).unwrap();
    assert!(impulse[450..520].iter().any(|x| x.abs() > 0.1));
    let mut silence = vec![0.0; 2048];
    b.process(&mut silence).unwrap();
    assert!(silence.iter().all(|x| *x == 0.0));
    a.reset();
    a.process(&mut silence).unwrap();
    assert!(silence.iter().all(|x| *x == 0.0));
    a.configure_catalog("").unwrap();
    let mut dry = [0.35_f32, -0.5, 0.25, 0.67];
    let expected = dry;
    a.process(&mut dry).unwrap();
    assert_eq!(dry, expected);
}
