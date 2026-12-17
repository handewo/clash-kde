// Ported from Clash Verge Rev, `src-tauri/src/enhance/chain.rs` (GPL-3.0-only).

use crate::{
    config::PrfItem,
    utils::{dirs, help},
};
use clash_verge_config_render::{ChainItem, ChainType, SeqMap};
use clash_verge_logging::{Type, logging};
use parking_lot::Mutex;
use serde_yaml_ng::Value;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, LazyLock};
use std::time::SystemTime;
use tokio::fs;

struct CachedChain {
    mtime: SystemTime,
    len: u64,
    item: Arc<ChainItem>,
}

static CHAIN_CACHE: LazyLock<Mutex<HashMap<PathBuf, CachedChain>>> = LazyLock::new(|| Mutex::new(HashMap::new()));

pub(super) async fn load_chain_item(item: &PrfItem) -> Option<Arc<ChainItem>> {
    let itype = item.itype.as_ref()?.as_str();
    let file = item.file.as_ref()?;
    let path = dirs::app_profiles_dir().ok()?.join(file.as_str());

    let meta = fs::metadata(&path).await.ok()?;
    let (mtime, len) = (meta.modified().ok()?, meta.len());
    if let Some(cached) = CHAIN_CACHE.lock().get(&path)
        && cached.mtime == mtime
        && cached.len == len
    {
        return Some(Arc::clone(&cached.item));
    }

    let data = match itype {
        "script" => ChainType::Script(fs::read_to_string(&path).await.ok()?.into()),
        "merge" => ChainType::Merge(help::read_mapping(&path).await.ok()?),
        "rules" | "proxies" | "groups" => {
            // Saving such a file through the app refuses these; this is for one changed elsewhere.
            let text = fs::read_to_string(&path).await.ok()?;
            let seq_map = parse_seq_file(&text)
                .inspect_err(|reason| {
                    logging!(
                        warn,
                        Type::Config,
                        "the {itype} file \"{}\" is passed over: {reason}",
                        path.display()
                    );
                })
                .ok()?;
            match itype {
                "rules" => ChainType::Rules(seq_map),
                "proxies" => ChainType::Proxies(seq_map),
                _ => ChainType::Groups(seq_map),
            }
        }
        _ => return None,
    };
    let loaded = Arc::new(ChainItem {
        uid: item.uid.clone().unwrap_or_default(),
        data,
    });

    CHAIN_CACHE.lock().insert(
        path,
        CachedChain {
            mtime,
            len,
            item: Arc::clone(&loaded),
        },
    );
    Some(loaded)
}

/// Reads a rules, proxies or groups file: three lists, of what goes in front of
/// the profile's own items, behind them, and of the names of those to take out.
/// A list the file leaves out, or leaves empty, is empty, so a file that says
/// only what goes in front is as good as the complete template. Anything else
/// is refused with the reason: a list of another name is most likely one of the
/// three misspelt, and passing the file over without a word would make the
/// configuration come out without what was written in it.
pub(crate) fn parse_seq_file(text: &str) -> Result<SeqMap, String> {
    if text.trim().is_empty() {
        return Ok(SeqMap::default());
    }
    let document = serde_yaml_ng::from_str::<Value>(text).map_err(|err| err.to_string())?;
    // Nothing but comments.
    if document.is_null() {
        return Ok(SeqMap::default());
    }
    let Value::Mapping(mapping) = document else {
        return Err("the file must consist of the lists \"prepend\", \"append\" and \"delete\"".into());
    };

    let mut seq = SeqMap::default();
    for (key, value) in mapping {
        let name = match key {
            Value::String(name) if matches!(name.as_str(), "prepend" | "append" | "delete") => name,
            Value::String(other) => {
                return Err(format!(
                    "unknown list {other:?}: a file can only have the lists \"prepend\", \"append\" and \"delete\""
                ));
            }
            _ => {
                return Err("every line of the file must start with \"prepend\", \"append\" or \"delete\"".into());
            }
        };
        if value.is_null() {
            continue;
        }
        let Value::Sequence(items) = value else {
            return Err(format!("\"{name}\" must be a list"));
        };
        if name == "delete" {
            let mut names = Vec::with_capacity(items.len());
            for item in items {
                match item {
                    Value::String(name) => names.push(name),
                    other => {
                        return Err(format!(
                            "\"delete\" must be a list of names, and {other:?} is not a name"
                        ));
                    }
                }
            }
            seq.delete = names;
        } else if name == "prepend" {
            seq.prepend = items;
        } else {
            seq.append = items;
        }
    }
    Ok(seq)
}

#[cfg(test)]
mod tests {
    use super::parse_seq_file;
    use serde_yaml_ng::Value;

    fn names(seq: &clash_verge_config_render::SeqMap, front: bool) -> Vec<String> {
        let items = if front { &seq.prepend } else { &seq.append };
        items
            .iter()
            .map(|item| match item {
                Value::String(name) => name.clone(),
                other => format!("{other:?}"),
            })
            .collect()
    }

    #[test]
    fn a_file_that_only_says_what_goes_in_front_is_enough() {
        let seq = parse_seq_file("prepend:\n  - DOMAIN-SUFFIX,smoke.example,DIRECT\n").unwrap();
        assert_eq!(names(&seq, true), ["DOMAIN-SUFFIX,smoke.example,DIRECT"]);
        assert!(names(&seq, false).is_empty() && seq.delete.is_empty());
    }

    #[test]
    fn the_complete_template_and_an_empty_file_are_all_empty() {
        for text in [
            crate::utils::tmpl::ITEM_RULES,
            "",
            "# nothing yet\n",
            "prepend:\nappend:\ndelete:\n",
        ] {
            let seq = parse_seq_file(text).unwrap();
            assert!(
                seq.prepend.is_empty() && seq.append.is_empty() && seq.delete.is_empty(),
                "{text:?}"
            );
        }
    }

    #[test]
    fn everything_three_lists_can_hold_is_read() {
        let seq = parse_seq_file(
            "delete:\n  - Proxy\nprepend:\n  - { name: Own, type: direct }\nappend:\n  - Proxy\n  - DIRECT\n",
        )
        .unwrap();
        // Mappings keep their form; what matters is that they come through whole.
        assert_eq!(names(&seq, true).len(), 1);
        assert!(names(&seq, true)[0].starts_with("Mapping {\"name\": String(\"Own\")"));
        assert_eq!(names(&seq, false), ["Proxy", "DIRECT"]);
        assert_eq!(seq.delete, ["Proxy"]);
    }

    #[test]
    fn a_file_that_is_not_three_lists_is_refused_with_the_reason() {
        let refused = [
            ("- DOMAIN,DIRECT\n", "must consist of the lists"),
            ("preprend:\n  - DOMAIN,DIRECT\n", "unknown list \"preprend\""),
            ("prepend: DOMAIN,DIRECT\n", "\"prepend\" must be a list"),
            ("delete: Proxy\n", "\"delete\" must be a list"),
            ("delete:\n  - Proxy\n  - [1, 2]\n", "is not a name"),
            ("prepend:\n  - a\n : x\n", ""),
        ];
        for (text, reason) in refused {
            let err = parse_seq_file(text).unwrap_err();
            assert!(err.contains(reason), "{text:?}: {err}");
        }
    }
}
