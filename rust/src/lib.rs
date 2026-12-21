#![allow(non_snake_case)]

pub mod api;
mod frb_generated;
mod utils;
mod haptics;
mod stems;
mod discord_rpc;
mod visualizer;
#[cfg(any(target_os = "ios", test))]
mod ios_spectrum;
#[cfg(test)]
mod bench;
