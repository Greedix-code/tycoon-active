"""Load explicitly installed, data-only campaign packages.

This first implementation slice validates package structure and identity.
Domain-specific rule validation and reviewed extension execution are not yet enabled.
"""
from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import re
from types import MappingProxyType
from typing import Mapping

from . import ENGINE_VERSION


class PackageError(ValueError):
    """Invalid, incompatible, or changed campaign package."""


DOMAINS = frozenset({"time", "economy", "progression", "system", "world"})
IDENTIFIER = re.compile(r"[a-z][a-z0-9_-]*\Z")
FIELDS = frozenset({
    "schema_version", "module_id", "module_version", "supported_engine_versions",
    "enabled_capabilities", "configuration", "content", "initial_state",
})


def _unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise PackageError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def _invalid_constant(value):
    raise PackageError(f"invalid JSON number: {value}")


def _json(raw: bytes):
    try:
        return json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_object,
                          parse_constant=_invalid_constant, parse_float=Decimal)
    except (UnicodeError, json.JSONDecodeError) as exc:
        raise PackageError("invalid UTF-8 JSON") from exc


def _freeze(value):
    if isinstance(value, dict):
        return MappingProxyType({k: _freeze(v) for k, v in value.items()})
    if isinstance(value, list):
        return tuple(_freeze(v) for v in value)
    return value


def _string(value, label):
    if not isinstance(value, str) or not value.strip():
        raise PackageError(f"{label} must be a nonempty string")
    return value


def _strings(value, label):
    if not isinstance(value, list) or any(not isinstance(v, str) or not v.strip()
                                          for v in value):
        raise PackageError(f"{label} must be a list of nonempty strings")
    if len(set(value)) != len(value):
        raise PackageError(f"duplicate {label}")
    return value


@dataclass(frozen=True)
class CampaignPackage:
    module_id: str
    module_version: str
    digest: str
    capabilities: frozenset[str]
    configuration: Mapping
    content: Mapping
    initial_state: Mapping

    def require(self, capability: str) -> None:
        if capability not in self.capabilities:
            raise PackageError(f"capability not enabled: {capability}")


def load_package(root: Path, *, expected_digest: str | None = None,
                 engine_version: str = ENGINE_VERSION) -> CampaignPackage:
    root = Path(root).resolve()
    loaded: dict[str, bytes] = {}

    def read(name):
        name = _string(name, "file reference")
        relative = Path(name)
        if ("\\" in name or ":" in name or relative.is_absolute()
                or any(p in {"", ".", ".."} for p in name.split("/"))):
            raise PackageError("file reference must be a package-relative path")
        target = root / relative
        if any(p.is_symlink() for p in [target, *target.parents]
               if p != root and root in p.parents):
            raise PackageError("symlinks are not allowed in package references")
        if not target.resolve().is_relative_to(root) or not target.is_file():
            raise PackageError(f"missing or external package file: {name}")
        try:
            if name not in loaded:
                loaded[name] = target.read_bytes()
            return loaded[name]
        except OSError as exc:
            raise PackageError(f"unable to read package file: {name}") from exc

    manifest = _json(read("manifest.json"))
    if not isinstance(manifest, dict) or set(manifest) != FIELDS:
        raise PackageError("invalid manifest fields; extensions not enabled in this slice")
    if type(manifest["schema_version"]) is not int or manifest["schema_version"] != 1:
        raise PackageError("unsupported manifest schema")
    module_id = _string(manifest["module_id"], "module_id")
    if not IDENTIFIER.fullmatch(module_id):
        raise PackageError("invalid module_id")
    version = _string(manifest["module_version"], "module_version")
    if engine_version not in _strings(manifest["supported_engine_versions"],
                                      "supported_engine_versions"):
        raise PackageError("incompatible engine version")
    capabilities = frozenset(_strings(manifest["enabled_capabilities"],
                                      "enabled_capabilities"))
    if not capabilities <= DOMAINS:
        raise PackageError("unknown capability")
    refs = manifest["configuration"]
    if not isinstance(refs, dict) or set(refs) != capabilities:
        raise PackageError("configuration references must match enabled capabilities")
    config = {}
    for domain, name in refs.items():
        data = _json(read(name))
        if not isinstance(data, dict):
            raise PackageError(f"configuration for {domain} must be an object")
        config[domain] = data
    narrative = {}
    if not isinstance(manifest["content"], dict):
        raise PackageError("content must map topic IDs to text files")
    for topic, name in manifest["content"].items():
        _string(topic, "content topic")
        try:
            narrative[topic] = read(name).decode("utf-8")
        except UnicodeError as exc:
            raise PackageError("invalid UTF-8 narrative content") from exc
    initial = _json(read(manifest["initial_state"]))
    if not isinstance(initial, dict):
        raise PackageError("initial state must be an object")
    # Length-prefixed names and bytes prevent ambiguous digest concatenation.
    digest = sha256()
    for name, raw in sorted(loaded.items()):
        path_bytes = name.encode("utf-8")
        for part in (path_bytes, raw):
            digest.update(len(part).to_bytes(8, "big"))
            digest.update(part)
    identity = digest.hexdigest()
    if expected_digest is not None and expected_digest != identity:
        raise PackageError("package digest mismatch")
    return CampaignPackage(module_id, version, identity, capabilities,
                           _freeze(config), _freeze(narrative), _freeze(initial))
