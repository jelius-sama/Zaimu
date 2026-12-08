#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>

import socket
import struct
from pathlib import Path
import argparse

UDS_MAGIC = b"ZMU\x01"
UDS_PROTOCOL_VERSION = 1

UDS_DOMAIN_INGEST = 1

UDS_IDENT_FAMAPP_EML = 1
UDS_IDENT_SBI_NETBANKING_EML = 2

STATUS_NAMES = {
    0: "UDS_STATUS_OK",
    1: "UDS_STATUS_IGNORED",
    2: "UDS_STATUS_ERR",
}

# 4s (magic) + H (version) + H (domain) + H (identifier) + H (flags) + I (payload_len) + 48s (reserved) = 64 bytes
HEADER_FMT = "=4sHHHHI48s"


def send_eml(sock_path: Path, eml_path: Path, identifier: int) -> None:
    if not eml_path.is_file():
        print(f"[SKIP] File not found: {eml_path}")
        return

    payload = eml_path.read_bytes()
    header = struct.pack(
        HEADER_FMT,
        UDS_MAGIC,
        UDS_PROTOCOL_VERSION,
        UDS_DOMAIN_INGEST,
        identifier,
        0,  # flags
        len(payload),
        b"\x00" * 48,
    )
    assert len(header) == 64

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(10.0)
        sock.connect(str(sock_path))
        sock.sendall(header + payload)

        resp = sock.recv(1)
        if not resp:
            print(f"[FAIL] {eml_path.name}: connection closed without status byte (EOF)")
            return

        code = resp[0]
        label = STATUS_NAMES.get(code, f"UNKNOWN({code})")
        print(f"[RECV] {eml_path.name} ({len(payload)} bytes) -> {label}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Send EML files over UDS.")
    parser.add_argument("upi_eml", type=Path, help="Path to the UPI .eml file")
    parser.add_argument("netbanking_eml", type=Path, help="Path to the Net Banking .eml file")
    args = parser.parse_args()

    sock_path = Path.cwd() / "uds" / "zaimu.sock"

    test_cases = [
        (args.upi_eml, UDS_IDENT_FAMAPP_EML),
        (args.netbanking_eml, UDS_IDENT_SBI_NETBANKING_EML),
    ]

    for eml_path, ident in test_cases:
        send_eml(sock_path, eml_path, ident)


if __name__ == "__main__":
    main()
