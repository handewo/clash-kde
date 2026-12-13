// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The icons compiled into the executable, rasterized from the SVG masters
//! under `assets/icons/` by `scripts/gen-icons.py`.

use std::sync::OnceLock;

/// The tray icon at its normal size.
const TRAY_22: &[u8] = include_bytes!("../../../assets/icons/tray-22.png");
/// The tray icon at twice its normal size, for high-density panels.
const TRAY_44: &[u8] = include_bytes!("../../../assets/icons/tray-44.png");
/// The application icon, for the window when no icon theme provides one.
const APPLICATION_256: &[u8] = include_bytes!("../../../assets/icons/clash-kde-256.png");

/// Status badge colours (RGBA) overlaid on the bottom-right corner of the tray
/// icon when the system proxy or TUN mode is active.
const SYSPROXY_BADGE: [u8; 4] = [0x29, 0xB6, 0xF6, 0xFF];
const TUN_BADGE: [u8; 4] = [0x4C, 0xAF, 0x50, 0xFF];
const BADGE_BORDER: [u8; 4] = [0x1B, 0x1E, 0x20, 0xFF];

static ICONS: OnceLock<Icons> = OnceLock::new();

/// The decoded icons. Decoded once, on first use.
pub fn icons() -> &'static Icons {
    ICONS.get_or_init(Icons::load)
}

/// Icons in the forms their consumers need.
pub struct Icons {
    /// ARGB32 pixels for the default StatusNotifierItem.
    pub tray: Vec<ksni::Icon>,
    /// ARGB32 pixels when the system proxy is enabled.
    pub tray_sysproxy: Vec<ksni::Icon>,
    /// ARGB32 pixels when TUN mode is enabled.
    pub tray_tun: Vec<ksni::Icon>,
    /// The application icon as PNG, for `QGuiApplication::setWindowIcon`.
    pub application_png: &'static [u8],
}

impl Icons {
    fn load() -> Self {
        // A decode failure would mean a broken build; an empty list then shows
        // the tray host's generic icon instead of taking the tray down.
        let sources = [TRAY_22, TRAY_44];
        let tray = sources.into_iter().filter_map(decode_argb32).collect();
        let tray_sysproxy = sources
            .into_iter()
            .filter_map(|png| decode_argb32_with_badge(png, SYSPROXY_BADGE))
            .collect();
        let tray_tun = sources
            .into_iter()
            .filter_map(|png| decode_argb32_with_badge(png, TUN_BADGE))
            .collect();
        Self {
            tray,
            tray_sysproxy,
            tray_tun,
            application_png: APPLICATION_256,
        }
    }
}

/// Turns encoded image bytes (PNG, ICO, …) into the ARGB32 pixels the tray API
/// expects.
#[must_use]
pub fn decode_argb32(bytes: &[u8]) -> Option<ksni::Icon> {
    let image = image::load_from_memory(bytes).ok()?.to_rgba8();
    Some(rgba_to_argb32(&image))
}

fn decode_argb32_with_badge(bytes: &[u8], colour: [u8; 4]) -> Option<ksni::Icon> {
    let mut image = image::load_from_memory(bytes).ok()?.to_rgba8();
    let (width, height) = image.dimensions();
    let diameter = (width.min(height) / 3).max(6);
    let radius = (diameter / 2) as i32;
    let cx = width as i32 - radius - 1;
    let cy = height as i32 - radius - 1;
    let outer_r2 = (radius + 1) * (radius + 1);
    let inner_r2 = (radius - 1).max(1) * (radius - 1).max(1);

    for y in (cy - radius - 1).max(0)..=(cy + radius + 1).min(height as i32 - 1) {
        for x in (cx - radius - 1).max(0)..=(cx + radius + 1).min(width as i32 - 1) {
            let dx = x - cx;
            let dy = y - cy;
            let dist2 = dx * dx + dy * dy;
            if dist2 <= inner_r2 {
                image.put_pixel(x as u32, y as u32, image::Rgba(colour));
            } else if dist2 <= outer_r2 {
                image.put_pixel(x as u32, y as u32, image::Rgba(BADGE_BORDER));
            }
        }
    }
    Some(rgba_to_argb32(&image))
}

fn rgba_to_argb32(image: &image::RgbaImage) -> ksni::Icon {
    let (width, height) = image.dimensions();
    let data: Vec<u8> = image
        .pixels()
        .flat_map(|pixel| [pixel.0[3], pixel.0[0], pixel.0[1], pixel.0[2]])
        .collect();
    ksni::Icon {
        width: width as i32,
        height: height as i32,
        data,
    }
}

#[cfg(test)]
mod tests {
    use super::{TRAY_22, TRAY_44, decode_argb32, icons};

    #[test]
    fn the_embedded_icons_decode_to_argb32() {
        for (png, size) in [(TRAY_22, 22), (TRAY_44, 44)] {
            let icon = decode_argb32(png).expect("the embedded PNG decodes");
            assert_eq!((icon.width, icon.height), (size, size));
            assert_eq!(icon.data.len(), size as usize * size as usize * 4);
        }
    }

    #[test]
    fn state_variants_have_both_densities_and_differ_from_common() {
        let loaded = icons();
        assert_eq!(loaded.tray.len(), 2);
        assert_eq!(loaded.tray_sysproxy.len(), 2);
        assert_eq!(loaded.tray_tun.len(), 2);
        assert_ne!(loaded.tray[0].data, loaded.tray_sysproxy[0].data);
        assert_ne!(loaded.tray[0].data, loaded.tray_tun[0].data);
        assert_ne!(loaded.tray_sysproxy[0].data, loaded.tray_tun[0].data);
    }
}
