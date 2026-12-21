use symphonia::core::audio::Channels;

pub(crate) fn stereo_weights(channels: Channels, lfe: f32) -> Vec<[f32; 2]> {
    use std::f32::consts::FRAC_1_SQRT_2 as S;
    if channels.count() == 1 {
        return vec![[1.0; 2]];
    }
    channels
        .iter()
        .map(|ch| match ch {
            Channels::FRONT_LEFT => [1.0, 0.0],
            Channels::FRONT_RIGHT => [0.0, 1.0],
            Channels::FRONT_CENTRE => [S, S],
            Channels::LFE1 | Channels::LFE2 => [lfe, lfe],
            Channels::REAR_LEFT
            | Channels::FRONT_LEFT_CENTRE
            | Channels::SIDE_LEFT
            | Channels::TOP_FRONT_LEFT
            | Channels::TOP_REAR_LEFT
            | Channels::REAR_LEFT_CENTRE
            | Channels::FRONT_LEFT_WIDE
            | Channels::FRONT_LEFT_HIGH => [S, 0.0],
            Channels::REAR_RIGHT
            | Channels::FRONT_RIGHT_CENTRE
            | Channels::SIDE_RIGHT
            | Channels::TOP_FRONT_RIGHT
            | Channels::TOP_REAR_RIGHT
            | Channels::REAR_RIGHT_CENTRE
            | Channels::FRONT_RIGHT_WIDE
            | Channels::FRONT_RIGHT_HIGH => [0.0, S],
            _ => [0.5, 0.5],
        })
        .collect()
}
