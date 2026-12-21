use flutter_rust_bridge::frb;

/// Up to 80 spectrum/waveform frames at 25 ms intervals starting at `start_ms`.
/// An empty result means no local audio is available at this position.
#[frb]
pub fn visualizer_window(path: String, start_ms: u32) -> Vec<u8> {
    crate::visualizer::window(&path, start_ms).unwrap_or_default()
}
