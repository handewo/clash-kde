#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Generates the table that looks a command up by name.

    python3 scripts/gen-api-dispatch.py

Writes crates/clash-core/src/api/dispatch.rs from the signatures of the `pub`
functions in the other files of that directory. A command's name on the wire is
its function name; its arguments are a JSON object keyed by the parameter names.
The output is only a draft: the compiler then checks every entry against its
signature. Regenerate after adding or changing a command.
"""
import pathlib
import re
import sys

API = pathlib.Path(__file__).resolve().parent.parent / "crates/clash-core/src/api"
SKIP = {"mod.rs", "types.rs", "dispatch.rs"}

# Types that signatures leave unqualified, and where they live. A bare `String`
# is special: it is Clash Verge Rev's own string type in the files that import
# that alias, and the standard one everywhere else (see `commands`).
TYPES = {
    "PrfOption": "crate::config::PrfOption",
    "IVerge": "crate::config::IVerge",
    "ProfileCreate": "crate::api::profile::ProfileCreate",
    "ProfilePatch": "crate::api::profile::ProfilePatch",
    "ProfileSelection": "crate::api::profile::ProfileSelection",
    "LogLevel": "mihomo_client::models::LogLevel",
    "StreamKind": "crate::api::mihomo::StreamKind",
    "WsConnectionId": "mihomo_client::models::WsConnectionId",
    "ListenerProbe": "crate::core::listener::ListenerProbe",
    "ProxyPortSettings": "crate::core::listener::ProxyPortSettings",
}
TOOLKIT_ARGUMENT = re.compile(r"\b(AppHandle|State|Channel|WebviewWindow)\b")
STRING_IS_ALIAS = re.compile(r"^use tristr::alias::String;", flags=re.M)


def close_paren(text, start):
    depth = 0
    for index in range(start, len(text)):
        if text[index] == "(":
            depth += 1
        elif text[index] == ")":
            depth -= 1
            if depth == 0:
                return index
    raise ValueError("unbalanced parentheses")


def split_top(text):
    parts, depth, current = [], 0, ""
    for char in text:
        if char in "<([":
            depth += 1
        elif char in ">)]":
            depth -= 1
        if char == "," and depth == 0:
            parts.append(current)
            current = ""
        else:
            current += char
    if current.strip():
        parts.append(current)
    return [part.strip() for part in parts if part.strip()]


def return_type(after):
    """The return type: from `->` up to the body's `{` or a `where`, at depth 0."""
    arrow = re.match(r"\s*->", after)
    if not arrow:
        return "()"
    depth = 0
    for index in range(arrow.end(), len(after)):
        char = after[index]
        if char in "<(":
            depth += 1
        elif char in ">)":
            depth -= 1
        elif depth == 0 and (char == "{" or after.startswith("where", index)):
            return after[arrow.end():index].strip()
    raise ValueError("could not find the end of the return type")


def commands():
    """Every command: name → (module, is_async, parameters, return type, String is the alias)."""
    found = {}
    for path in sorted(API.glob("*.rs")):
        if path.name in SKIP:
            continue
        text = path.read_text()
        string_is_alias = bool(STRING_IS_ALIAS.search(text))
        for match in re.finditer(r"^\s*pub (async )?fn (\w+)\(", text, flags=re.M):
            is_async, name = bool(match.group(1)), match.group(2)
            open_at = match.end() - 1
            close_at = close_paren(text, open_at)
            params = [tuple(part.split(":", 1)) for part in split_top(text[open_at + 1:close_at])]
            for _, kind in params:
                if TOOLKIT_ARGUMENT.search(kind):
                    sys.exit(f"{path.name}: `{name}` takes a toolkit argument ({kind.strip()})")
            if name in found:
                sys.exit(f"{path.name}: `{name}` is defined twice")
            found[name] = (path.stem, is_async, params, return_type(text[close_at + 1:]), string_is_alias)
    return found


def qualify(kind, string_is_alias):
    """A type as the generated file has to name it."""
    kind = kind.strip()
    if kind == "String":
        return "tristr::alias::String" if string_is_alias else "std::string::String"
    kind = re.sub(r"^feat::", "crate::feat::", kind)
    if kind in TYPES:
        return TYPES[kind]
    if kind.startswith("Option<") and kind.endswith(">"):
        return "Option<" + qualify(kind[7:-1], string_is_alias) + ">"
    return kind


def render(name, module, is_async, params, kind, string_is_alias):
    call = f"crate::api::{module}::{name}(" + ", ".join(f"args.{arg}" for arg, _ in params) + ")"
    if is_async:
        call += ".await"
    if kind == "()":
        body = f"{call};\n            Ok(Value::Null)"
    elif kind == "CmdResult" or kind.startswith("CmdResult<"):
        body = f"finish({call})"
    elif re.match(r"Result<.*,\s*(std::string::)?String>$", kind):
        body = f"from_string_error({call})"
    else:
        body = f"plain({call})"

    if params:
        fields = "\n".join(f"            {arg}: {qualify(ty, string_is_alias)}," for arg, ty in params)
        arguments = (
            "\n            #[derive(serde::Deserialize)]\n"
            f"            struct Args {{\n{fields}\n            }}\n"
            "            let args: Args = parse(args)?;"
        )
    else:
        arguments = "\n            let _ = args;"
    return f'        "{name}" => Box::pin(async move {{{arguments}\n            {body}\n        }}),\n'


TEMPLATE = '''// @generated by scripts/gen-api-dispatch.py — edit the commands, not this file.
// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The name of every command, and the table that runs one.
//!
//! Generated from the signatures in the other files of this directory. A
//! command's name is its function's; its arguments are a JSON object keyed by
//! the parameter names; a parameter that is `Option` may be left out.

use super::CmdResult;
use crate::command_error::CommandFailure;
use crate::ports::BoxFuture;
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::Value;

/// Every command the UI can call, by name.
pub const COMMANDS: &[&str] = &[
@@NAMES@@];

/// Runs the command `name` with `args`.
///
/// The future does its work when it is first polled. It fails with `unknown
/// command` for a name that is not one, and with `invalid arguments` when
/// `args` do not match the command's parameters.
pub fn dispatch(name: &str, args: Value) -> BoxFuture<CmdResult<Value>> {
    let name = name.to_owned();
    // Owned for as long as the future lives; the table only borrows it.
    Box::pin(async move { start(&name, args).await })
}

/// The table. Every arm parses its arguments and runs its command inside a
/// future of its own: nothing runs before the future is polled.
fn start(name: &str, args: Value) -> BoxFuture<CmdResult<Value>> {
    match name {
@@ARMS@@
        other => unknown(other),
    }
}

// It always fails: that is the point of it.
#[allow(clippy::unnecessary_wraps)]
fn unknown(name: &str) -> BoxFuture<CmdResult<Value>> {
    let name = name.to_owned();
    Box::pin(async move { Err(CommandFailure::plain(format!("unknown command: {name}"))) })
}

fn parse<T: DeserializeOwned>(args: Value) -> Result<T, CommandFailure> {
    serde_json::from_value(args)
        .map_err(|error| CommandFailure::plain(format!("invalid arguments: {error}")))
}

fn finish<T: Serialize>(result: CmdResult<T>) -> CmdResult<Value> {
    result.and_then(|value| {
        serde_json::to_value(value)
            .map_err(|error| CommandFailure::plain(format!("could not encode the result: {error}")))
    })
}

/// For the commands that report a failure as plain text.
fn from_string_error<T: Serialize>(result: Result<T, String>) -> CmdResult<Value> {
    finish(result.map_err(CommandFailure::plain))
}

fn plain<T: Serialize>(value: T) -> CmdResult<Value> {
    finish(Ok(value))
}

#[cfg(test)]
// A test stops at the first thing that is not as it expected.
#[allow(clippy::expect_used, clippy::panic)]
mod tests {
    use super::COMMANDS;

    #[test]
    fn command_names_are_sorted_and_unique() {
        let mut sorted = COMMANDS.to_vec();
        sorted.sort_unstable();
        sorted.dedup();
        assert_eq!(sorted, COMMANDS);
    }

    #[tokio::test]
    async fn an_unknown_command_is_reported_as_such() {
        let error = super::dispatch("no_such_command", serde_json::json!({}))
            .await
            .err()
            .unwrap_or_else(|| panic!("an unknown command cannot succeed"));
        assert!(error.detail.contains("no_such_command"), "{error:?}");
    }

    #[tokio::test]
    async fn a_missing_required_argument_is_reported_as_invalid_arguments() {
        // `get_clash_mode` takes nothing, so any argument is a wrong one only
        // where one is required: use a command with a required parameter.
        let error = super::dispatch("test_delay", serde_json::json!({}))
            .await
            .err()
            .unwrap_or_else(|| panic!("a missing argument cannot succeed"));
        assert!(error.detail.starts_with("invalid arguments"), "{error:?}");
    }
}
'''


def main():
    table = commands()
    names = "".join(f'    "{name}",\n' for name in sorted(table))
    arms = "".join(render(name, *table[name]) for name in sorted(table))
    (API / "dispatch.rs").write_text(TEMPLATE.replace("@@NAMES@@", names).replace("@@ARMS@@", arms))
    print(f"dispatch.rs: {len(table)} commands")


if __name__ == "__main__":
    main()
