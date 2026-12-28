#!/usr/bin/env python3
"""Validate and export the single application build. No network, signing or external packages."""

import argparse
import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CONTRACT = "TimeLockMerkleDropH03"
SOURCE = "src/TimeLockMerkleDropH03.sol"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def json_bytes(value):
    return (json.dumps(value, indent=2) + "\n").encode()


def bytecode(value):
    require(not value.get("linkReferences"), "Bytecode must not need library linking")
    result = bytes.fromhex(value["object"].removeprefix("0x"))
    require(bool(result), "Bytecode is empty")
    return result


def check_runtime(code):
    """Use the pinned deployment floor's conservative instruction scan (skip PUSH data)."""
    forbidden = {0xF2, 0xF4, 0xFF}
    terminal = {0x00, 0x56, 0xF3, 0xFD, 0xFE, 0xFF}
    reachable = True
    index = 0
    while index < len(code):
        opcode = code[index]
        if opcode == 0x5B:
            reachable = True
        if 0x60 <= opcode <= 0x7F:
            index += opcode - 0x5F + 1
            continue
        require(not reachable or opcode not in forbidden, "Forbidden runtime opcode")
        if opcode in terminal:
            reachable = False
        index += 1


def check_dependencies():
    for line in (ROOT / "dependencies.sha256").read_text().splitlines():
        expected, relative = line.split("  ", 1)
        path = ROOT / relative
        require(path.is_relative_to(ROOT / "lib"), "Unexpected dependency location")
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        require(actual == expected, f"Vendored dependency changed: {relative}")


def export(check):
    check_dependencies()
    artifact = json.loads((ROOT / "out" / f"{CONTRACT}.sol" / f"{CONTRACT}.json").read_text())
    metadata = artifact["metadata"]
    if isinstance(metadata, str):
        metadata = json.loads(metadata)
    settings = metadata["settings"]
    require(metadata["compiler"]["version"] == "0.8.24+commit.e11b9ed9", "Wrong compiler")
    require(settings["metadata"]["bytecodeHash"] == "none", "Metadata hash must be disabled")
    require(settings["evmVersion"] == "shanghai", "Wrong EVM target")
    require(settings["optimizer"] == {"enabled": True, "runs": 200}, "Wrong optimizer settings")
    require(settings["compilationTarget"] == {SOURCE: CONTRACT}, "Wrong compilation target")
    require(not settings["libraries"], "Application must be standalone")
    require(not artifact["deployedBytecode"].get("immutableReferences"), "Unexpected runtime patching")

    abi = artifact["abi"]
    constructors = [entry for entry in abi if entry["type"] == "constructor"]
    require(len(constructors) == 1, "Expected one constructor")
    require(constructors[0]["inputs"] == [], "Constructor must take zero arguments")
    require(constructors[0]["stateMutability"] == "nonpayable", "Deployment must send zero ETH")
    functions = {entry["name"] for entry in abi if entry["type"] == "function"}
    require(functions == {
        "DROP_HOUR", "UNLOCK_AT", "EXPIRES_AT", "MERKLE_ROOT", "owner", "symbol",
        "totalSupply", "isWindowOpen", "isClaimed", "claimRecord", "verifyLeaf",
        "claim", "sweepAfterExpiry",
    }, "Unexpected external API")
    mutations = {entry["name"] for entry in abi if entry["type"] == "function"
                 and entry["stateMutability"] not in ("view", "pure")}
    require(mutations == {"claim", "sweepAfterExpiry"}, "Unexpected state-changing function")

    creation = bytecode(artifact["bytecode"])
    runtime = bytecode(artifact["deployedBytecode"])
    require(len(creation) <= 49_152, "Init code exceeds the deployment limit")
    require(len(runtime) <= 24_576, "Runtime exceeds EIP-170")
    check_runtime(runtime)

    owner_text = "0x293a101C65A367263141E0F354f1c6fCD190CEf3"
    owner_bytes = int(owner_text, 16).to_bytes(20, "big")
    require("0x" + owner_bytes.hex() == owner_text.lower(), "Owner address round trip failed")
    merkle_text = "0x9c378e0f6ea13323832f25efa09a44f24ff102f248d421af6697ce35d272e8f1"
    merkle_bytes = bytes.fromhex(merkle_text[2:])
    require(len(merkle_bytes) == 32 and "0x" + merkle_bytes.hex() == merkle_text, "Invalid root")
    unlock, expiry = 1_798_660_800, 1_798_747_200
    require(expiry - unlock == 86_400, "Wrong claim window")
    unlock_utc = datetime.fromtimestamp(unlock, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    expiry_utc = datetime.fromtimestamp(expiry, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    require(unlock_utc == "2026-12-30T20:00:00Z", "Wrong unlock date")
    require(expiry_utc == "2026-12-31T20:00:00Z", "Wrong expiry date")

    parameters = {
        "contract": CONTRACT,
        "source": SOURCE,
        "chain": "Sepolia",
        "chainId": 11155111,
        "constructorArgs": [],
        "deploymentValueWei": "0",
        "owner": owner_text,
        "dropHour": 3,
        "symbol": "TLMD03",
        "totalSupply": "0",
        "unlockAt": unlock,
        "unlockAtUtc": unlock_utc,
        "expiresAt": expiry,
        "expiresAtUtc": expiry_utc,
        "merkleRoot": merkle_text,
        "protocolFeeWei": "0",
        "deploymentAddress": None,
        "deploymentTransactionHash": None,
        "status": "Build handoff only; the authorized launch service deploys and records the confirmed address.",
    }
    build_info = {
        "contract": CONTRACT,
        "compiler": metadata["compiler"]["version"],
        "evmVersion": settings["evmVersion"],
        "optimizer": settings["optimizer"],
        "bytecodeHash": settings["metadata"]["bytecodeHash"],
        "creationBytes": len(creation),
        "runtimeBytes": len(runtime),
        "creationSha256": hashlib.sha256(creation).hexdigest(),
        "runtimeSha256": hashlib.sha256(runtime).hexdigest(),
        "sourceSha256": hashlib.sha256((ROOT / SOURCE).read_bytes()).hexdigest(),
    }
    files = {
        f"{CONTRACT}.abi.json": json_bytes(abi),
        f"{CONTRACT}.creation.hex": ("0x" + creation.hex() + "\n").encode(),
        f"{CONTRACT}.runtime.hex": ("0x" + runtime.hex() + "\n").encode(),
        "parameters.json": json_bytes(parameters),
        "build-info.json": json_bytes(build_info),
    }
    destination = ROOT / "deployment"
    destination.mkdir(exist_ok=True)
    for filename, contents in files.items():
        target = destination / filename
        if check:
            require(target.read_bytes() == contents, f"Stale export: {filename}")
        else:
            target.write_bytes(contents)
    action = "Verified" if check else "Exported"
    print(f"{action} {len(files)} deployment files; init code {len(creation)} B, runtime {len(runtime)} B.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare committed exports against the build")
    arguments = parser.parse_args()
    export(arguments.check)
