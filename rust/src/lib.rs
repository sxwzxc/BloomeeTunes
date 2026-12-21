#![allow(non_snake_case)]

pub mod api;
mod frb_generated;
mod utils;
mod haptics;
mod stems;
#[cfg(target_os = "windows")]
mod windows_tags;
mod discord_rpc;
mod visualizer;
#[cfg(any(target_os = "ios", test))]
mod ios_spectrum;
#[cfg(test)]
mod bench;
