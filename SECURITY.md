# Security Policy

## Scope & Provenance

- This repository contains a standalone Debian CLI infrastructure wrapper (`setup-ps5-pi.sh`) only. It hosts no exploit payloads, binaries, or modified upstream code.
- All scripts and configs are AI-generated (Gemini) and provided as-is without formal third-party audit or maintenance SLA.
- Automated syntax and static checks run on every commit via `.github/workflows/ci.yml`.

## Threat-Model Boundaries

- **In scope:** Privilege escalation, shell injection, firewall bypasses in `setup-ps5-pi.sh`, `ps5-render-nft.sh`, `sync-elnino.sh`, or `ps5-ctl`.
- **Out of scope:** Upstream `BreadJS/elnino` payloads, PS5 WebKit/kernel behavior, and complete DoH/direct-IP blocking in `WAN_MODE=on` (documented as best-effort; default `WAN_MODE=off` enforces air-gap isolation).

## Reporting

Report suspected flaws in the wrapper script via GitHub Private Vulnerability Reporting under the repository's **Security** tab. Do not include personal passphrases or LAN IPs in public issues.
