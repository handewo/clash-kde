// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The shapes particular to the command layer. From the type definitions of
//! Clash Verge Rev's `src-tauri/src/ipc.rs`; the command builder that lived
//! there is not needed without Tauri.

use network_interface::NetworkInterface;

/// YAML travels as JSON: the UI never sees a YAML document from a command.
#[derive(serde::Serialize, serde::Deserialize)]
#[serde(transparent)]
pub struct YamlMapping(pub serde_yaml_ng::Mapping);

#[derive(serde::Serialize, serde::Deserialize)]
#[serde(transparent)]
pub struct YamlValue(pub serde_yaml_ng::Value);

#[derive(serde::Serialize)]
pub struct WebDavFile {
    pub href: String,
    pub last_modified: chrono::DateTime<chrono::Utc>,
}

impl From<reqwest_dav::list_cmd::ListFile> for WebDavFile {
    fn from(file: reqwest_dav::list_cmd::ListFile) -> Self {
        Self {
            href: file.href,
            last_modified: file.last_modified,
        }
    }
}

#[derive(serde::Serialize)]
pub struct NetworkInterfaceView {
    pub name: String,
    pub addr: Vec<InterfaceAddress>,
    pub mac_addr: Option<String>,
}

#[derive(serde::Serialize, serde::Deserialize)]
pub enum InterfaceAddress {
    V4(IpAddress),
    V6(IpAddress),
}

#[derive(serde::Serialize, serde::Deserialize)]
pub struct IpAddress {
    pub ip: String,
}

impl From<NetworkInterface> for NetworkInterfaceView {
    fn from(interface: NetworkInterface) -> Self {
        Self {
            name: interface.name,
            addr: interface
                .addr
                .into_iter()
                .map(|address| match address {
                    network_interface::Addr::V4(address) => InterfaceAddress::V4(IpAddress {
                        ip: address.ip.to_string(),
                    }),
                    network_interface::Addr::V6(address) => InterfaceAddress::V6(IpAddress {
                        ip: address.ip.to_string(),
                    }),
                })
                .collect(),
            mac_addr: interface.mac_addr,
        }
    }
}

/// A JSON value, as a command's argument or result.
#[derive(serde::Serialize, serde::Deserialize)]
#[serde(untagged)]
pub enum JsonValue {
    Null(()),
    Bool(bool),
    Number(f64),
    String(String),
    Array(Vec<Self>),
    Object(std::collections::HashMap<String, Self>),
}
