// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The GeoData the core keeps beside its configuration: GeoIP, GeoSite, the
//! MMDB and the ASN database.
//!
//! The core updates them when it is asked to, but only those the running
//! configuration has loaded, and it opens each one when it first needs it.
//! Asked to update with a file missing, it answers "updated" having
//! downloaded nothing when no rule loaded a database, and it exits when its
//! update comes to open a file that is gone. So before the core is asked,
//! every database the application ships that is missing from the data
//! directory is brought back from the release the bundled copies come from
//! (`scripts/fetch-runtime.sh`).

use anyhow::{Context as _, Result, anyhow};
use clash_verge_logging::{Type, logging};
use std::{fs::File, future::Future, io::Write as _, path::Path};

use crate::utils::network::{NetworkManager, ProxyType};

/// The release the bundled copies come from, which is also where the core
/// downloads from.
const RELEASE: &str = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest";

/// A database through a proxy that is not there fails at once; one that is
/// there and slow needs this long for the largest of them.
const DOWNLOAD_TIMEOUT_SECS: u64 = 180;

/// Well above any real database (the largest is 17 MB), low enough that a
/// wrong response cannot exhaust memory.
const MAX_DATABASE_BYTES: usize = 64 * 1024 * 1024;

#[derive(Clone, Copy)]
enum Kind {
    /// A MaxMind database: the marker before its metadata is in every one.
    Mmdb,
    /// A protobuf file of records, each one message in its first field.
    Records,
}

#[derive(Clone, Copy)]
struct Database {
    /// Its name in the data directory.
    file: &'static str,
    /// Its name in the release.
    release_file: &'static str,
    kind: Kind,
}

impl Database {
    fn url(self) -> String {
        format!("{RELEASE}/{}", self.release_file)
    }
}

/// The databases the application ships, each with the file of the release it
/// is taken from, as `scripts/fetch-runtime.sh` takes it.
const DATABASES: [Database; 4] = [
    Database {
        file: "Country.mmdb",
        release_file: "country.mmdb",
        kind: Kind::Mmdb,
    },
    Database {
        file: "ASN.mmdb",
        release_file: "GeoLite2-ASN.mmdb",
        kind: Kind::Mmdb,
    },
    Database {
        file: "geoip.dat",
        release_file: "geoip.dat",
        kind: Kind::Records,
    },
    Database {
        file: "geosite.dat",
        release_file: "geosite.dat",
        kind: Kind::Records,
    },
];

/// The databases the application ships, by the names they have in the data
/// directory, where [`crate::utils::init::init_resources`] copies them.
pub(crate) const SHIPPED: [&str; DATABASES.len()] = [
    DATABASES[0].file,
    DATABASES[1].file,
    DATABASES[2].file,
    DATABASES[3].file,
];

/// Brings back, from the release, every shipped database that is missing
/// from the data directory, and says which.
pub(crate) async fn restore_missing() -> Result<Vec<&'static str>> {
    // Two updates must not write the same files at once.
    static RESTORE_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

    let _serialized = RESTORE_LOCK.lock().await;
    let app_dir = crate::utils::dirs::app_home_dir()?;
    let restored = restore_missing_with(&app_dir, |database, proxy| async move {
        NetworkManager::new()
            .get_bytes(&database.url(), proxy, Some(DOWNLOAD_TIMEOUT_SECS), MAX_DATABASE_BYTES)
            .await
    })
    .await?;
    for file in &restored {
        logging!(info, Type::Core, "GeoData: brought back {file} from {RELEASE}");
    }
    Ok(restored)
}

/// Brings back every shipped database that is missing from `app_dir`, with
/// `fetch` to download one through a proxy.
async fn restore_missing_with<F, Fut>(app_dir: &Path, mut fetch: F) -> Result<Vec<&'static str>>
where
    F: FnMut(Database, ProxyType) -> Fut,
    Fut: Future<Output = Result<Vec<u8>>>,
{
    let mut restored = Vec::new();
    let mut reached = None;
    for database in DATABASES {
        if !is_missing(&app_dir.join(database.file))? {
            continue;
        }
        let (bytes, proxy) = download(database, reached, &mut fetch).await?;
        install(app_dir, database.file, &bytes)?;
        reached = Some(proxy);
        restored.push(database.file);
    }
    Ok(restored)
}

/// Whether the database has to be brought back: it is not there, or a
/// write that failed left it empty.
fn is_missing(path: &Path) -> Result<bool> {
    match std::fs::metadata(path) {
        Ok(metadata) => Ok(metadata.len() == 0),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(true),
        Err(error) => Err(error).with_context(|| format!("failed to look for {}", path.display())),
    }
}

/// Downloads one database through the first proxy that gives it, trying the
/// one that reached the release for the database before first.
async fn download<F, Fut>(database: Database, reached: Option<ProxyType>, fetch: &mut F) -> Result<(Vec<u8>, ProxyType)>
where
    F: FnMut(Database, ProxyType) -> Fut,
    Fut: Future<Output = Result<Vec<u8>>>,
{
    let mut failure = None;
    for proxy in proxies_after(reached) {
        match fetch(database, proxy).await {
            Ok(bytes) if is_database(database.kind, &bytes) => return Ok((bytes, proxy)),
            Ok(_) => {
                failure = Some(anyhow!("{} from the release is not a GeoData database", database.file));
            }
            Err(error) => {
                failure = Some(error.context(format!("could not download {}", database.file)));
            }
        }
    }
    Err(failure.unwrap_or_else(|| anyhow!("could not download {}", database.file)))
}

/// The proxies to try for one download: the one that reached the release for
/// the database before, then the others in the order the core upgrade tries
/// them.
fn proxies_after(reached: Option<ProxyType>) -> [ProxyType; 3] {
    let mut order = [ProxyType::Localhost, ProxyType::System, ProxyType::None];
    if let Some(reached) = reached {
        order.sort_by_key(|proxy| *proxy != reached);
    }
    order
}

/// Puts the bytes at their place in `app_dir` through a file written beside
/// it and renamed over it, so that nothing ever sees half a database.
fn install(app_dir: &Path, file: &'static str, bytes: &[u8]) -> Result<()> {
    let staging = app_dir.join(format!(".{file}.download"));
    // The lock is held, so a file of that name is what an interrupted run left behind.
    let _ = std::fs::remove_file(&staging);
    let mut staged = File::options()
        .write(true)
        .create_new(true)
        .open(&staging)
        .with_context(|| format!("failed to create {}", staging.display()))?;
    let written = write(&mut staged, bytes);
    drop(staged);
    let published = written.and_then(|()| {
        std::fs::rename(&staging, app_dir.join(file)).with_context(|| format!("failed to put {file} in place"))
    });
    if published.is_err() {
        let _ = std::fs::remove_file(&staging);
    }
    published
}

fn write(file: &mut File, bytes: &[u8]) -> Result<()> {
    file.write_all(bytes).context("failed to write the GeoData database")?;
    file.sync_all().context("failed to save the GeoData database")
}

/// The bytes before the metadata of every MaxMind database.
const MMDB_MARKER: &[u8] = b"\xab\xcd\xefMaxMind.com";

/// Whether the bytes are a database of that kind, which an error page that
/// came with a success status is not.
fn is_database(kind: Kind, bytes: &[u8]) -> bool {
    match kind {
        Kind::Mmdb => bytes.windows(MMDB_MARKER.len()).any(|window| window == MMDB_MARKER),
        Kind::Records => is_record_list(bytes),
    }
}

/// Whether the bytes are a protobuf file of records, as `geoip.dat` and
/// `geosite.dat` are: the first field holding one message, again and again,
/// to the last byte.
fn is_record_list(bytes: &[u8]) -> bool {
    let mut rest = bytes;
    let mut records = 0;
    while !rest.is_empty() {
        let Some((field, _, after)) = length_delimited(rest) else {
            return false;
        };
        if field != 1 {
            return false;
        }
        rest = after;
        records += 1;
    }
    records > 0
}

/// Reads the length-delimited field at the start of a protobuf message: its
/// number, its bytes and what follows it.
fn length_delimited(bytes: &[u8]) -> Option<(u64, &[u8], &[u8])> {
    let (key, rest) = varint(bytes)?;
    if key & 7 != 2 {
        return None;
    }
    let (length, rest) = varint(rest)?;
    let length = usize::try_from(length).ok()?;
    let payload = rest.get(..length)?;
    Some((key >> 3, payload, &rest[length..]))
}

/// Reads the varint at the start of `bytes`: at most ten bytes of seven bits.
fn varint(bytes: &[u8]) -> Option<(u64, &[u8])> {
    let mut value = 0;
    for (index, byte) in bytes.iter().take(10).enumerate() {
        value |= u64::from(byte & 0x7f) << (7 * index);
        if byte & 0x80 == 0 {
            return Some((value, &bytes[index + 1..]));
        }
    }
    None
}

#[cfg(test)]
// A test stops at the first thing that is not as it expected.
#[allow(clippy::expect_used, clippy::panic)]
mod tests {
    use super::{
        DATABASES, Kind, MMDB_MARKER, SHIPPED, install, is_database, is_missing, is_record_list, proxies_after,
        restore_missing_with,
    };
    use Kind::{Mmdb, Records};
    use anyhow::Result;
    use std::{
        ffi::OsString,
        sync::{Arc, Mutex},
        time::{Duration, SystemTime},
    };
    use tempfile::TempDir;

    use crate::utils::network::ProxyType;

    /// A database of each kind, as the release would give it.
    fn sample(kind: Kind) -> Vec<u8> {
        match kind {
            Mmdb => [b"before the metadata ".as_slice(), MMDB_MARKER, b" the metadata"].concat(),
            Records => [
                b"\x0a\x02\x10\x01".as_slice(),
                [b"\x0a".as_slice(), &[2][..], b"\x10\x02"].concat().as_slice(),
            ]
            .concat(),
        }
    }

    /// The names in a folder, in order.
    fn names_in(dir: &std::path::Path) -> Result<Vec<OsString>> {
        let mut names = std::fs::read_dir(dir)?
            .map(|entry| Ok(entry?.file_name()))
            .collect::<Result<Vec<_>>>()?;
        names.sort();
        Ok(names)
    }

    /// What a download was asked for: the database and the proxy.
    type Calls = Arc<Mutex<Vec<(&'static str, ProxyType)>>>;

    /// A stand-in for the download: it answers at once, whatever the proxy, and notes what it was asked.
    fn fetcher(
        through: fn(Kind) -> Vec<u8>,
    ) -> (
        impl FnMut(super::Database, ProxyType) -> std::future::Ready<Result<Vec<u8>>>,
        Calls,
    ) {
        let calls: Calls = Arc::new(Mutex::new(Vec::new()));
        let recorded = Arc::clone(&calls);
        let fetch = move |database: super::Database, proxy: ProxyType| {
            recorded.lock().expect("the list of calls").push((database.file, proxy));
            std::future::ready(Ok(through(database.kind)))
        };
        (fetch, calls)
    }

    #[test]
    fn the_shipped_databases_are_the_names_the_resources_are_copied_under() {
        assert_eq!(SHIPPED, ["Country.mmdb", "ASN.mmdb", "geoip.dat", "geosite.dat"]);
        assert_eq!(
            DATABASES.map(|database| database.url()),
            [
                "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb",
                "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/GeoLite2-ASN.mmdb",
                "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat",
                "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat",
            ]
        );
    }

    #[test]
    fn the_proxy_that_reached_the_release_is_tried_first_and_the_others_follow() {
        assert_eq!(
            proxies_after(None),
            [ProxyType::Localhost, ProxyType::System, ProxyType::None]
        );
        assert_eq!(
            proxies_after(Some(ProxyType::System)),
            [ProxyType::System, ProxyType::Localhost, ProxyType::None]
        );
        assert_eq!(
            proxies_after(Some(ProxyType::None)),
            [ProxyType::None, ProxyType::Localhost, ProxyType::System]
        );
    }

    #[test]
    fn a_database_is_known_by_its_bytes_and_an_error_page_is_not_one() {
        assert!(is_database(Mmdb, &sample(Mmdb)));
        assert!(!is_database(Mmdb, b"<html>Not Found</html>"));
        assert!(!is_database(Mmdb, b""));
        assert!(is_database(Records, &sample(Records)));
        assert!(!is_database(Records, b"<html>Release 404</html>"));
        assert!(!is_database(Records, b""));
        // An error page that came as JSON starts with a field of another wire type.
        assert!(!is_database(Records, b"{\"message\":\"Not Found\"}"));
    }

    #[test]
    fn a_record_file_is_read_to_its_last_byte() {
        // One long record, whose length takes two bytes.
        let long = [b"\x0a\x81\x02".as_slice(), &[0; 257][..]].concat();
        assert!(is_record_list(&long));
        // The last record is cut short.
        assert!(!is_record_list(&long[..long.len() - 1]));
        // A record in another field.
        assert!(!is_record_list(b"\x0a\x02\x10\x01\x12\x02\x10\x02"));
        // A varint field at the top.
        assert!(!is_record_list(b"\x10\x01"));
        // A length that runs past the file.
        assert!(!is_record_list(b"\x0a\x7f\x10"));
        // Nothing at all.
        assert!(!is_record_list(b""));
    }

    #[test]
    fn a_database_that_is_not_there_or_empty_is_missing_and_one_that_is_there_is_not() -> Result<()> {
        let dir = TempDir::new().expect("a folder of its own");
        assert!(is_missing(&dir.path().join("Country.mmdb"))?);
        std::fs::write(dir.path().join("geoip.dat"), b"")?;
        assert!(is_missing(&dir.path().join("geoip.dat"))?);
        std::fs::write(dir.path().join("geosite.dat"), b"a database")?;
        assert!(!is_missing(&dir.path().join("geosite.dat"))?);
        Ok(())
    }

    #[tokio::test]
    async fn the_missing_databases_are_brought_back_and_the_others_are_left_alone() -> Result<()> {
        let dir = TempDir::new().expect("a folder of its own");
        let (fetch, calls) = fetcher(sample);

        // One is there from before, one is empty after a write that failed, two are gone.
        let kept = dir.path().join("Country.mmdb");
        std::fs::write(&kept, b"the database of before")?;
        let before = SystemTime::UNIX_EPOCH + Duration::from_secs(1_000_000_000);
        std::fs::File::options().write(true).open(&kept)?.set_modified(before)?;
        std::fs::write(dir.path().join("geosite.dat"), b"")?;
        // What an interrupted run leaves behind.
        std::fs::write(dir.path().join(".ASN.mmdb.download"), b"half a database")?;

        let restored = restore_missing_with(dir.path(), fetch).await?;

        assert_eq!(restored, ["ASN.mmdb", "geoip.dat", "geosite.dat"]);
        for file in ["ASN.mmdb", "geoip.dat", "geosite.dat"] {
            let kind = DATABASES
                .iter()
                .find(|database| database.file == file)
                .expect("shipped")
                .kind;
            assert_eq!(std::fs::read(dir.path().join(file))?, sample(kind), "{file}");
        }
        assert_eq!(std::fs::read(&kept)?, b"the database of before");
        assert_eq!(std::fs::metadata(&kept)?.modified()?, before);
        assert_eq!(
            names_in(dir.path())?,
            ["ASN.mmdb", "Country.mmdb", "geoip.dat", "geosite.dat"].map(OsString::from),
            "nothing is left beside the databases"
        );
        // The proxy that reached the release for the first one is not looked for again.
        assert_eq!(
            *calls.lock().expect("the list of calls"),
            [
                ("ASN.mmdb", ProxyType::Localhost),
                ("geoip.dat", ProxyType::Localhost),
                ("geosite.dat", ProxyType::Localhost),
            ]
        );
        Ok(())
    }

    #[tokio::test]
    async fn a_proxy_that_does_not_answer_is_left_for_the_next_and_kept() -> Result<()> {
        let dir = TempDir::new().expect("a folder of its own");
        let calls: Calls = Arc::new(Mutex::new(Vec::new()));
        let recorded = Arc::clone(&calls);
        let fetch = move |database: super::Database, proxy: ProxyType| {
            recorded.lock().expect("the list of calls").push((database.file, proxy));
            let answer = match proxy {
                ProxyType::Localhost => Err(anyhow::anyhow!("connection refused")),
                ProxyType::System => Ok(sample(database.kind)),
                ProxyType::None => Ok(sample(database.kind)),
            };
            std::future::ready(answer)
        };

        let restored = restore_missing_with(dir.path(), fetch).await?;

        assert_eq!(restored, SHIPPED);
        assert_eq!(
            *calls.lock().expect("the list of calls"),
            [
                ("Country.mmdb", ProxyType::Localhost),
                ("Country.mmdb", ProxyType::System),
                ("ASN.mmdb", ProxyType::System),
                ("geoip.dat", ProxyType::System),
                ("geosite.dat", ProxyType::System),
            ]
        );
        Ok(())
    }

    #[tokio::test]
    async fn what_the_release_gives_that_is_no_database_is_not_installed() -> Result<()> {
        let dir = TempDir::new().expect("a folder of its own");
        // Country.mmdb comes right; ASN.mmdb comes as a page.
        let fetch = |database: super::Database, _proxy: ProxyType| async move {
            Ok(if database.file == "ASN.mmdb" {
                b"<html>release is being updated</html>".to_vec()
            } else {
                sample(database.kind)
            })
        };

        let error = restore_missing_with(dir.path(), fetch)
            .await
            .expect_err("a page is no database");

        assert!(
            format!("{error:#}").contains("ASN.mmdb from the release is not a GeoData database"),
            "{error:#}"
        );
        // The one brought back before stays; the page and its file in the making do not.
        assert_eq!(names_in(dir.path())?, ["Country.mmdb"].map(OsString::from));
        Ok(())
    }

    #[tokio::test]
    async fn when_no_proxy_reaches_the_release_the_download_says_so_and_installs_nothing() -> Result<()> {
        let dir = TempDir::new().expect("a folder of its own");
        let fetch = |_database: super::Database, _proxy: ProxyType| async move { Err(anyhow::anyhow!("timed out")) };

        let error = restore_missing_with(dir.path(), fetch)
            .await
            .expect_err("nobody answered");

        assert!(
            format!("{error:#}").contains("could not download Country.mmdb"),
            "{error:#}"
        );
        assert_eq!(std::fs::read_dir(dir.path())?.count(), 0);
        Ok(())
    }

    #[test]
    fn a_database_is_put_in_place_through_a_file_beside_it() -> Result<()> {
        let dir = TempDir::new().expect("a folder of its own");
        install(dir.path(), "ASN.mmdb", b"a database")?;
        assert_eq!(std::fs::read(dir.path().join("ASN.mmdb"))?, b"a database");
        assert_eq!(std::fs::read_dir(dir.path())?.count(), 1);
        // A file of that name already there is replaced as a whole.
        install(dir.path(), "ASN.mmdb", b"another database")?;
        assert_eq!(std::fs::read(dir.path().join("ASN.mmdb"))?, b"another database");
        assert_eq!(std::fs::read_dir(dir.path())?.count(), 1);
        Ok(())
    }
}
