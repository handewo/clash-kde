// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Self-contained QR Code encoder (Byte mode, Error Correction Level L,
//! Versions 1–12, up to 367 UTF-8 bytes) rendering crisp inline SVG.

use anyhow::{Result, bail};
use std::fmt::Write as _;

/// Per-version parameters for ECC Level L (ISO/IEC 18004 Table 9):
/// `(version, total_data_codewords, ec_codewords_per_block, blocks_g1, data_g1, blocks_g2, data_g2)`.
struct VersionSpec {
    version: usize,
    total_data: usize,
    ec_per_block: usize,
    g1_blocks: usize,
    g1_data: usize,
    g2_blocks: usize,
    g2_data: usize,
    alignment: &'static [usize],
}

const VERSIONS: &[VersionSpec] = &[
    VersionSpec {
        version: 1,
        total_data: 19,
        ec_per_block: 7,
        g1_blocks: 1,
        g1_data: 19,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[],
    },
    VersionSpec {
        version: 2,
        total_data: 34,
        ec_per_block: 10,
        g1_blocks: 1,
        g1_data: 34,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 18],
    },
    VersionSpec {
        version: 3,
        total_data: 55,
        ec_per_block: 15,
        g1_blocks: 1,
        g1_data: 55,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 22],
    },
    VersionSpec {
        version: 4,
        total_data: 80,
        ec_per_block: 20,
        g1_blocks: 1,
        g1_data: 80,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 26],
    },
    VersionSpec {
        version: 5,
        total_data: 108,
        ec_per_block: 26,
        g1_blocks: 1,
        g1_data: 108,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 30],
    },
    VersionSpec {
        version: 6,
        total_data: 136,
        ec_per_block: 18,
        g1_blocks: 2,
        g1_data: 68,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 34],
    },
    VersionSpec {
        version: 7,
        total_data: 156,
        ec_per_block: 20,
        g1_blocks: 2,
        g1_data: 78,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 22, 38],
    },
    VersionSpec {
        version: 8,
        total_data: 194,
        ec_per_block: 24,
        g1_blocks: 2,
        g1_data: 97,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 24, 42],
    },
    VersionSpec {
        version: 9,
        total_data: 232,
        ec_per_block: 30,
        g1_blocks: 2,
        g1_data: 116,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 26, 46],
    },
    VersionSpec {
        version: 10,
        total_data: 274,
        ec_per_block: 18,
        g1_blocks: 2,
        g1_data: 68,
        g2_blocks: 2,
        g2_data: 69,
        alignment: &[6, 28, 50],
    },
    VersionSpec {
        version: 11,
        total_data: 324,
        ec_per_block: 20,
        g1_blocks: 4,
        g1_data: 81,
        g2_blocks: 0,
        g2_data: 0,
        alignment: &[6, 30, 54],
    },
    VersionSpec {
        version: 12,
        total_data: 370,
        ec_per_block: 24,
        g1_blocks: 2,
        g1_data: 92,
        g2_blocks: 2,
        g2_data: 93,
        alignment: &[6, 32, 58],
    },
];

/// Encodes `content` as a QR code and returns a standalone SVG string.
pub fn encode_svg(content: &str) -> Result<String> {
    let (size, modules) = encode_matrix(content.as_bytes())?;
    let quiet = 4usize;
    let total = size + quiet * 2;
    let mut svg = String::with_capacity(size * size * 2);
    let _ = write!(
        svg,
        "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {total} {total}\" shape-rendering=\"crispEdges\">\
         <rect width=\"{total}\" height=\"{total}\" fill=\"#ffffff\"/><path fill=\"#000000\" d=\""
    );
    for y in 0..size {
        let mut x = 0;
        while x < size {
            if modules[y * size + x] {
                let start = x;
                while x < size && modules[y * size + x] {
                    x += 1;
                }
                let run = x - start;
                let _ = write!(svg, "M{},{}h{}v1h-{}z", start + quiet, y + quiet, run, run);
            } else {
                x += 1;
            }
        }
    }
    svg.push_str("\"/></svg>");
    Ok(svg)
}

/// Encodes `payload` into a square boolean matrix (`true` = dark module).
pub fn encode_matrix(payload: &[u8]) -> Result<(usize, Vec<bool>)> {
    if payload.is_empty() {
        bail!("QR content cannot be empty");
    }
    let spec = VERSIONS
        .iter()
        .find(|v| {
            let count_bits = if v.version <= 9 { 8 } else { 16 };
            let header_bits = 4 + count_bits;
            (header_bits + payload.len() * 8).div_ceil(8) <= v.total_data
        })
        .ok_or_else(|| anyhow::anyhow!("QR content is too long ({} bytes, max 367)", payload.len()))?;

    let data_codewords = build_data_codewords(payload, spec);
    let full_codewords = interleave_with_ec(&data_codewords, spec);

    let size = spec.version * 4 + 17;
    let mut modules = vec![false; size * size];
    let mut is_function = vec![false; size * size];

    place_function_patterns(size, spec, &mut modules, &mut is_function);
    place_data_bits(size, &full_codewords, &mut modules, &is_function);

    // Choose the mask (0..=7) with the lowest ISO penalty score.
    let mut best_mask = 0usize;
    let mut best_score = u32::MAX;
    let mut best_grid = modules.clone();
    for mask in 0..8 {
        let mut candidate = modules.clone();
        apply_mask(size, mask, &mut candidate, &is_function);
        write_format_bits(size, mask, &mut candidate);
        if spec.version >= 7 {
            write_version_bits(size, spec.version, &mut candidate);
        }
        let score = penalty_score(size, &candidate);
        if score < best_score {
            best_score = score;
            best_mask = mask;
            best_grid = candidate;
        }
    }
    let _ = best_mask;
    Ok((size, best_grid))
}

fn build_data_codewords(payload: &[u8], spec: &VersionSpec) -> Vec<u8> {
    let mut bits: Vec<bool> = Vec::with_capacity(spec.total_data * 8);
    // Byte mode indicator: 0100
    push_bits(&mut bits, 0b0100, 4);
    let count_bits = if spec.version <= 9 { 8 } else { 16 };
    push_bits(&mut bits, payload.len() as u32, count_bits);
    for &b in payload {
        push_bits(&mut bits, u32::from(b), 8);
    }
    let max_bits = spec.total_data * 8;
    let terminator = (max_bits - bits.len()).min(4);
    push_bits(&mut bits, 0, terminator);
    while !bits.len().is_multiple_of(8) {
        bits.push(false);
    }
    let mut codewords = Vec::with_capacity(spec.total_data);
    for chunk in bits.as_chunks::<8>().0 {
        let mut byte = 0u8;
        for &bit in chunk {
            byte = (byte << 1) | u8::from(bit);
        }
        codewords.push(byte);
    }
    let pad = [0xECu8, 0x11u8];
    let mut pad_idx = 0;
    while codewords.len() < spec.total_data {
        codewords.push(pad[pad_idx & 1]);
        pad_idx += 1;
    }
    codewords
}

fn push_bits(out: &mut Vec<bool>, val: u32, len: usize) {
    for shift in (0..len).rev() {
        out.push(((val >> shift) & 1) != 0);
    }
}

fn interleave_with_ec(data: &[u8], spec: &VersionSpec) -> Vec<u8> {
    let generator = rs_generator(spec.ec_per_block);
    let mut blocks: Vec<&[u8]> = Vec::with_capacity(spec.g1_blocks + spec.g2_blocks);
    let mut ec_blocks: Vec<Vec<u8>> = Vec::with_capacity(spec.g1_blocks + spec.g2_blocks);
    let mut offset = 0;

    for _ in 0..spec.g1_blocks {
        let slice = &data[offset..offset + spec.g1_data];
        offset += spec.g1_data;
        ec_blocks.push(rs_remainder(slice, &generator));
        blocks.push(slice);
    }
    for _ in 0..spec.g2_blocks {
        let slice = &data[offset..offset + spec.g2_data];
        offset += spec.g2_data;
        ec_blocks.push(rs_remainder(slice, &generator));
        blocks.push(slice);
    }

    let max_data = spec.g1_data.max(spec.g2_data);
    let mut result = Vec::with_capacity(spec.total_data + (spec.g1_blocks + spec.g2_blocks) * spec.ec_per_block);
    for i in 0..max_data {
        for block in &blocks {
            if let Some(&b) = block.get(i) {
                result.push(b);
            }
        }
    }
    for i in 0..spec.ec_per_block {
        for ec in &ec_blocks {
            if let Some(&b) = ec.get(i) {
                result.push(b);
            }
        }
    }
    result
}

const fn gf_mul(mut a: u8, mut b: u8) -> u8 {
    let mut out = 0u8;
    let mut i = 0;
    while i < 8 {
        if (b & 1) != 0 {
            out ^= a;
        }
        let carry = (a & 0x80) != 0;
        a <<= 1;
        if carry {
            a ^= 0x1D;
        }
        b >>= 1;
        i += 1;
    }
    out
}

fn rs_generator(degree: usize) -> Vec<u8> {
    let mut poly = vec![0u8; degree];
    if let Some(last) = poly.last_mut() {
        *last = 1;
    }
    let mut root = 1u8;
    for _ in 0..degree {
        for j in 0..degree {
            let next = if j + 1 < degree { poly[j + 1] } else { 0 };
            poly[j] = gf_mul(poly[j], root) ^ next;
        }
        root = gf_mul(root, 0x02);
    }
    poly
}

fn rs_remainder(data: &[u8], generator: &[u8]) -> Vec<u8> {
    let degree = generator.len();
    let mut rem = vec![0u8; degree];
    for &byte in data {
        let factor = byte ^ rem[0];
        rem.rotate_left(1);
        if let Some(last) = rem.last_mut() {
            *last = 0;
        }
        for (r, &g) in rem.iter_mut().zip(generator.iter()) {
            *r ^= gf_mul(g, factor);
        }
    }
    rem
}

const fn set_fn(size: usize, x: usize, y: usize, dark: bool, modules: &mut [bool], is_function: &mut [bool]) {
    let idx = y * size + x;
    modules[idx] = dark;
    is_function[idx] = true;
}

fn place_finder(size: usize, ox: usize, oy: usize, modules: &mut [bool], is_function: &mut [bool]) {
    for dy in -1isize..=7 {
        for dx in -1isize..=7 {
            let x = ox as isize + dx;
            let y = oy as isize + dy;
            if x < 0 || y < 0 || x >= size as isize || y >= size as isize {
                continue;
            }
            let dark = (0..=6).contains(&dx)
                && (0..=6).contains(&dy)
                && (dx == 0 || dx == 6 || dy == 0 || dy == 6 || ((2..=4).contains(&dx) && (2..=4).contains(&dy)));
            set_fn(size, x as usize, y as usize, dark, modules, is_function);
        }
    }
}

fn place_alignment(size: usize, cx: usize, cy: usize, modules: &mut [bool], is_function: &mut [bool]) {
    for dy in -2isize..=2 {
        for dx in -2isize..=2 {
            let dark = dx.abs().max(dy.abs()) != 1;
            set_fn(
                size,
                (cx as isize + dx) as usize,
                (cy as isize + dy) as usize,
                dark,
                modules,
                is_function,
            );
        }
    }
}

fn place_function_patterns(size: usize, spec: &VersionSpec, modules: &mut [bool], is_function: &mut [bool]) {
    // Timing patterns
    for i in 0..size {
        set_fn(size, 6, i, i.is_multiple_of(2), modules, is_function);
        set_fn(size, i, 6, i.is_multiple_of(2), modules, is_function);
    }

    // Finder patterns + separators
    place_finder(size, 0, 0, modules, is_function);
    place_finder(size, size - 7, 0, modules, is_function);
    place_finder(size, 0, size - 7, modules, is_function);

    // Alignment patterns
    let coords = spec.alignment;
    for (iy, &cy) in coords.iter().enumerate() {
        for (ix, &cx) in coords.iter().enumerate() {
            let in_finder =
                (ix == 0 && iy == 0) || (ix == 0 && iy + 1 == coords.len()) || (ix + 1 == coords.len() && iy == 0);
            if !in_finder {
                place_alignment(size, cx, cy, modules, is_function);
            }
        }
    }

    // Reserve format information areas (plus dark module)
    for i in 0..9 {
        if i != 6 {
            set_fn(size, 8, i, false, modules, is_function);
            set_fn(size, i, 8, false, modules, is_function);
        }
    }
    for i in 0..8 {
        set_fn(size, size - 1 - i, 8, false, modules, is_function);
        set_fn(size, 8, size - 1 - i, false, modules, is_function);
    }
    set_fn(size, 8, size - 8, true, modules, is_function);

    // Reserve version info areas for v >= 7
    if spec.version >= 7 {
        for i in 0..6 {
            for j in 0..3 {
                set_fn(size, size - 11 + j, i, false, modules, is_function);
                set_fn(size, i, size - 11 + j, false, modules, is_function);
            }
        }
    }
}

fn place_data_bits(size: usize, codewords: &[u8], modules: &mut [bool], is_function: &[bool]) {
    let mut bit_idx = 0usize;
    let total_bits = codewords.len() * 8;
    let mut upward = true;
    let mut right = size as isize - 1;

    while right >= 1 {
        if right == 6 {
            right -= 1;
        }
        for step in 0..size {
            let y = if upward { size - 1 - step } else { step };
            for dx in 0..2 {
                let x = (right - dx) as usize;
                let idx = y * size + x;
                if !is_function[idx] {
                    let dark = if bit_idx < total_bits {
                        ((codewords[bit_idx >> 3] >> (7 - (bit_idx & 7))) & 1) != 0
                    } else {
                        false
                    };
                    modules[idx] = dark;
                    bit_idx += 1;
                }
            }
        }
        upward = !upward;
        right -= 2;
    }
}

const fn mask_bit(mask: usize, x: usize, y: usize) -> bool {
    match mask {
        0 => (x + y).is_multiple_of(2),
        1 => y.is_multiple_of(2),
        2 => x.is_multiple_of(3),
        3 => (x + y).is_multiple_of(3),
        4 => ((y / 2) + (x / 3)).is_multiple_of(2),
        5 => ((x * y) % 2) + ((x * y) % 3) == 0,
        6 => (((x * y) % 2) + ((x * y) % 3)).is_multiple_of(2),
        _ => (((x + y) % 2) + ((x * y) % 3)).is_multiple_of(2),
    }
}

fn apply_mask(size: usize, mask: usize, modules: &mut [bool], is_function: &[bool]) {
    for y in 0..size {
        for x in 0..size {
            let idx = y * size + x;
            if !is_function[idx] && mask_bit(mask, x, y) {
                modules[idx] = !modules[idx];
            }
        }
    }
}

fn write_format_bits(size: usize, mask: usize, modules: &mut [bool]) {
    // Level L indicator = 01
    let data = (0b01u32 << 3) | (mask as u32);
    let mut rem = data;
    for _ in 0..10 {
        rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    }
    let bits = ((data << 10) | rem) ^ 0x5412;

    for i in 0..6 {
        modules[i * size + 8] = ((bits >> i) & 1) != 0;
    }
    modules[7 * size + 8] = ((bits >> 6) & 1) != 0;
    modules[8 * size + 8] = ((bits >> 7) & 1) != 0;
    modules[8 * size + 7] = ((bits >> 8) & 1) != 0;
    for i in 9..15 {
        modules[8 * size + (14 - i)] = ((bits >> i) & 1) != 0;
    }

    for i in 0..8 {
        modules[8 * size + (size - 1 - i)] = ((bits >> i) & 1) != 0;
    }
    for i in 8..15 {
        modules[(size - 15 + i) * size + 8] = ((bits >> i) & 1) != 0;
    }
    modules[(size - 8) * size + 8] = true;
}

fn write_version_bits(size: usize, version: usize, modules: &mut [bool]) {
    let mut rem = version as u32;
    for _ in 0..12 {
        rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
    }
    let bits = ((version as u32) << 12) | rem;
    for i in 0..18 {
        let dark = ((bits >> i) & 1) != 0;
        let a = size - 11 + (i % 3);
        let b = i / 3;
        modules[b * size + a] = dark;
        modules[a * size + b] = dark;
    }
}

fn penalty_score(size: usize, modules: &[bool]) -> u32 {
    let mut score = 0u32;
    // Rule 1: adjacent runs of 5+ identical modules (rows & cols)
    for y in 0..size {
        let mut run = 1u32;
        for x in 1..size {
            if modules[y * size + x] == modules[y * size + x - 1] {
                run += 1;
                if run == 5 {
                    score += 3;
                } else if run > 5 {
                    score += 1;
                }
            } else {
                run = 1;
            }
        }
    }
    for x in 0..size {
        let mut run = 1u32;
        for y in 1..size {
            if modules[y * size + x] == modules[(y - 1) * size + x] {
                run += 1;
                if run == 5 {
                    score += 3;
                } else if run > 5 {
                    score += 1;
                }
            } else {
                run = 1;
            }
        }
    }
    // Rule 2: 2x2 solid blocks
    for y in 0..size - 1 {
        for x in 0..size - 1 {
            let c = modules[y * size + x];
            if c == modules[y * size + x + 1]
                && c == modules[(y + 1) * size + x]
                && c == modules[(y + 1) * size + x + 1]
            {
                score += 3;
            }
        }
    }
    score
}

#[cfg(test)]
#[allow(clippy::expect_used)]
mod tests {
    use super::{encode_matrix, encode_svg};

    #[test]
    fn encodes_short_url_into_version_2_matrix_with_valid_finders() {
        let (size, grid) = encode_matrix(b"https://example.com/sub").expect("QR encodes");
        assert_eq!(size, 25); // Version 2 (23 bytes > v1's 17 byte capacity)
        assert_eq!(grid.len(), size * size);
        // Top-left finder corners and center must be dark.
        assert!(grid[0]);
        assert!(grid[6]);
        assert!(grid[3 * size + 3]);
        // Separator around top-left finder must be light.
        assert!(!grid[7]);
        assert!(!grid[7 * size]);
    }

    #[test]
    fn encodes_svg_with_quiet_zone_and_scales_to_higher_versions() {
        let long_url = format!(
            "https://sub.example.com/api/v1/client/subscribe?token={}",
            "a".repeat(120)
        );
        let svg = encode_svg(&long_url).expect("long subscription URL encodes");
        assert!(svg.starts_with("<svg "));
        assert!(svg.ends_with("</svg>"));
        assert!(svg.contains("fill=\"#000000\""));
    }

    #[test]
    fn rejects_empty_and_oversized_inputs() {
        assert!(encode_svg("").is_err());
        assert!(encode_svg(&"x".repeat(400)).is_err());
    }
}
