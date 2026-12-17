use std::ffi::c_void;
use std::ptr::NonNull;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(u32)]
pub enum RoomPreset {
    Standard,
    SmallHall1,
    SmallHall2,
    MediumHall1,
    MediumHall2,
    LargeHall1,
    LargeHall2,
    SmallRoom1,
    SmallRoom2,
    MediumRoom1,
    MediumRoom2,
    LargeRoom1,
    LargeRoom2,
    MediumEarly1,
    MediumEarly2,
    PlateHigh,
    PlateLow,
    Long1,
    Long2,
    #[default]
    Custom,
}

impl RoomPreset {
    pub(super) fn from_id(id: u32) -> Option<Self> {
        use RoomPreset::*;
        [
            Standard,
            SmallHall1,
            SmallHall2,
            MediumHall1,
            MediumHall2,
            LargeHall1,
            LargeHall2,
            SmallRoom1,
            SmallRoom2,
            MediumRoom1,
            MediumRoom2,
            LargeRoom1,
            LargeRoom2,
            MediumEarly1,
            MediumEarly2,
            PlateHigh,
            PlateLow,
            Long1,
            Long2,
            Custom,
        ]
        .get(id as usize)
        .copied()
    }
}

extern "C" {
    fn bloomee_james_reverb_create() -> *mut c_void;
    fn bloomee_james_reverb_destroy(state: *mut c_void);
    fn bloomee_james_reverb_reset(state: *mut c_void, rate: i32, preset: u32, room: f32);
    fn bloomee_james_reverb_process(
        state: *mut c_void,
        left: f32,
        right: f32,
        out_left: *mut f32,
        out_right: *mut f32,
    );
}

pub(super) struct RoomReverb {
    state: NonNull<c_void>,
    rate: u32,
    preset: RoomPreset,
    room: f32,
}

// The native state, including modulation RNG, is owned by one deck.
unsafe impl Send for RoomReverb {}

impl RoomReverb {
    pub(super) fn new(rate: u32, preset: RoomPreset, room: f32) -> Option<Self> {
        let state = NonNull::new(unsafe { bloomee_james_reverb_create() })?;
        let mut instance = Self {
            state,
            rate,
            preset,
            room,
        };
        instance.reset();
        Some(instance)
    }

    pub(super) fn configure(&mut self, preset: RoomPreset, room: f32, reenabled: bool) {
        if reenabled || preset != self.preset || (preset == RoomPreset::Custom && room != self.room)
        {
            self.preset = preset;
            self.room = room;
            self.reset();
        }
    }

    pub(super) fn process(&mut self, input: [f32; 2]) -> [f32; 2] {
        let mut left = 0.0;
        let mut right = 0.0;
        unsafe {
            bloomee_james_reverb_process(
                self.state.as_ptr(),
                input[0],
                input[1],
                &mut left,
                &mut right,
            )
        };
        [left, right]
    }

    pub(super) fn reset(&mut self) {
        unsafe {
            bloomee_james_reverb_reset(
                self.state.as_ptr(),
                self.rate as i32,
                self.preset as u32,
                self.room,
            )
        };
    }
}

impl Drop for RoomReverb {
    fn drop(&mut self) {
        unsafe { bloomee_james_reverb_destroy(self.state.as_ptr()) };
    }
}

pub(super) struct Delay {
    samples: Box<[f32]>,
    index: usize,
}

impl Delay {
    pub(super) fn new(sample_rate: f32, ms: f32) -> Self {
        Self {
            samples: vec![0.0; (sample_rate * ms / 1000.0).round() as usize].into_boxed_slice(),
            index: 0,
        }
    }

    fn read(&self) -> f32 {
        self.samples[self.index]
    }

    fn write(&mut self, sample: f32) {
        self.samples[self.index] = sample;
        self.index += 1;
        if self.index == self.samples.len() {
            self.index = 0;
        }
    }

    pub(super) fn push(&mut self, sample: f32) -> f32 {
        let delayed = self.read();
        self.write(sample);
        delayed
    }

    pub(super) fn reset(&mut self) {
        self.samples.fill(0.0);
        self.index = 0;
    }
}
