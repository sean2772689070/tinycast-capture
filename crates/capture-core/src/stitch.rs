const WIDTH_SAMPLES: usize = 36;
const MAX_BYTES: usize = 96 * 1024 * 1024;
const MAX_HEIGHT: usize = 24_000;
type Row = [u8; WIDTH_SAMPLES];

pub struct Stitch {
    width: usize,
    frame_height: usize,
    pixels: Vec<u8>,
    previous: Vec<Row>,
    scratch: Vec<Row>,
    direction: i32,
    // Upward captures are stored in reverse row order until the session ends.
    reversed: bool,
}

impl Stitch {
    pub fn new(width: usize, frame_height: usize) -> Option<Self> {
        let size = width.checked_mul(4)?.checked_mul(frame_height)?;
        (width >= 16 && (32..=MAX_HEIGHT).contains(&frame_height) && size <= MAX_BYTES / 2).then(
            || Self {
                width,
                frame_height,
                pixels: Vec::new(),
                previous: Vec::with_capacity(frame_height),
                scratch: Vec::with_capacity(frame_height),
                direction: 0,
                reversed: false,
            },
        )
    }

    pub fn height(&self) -> usize {
        self.pixels.len() / (self.width * 4)
    }

    /// Positive deltas add rows. Zero means no match, -1 means the output limit was reached.
    pub fn push(&mut self, frame: &[u8], row_bytes: usize, expected_direction: i32) -> i32 {
        let stride = self.width * 4;
        if row_bytes < stride || row_bytes.checked_mul(self.frame_height) != Some(frame.len()) {
            return 0;
        }

        if self.pixels.is_empty() {
            append_rows(&mut self.pixels, frame, row_bytes, stride);
            fingerprint(frame, row_bytes, self.width, &mut self.previous);
            return i32::try_from(self.frame_height).unwrap_or(0);
        }

        // Keep one continuous edge after the first match, so backtracking never adds duplicates.
        if self.direction != 0 && expected_direction != 0 && self.direction != expected_direction {
            return 0;
        }
        fingerprint(frame, row_bytes, self.width, &mut self.scratch);
        let prefer = if self.direction != 0 {
            self.direction
        } else {
            expected_direction
        };
        let Some(shift) = best_shift(&self.previous, &self.scratch, prefer) else {
            return 0;
        };
        if shift == 0 || (self.direction != 0 && shift.signum() != self.direction) {
            return 0;
        }

        let count = shift.unsigned_abs() as usize;
        let additional = count * stride;
        let max_bytes = (MAX_HEIGHT * stride).min(MAX_BYTES);
        let required = self.pixels.len() + additional;
        if required > max_bytes {
            return -1;
        }

        if self.pixels.capacity() < required {
            let capacity = (self.pixels.capacity() * 2).max(required).min(max_bytes);
            self.pixels.reserve_exact(capacity - self.pixels.len());
        }

        if shift > 0 {
            let offset = (self.frame_height - count) * row_bytes;
            append_rows(&mut self.pixels, &frame[offset..], row_bytes, stride);
        } else {
            if !self.reversed {
                reverse_rows(&mut self.pixels, stride);
                self.reversed = true;
            }
            for row in frame[..count * row_bytes].chunks_exact(row_bytes).rev() {
                self.pixels.extend_from_slice(&row[..stride]);
            }
        }
        self.direction = shift.signum();
        std::mem::swap(&mut self.previous, &mut self.scratch);
        count as i32
    }

    pub fn pixels(&self) -> &[u8] {
        &self.pixels
    }
    pub fn reversed(&self) -> bool {
        self.reversed
    }

    pub fn into_pixels(mut self) -> Vec<u8> {
        if self.reversed {
            reverse_rows(&mut self.pixels, self.width * 4);
        }
        self.pixels
    }
}

fn append_rows(output: &mut Vec<u8>, source: &[u8], row_bytes: usize, stride: usize) {
    if row_bytes == stride {
        output.extend_from_slice(source);
    } else {
        output.reserve(source.len() / row_bytes * stride);
        for row in source.chunks_exact(row_bytes) {
            output.extend_from_slice(&row[..stride]);
        }
    }
}

fn fingerprint(frame: &[u8], row_bytes: usize, width: usize, rows: &mut Vec<Row>) {
    let offsets: [usize; WIDTH_SAMPLES] =
        std::array::from_fn(|i| (i + 1) * width / (WIDTH_SAMPLES + 1) * 4);
    rows.clear();
    rows.extend(frame.chunks_exact(row_bytes).map(|row| {
        std::array::from_fn(|i| {
            let px = offsets[i];
            ((u16::from(row[px]) * 2 + u16::from(row[px + 1]) * 5 + u16::from(row[px + 2])) / 8)
                as u8
        })
    }));
}

fn best_shift(old: &[Row], new: &[Row], preferred: i32) -> Option<i32> {
    let height = old.len() as i32;
    let max_shift = height * 2 / 3;
    let mut best = (f32::INFINITY, 0);
    let mut runner_up = f32::INFINITY;
    let unchanged = distance(old, new, 0);
    if unchanged <= 0.45 {
        return Some(0);
    }

    for shift in -max_shift..=max_shift {
        if shift.abs() < 2 || (preferred != 0 && shift.signum() != preferred) {
            continue;
        }
        let score = distance(old, new, shift);
        if score < best.0 {
            runner_up = best.0;
            best = (score, shift);
        } else {
            runner_up = runner_up.min(score);
        }
    }
    (best.0 <= 4.0 && best.0 < unchanged * 0.64 && runner_up - best.0 > 0.32).then_some(best.1)
}

fn distance(old: &[Row], new: &[Row], shift: i32) -> f32 {
    let from = shift.max(0) as usize;
    let to = (-shift).max(0) as usize;
    let overlap = old.len() - shift.unsigned_abs() as usize;
    // Ignore the outer eighth of the overlap to tolerate small sticky bars.
    let margin = overlap / 8;
    let span = overlap - 2 * margin;
    let samples = span.min(48);
    let sum: u32 = (0..samples)
        .map(|i| {
            let y = margin + i * span / samples;
            old[from + y]
                .iter()
                .zip(new[to + y])
                .map(|(a, b)| u32::from(a.abs_diff(b)))
                .sum::<u32>()
        })
        .sum();
    sum as f32 / (samples * WIDTH_SAMPLES) as f32
}

fn reverse_rows(pixels: &mut [u8], stride: usize) {
    let middle = pixels.len() / stride / 2 * stride;
    let (first, second) = pixels.split_at_mut(middle);
    for (top, bottom) in first
        .chunks_exact_mut(stride)
        .zip(second.rchunks_exact_mut(stride))
    {
        top.swap_with_slice(bottom);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_frame(start: usize, height: usize) -> Vec<u8> {
        (start..start + height)
            .flat_map(|y| {
                (0..48).flat_map(move |x| {
                    let v = ((y * y * 17 + x * y * 3 + x * 29) % 251) as u8;
                    [v, v, v, 255]
                })
            })
            .collect()
    }

    #[test]
    fn stitches_forward_and_reverse_and_ignores_duplicate() {
        let a = test_frame(0, 100);
        let b = test_frame(26, 100);
        let c = test_frame(57, 100);
        let expected = test_frame(0, 157);
        let mut down = Stitch::new(48, 100).unwrap();
        assert_eq!(down.push(&a, 48 * 4, 1), 100);
        assert_eq!(down.push(&a, 48 * 4, 1), 0);
        assert_eq!(down.push(&b, 48 * 4, 1), 26);
        assert_eq!(down.push(&c, 48 * 4, 1), 31);
        assert_eq!(down.into_pixels(), expected);

        let mut up = Stitch::new(48, 100).unwrap();
        assert_eq!(up.push(&c, 48 * 4, -1), 100);
        assert_eq!(up.push(&b, 48 * 4, -1), 31);
        assert_eq!(up.push(&a, 48 * 4, -1), 26);
        assert_eq!(up.into_pixels(), expected);
    }

    #[test]
    fn reads_padded_capture_buffers_without_leaking_padding_into_output() {
        let stride = 48 * 4;
        let padded_stride = stride + 64;
        let pad = |input: Vec<u8>| -> Vec<u8> {
            input
                .chunks_exact(stride)
                .flat_map(|row| row.iter().copied().chain(std::iter::repeat_n(255, 64)))
                .collect()
        };
        let mut stitch = Stitch::new(48, 100).unwrap();
        let first = pad(test_frame(23, 100));
        let second = pad(test_frame(0, 100));
        assert_eq!(stitch.push(&first, stride - 1, -1), 0);
        assert_eq!(stitch.push(&first, padded_stride, -1), 100);
        assert_eq!(stitch.push(&second, padded_stride, -1), 23);
        assert_eq!(stitch.into_pixels(), test_frame(0, 123));
    }

    #[test]
    fn refuses_ambiguous_blank_frames() {
        let mut stitch = Stitch::new(48, 100).unwrap();
        assert_eq!(stitch.push(&vec![40; 48 * 100 * 4], 48 * 4, 1), 100);
        assert_eq!(stitch.push(&vec![41; 48 * 100 * 4], 48 * 4, 1), 0);
        assert_eq!(stitch.height(), 100);
    }
}
