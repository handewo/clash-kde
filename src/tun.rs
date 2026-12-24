// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! What the TUN settings need of the text the user types.

use std::net::IpAddr;

/// The addresses typed to be left out of the TUN routes, and which of them
/// the core would refuse.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct RouteExcludeAddresses {
    /// Those that are an IPv4 or IPv6 CIDR block, as mihomo insists they are.
    pub addresses: Vec<String>,
    /// The others, in the order they were typed.
    pub invalid: Vec<String>,
}

impl RouteExcludeAddresses {
    /// As the JSON object the interface reads: `{"addresses": […], "invalid": […]}`.
    #[must_use]
    pub fn to_json(&self) -> String {
        // A list of strings always serializes; what was typed may hold quotes
        // and other characters JSON writes escaped.
        format!(
            r#"{{"addresses":{},"invalid":{}}}"#,
            list_json(&self.addresses),
            list_json(&self.invalid)
        )
    }
}

fn list_json(items: &[String]) -> String {
    serde_json::to_string(items).unwrap_or_else(|_| "[]".to_owned())
}

/// Splits `text` into the addresses to leave out of the routes. Commas,
/// semicolons and line breaks separate them, and what is around them is not
/// part of an address; nothing typed is no address.
#[must_use]
pub fn route_exclude_addresses(text: &str) -> RouteExcludeAddresses {
    let mut parsed = RouteExcludeAddresses::default();
    for item in text
        .split([',', ';', '\n', '\r'])
        .map(str::trim)
        .filter(|item| !item.is_empty())
    {
        if is_cidr(item) {
            parsed.addresses.push(item.to_owned());
        } else {
            parsed.invalid.push(item.to_owned());
        }
    }
    parsed
}

/// Whether `text` names a range of addresses the way the core reads it
/// (`route-exclude-address` is a list of CIDR blocks): an IP address, a slash
/// and the length of the range's prefix.
fn is_cidr(text: &str) -> bool {
    let Some((address, prefix)) = text.split_once('/') else {
        return false;
    };
    let Ok(address) = address.parse::<IpAddr>() else {
        return false;
    };
    let longest = if address.is_ipv4() { 32 } else { 128 };
    // Only digits, as the core reads them: no sign, and no leading zero
    // before another one (`/0` is the whole of an address family).
    if prefix.is_empty()
        || !prefix.bytes().all(|byte| byte.is_ascii_digit())
        || (prefix.len() > 1 && prefix.starts_with('0'))
    {
        return false;
    }
    prefix.parse::<u8>().is_ok_and(|prefix| prefix <= longest)
}

#[cfg(test)]
mod tests {
    use super::{RouteExcludeAddresses, route_exclude_addresses};

    fn list(items: &[&str]) -> Vec<String> {
        items.iter().map(|item| (*item).to_owned()).collect()
    }

    #[test]
    fn addresses_are_split_and_kept_as_typed() {
        assert_eq!(
            route_exclude_addresses("192.168.0.0/16, fd00::/8;10.0.0.0/8\n 2001:db8::/32\r\n::1/128"),
            RouteExcludeAddresses {
                addresses: list(&["192.168.0.0/16", "fd00::/8", "10.0.0.0/8", "2001:db8::/32", "::1/128"]),
                invalid: Vec::new(),
            }
        );
    }

    #[test]
    fn nothing_typed_is_no_address() {
        assert_eq!(route_exclude_addresses(""), RouteExcludeAddresses::default());
        assert_eq!(route_exclude_addresses(" , \n;\t"), RouteExcludeAddresses::default());
        assert_eq!(
            RouteExcludeAddresses::default().to_json(),
            r#"{"addresses":[],"invalid":[]}"#
        );
    }

    #[test]
    fn what_the_core_would_refuse_is_told_apart() {
        // An address without the length of its prefix, a range that is too long, a number that is not one.
        assert_eq!(
            route_exclude_addresses(
                "192.168.0.0, fd00::/129, 10.0.0.0/33, /16, 1.2.3.4/x, 01.2.3.4/8, 1.2.3.4/+8, 1.2.3.4/016, 1.2.3.4/, localhost/8"
            ),
            RouteExcludeAddresses {
                addresses: Vec::new(),
                invalid: list(&[
                    "192.168.0.0",
                    "fd00::/129",
                    "10.0.0.0/33",
                    "/16",
                    "1.2.3.4/x",
                    "01.2.3.4/8",
                    "1.2.3.4/+8",
                    "1.2.3.4/016",
                    "1.2.3.4/",
                    "localhost/8",
                ]),
            }
        );
        assert_eq!(
            route_exclude_addresses("192.168.0.0/16, fd00::/129").to_json(),
            r#"{"addresses":["192.168.0.0/16"],"invalid":["fd00::/129"]}"#
        );
    }

    #[test]
    fn the_whole_of_both_address_families_is_a_range() {
        assert_eq!(
            route_exclude_addresses("0.0.0.0/0, 255.255.255.255/32, ::/0, ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff/128"),
            RouteExcludeAddresses {
                addresses: list(&[
                    "0.0.0.0/0",
                    "255.255.255.255/32",
                    "::/0",
                    "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff/128"
                ]),
                invalid: Vec::new(),
            }
        );
    }
}
