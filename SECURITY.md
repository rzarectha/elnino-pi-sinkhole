# Security Policy

## Scope & Provenance

- This repository contains a standalone Debian CLI infrastructure wrapper (`setup-ps5-pi.sh`) only. It hosts no exploit payloads, binaries, or modified upstream code.
- All scripts and configs are AI-generated (Gemini) and provided as-is without formal third-party audit or maintenance SLA.
- Automated syntax, ShellCheck, unit, and config-validation checks run on pushes and pull requests via `.github/workflows/ci.yml`.

## Threat-Model Boundaries

- **In scope:** Privilege escalation, shell injection, lockout guards, and firewall bypasses in `setup-ps5-pi.sh`, `ps5-render-nft.sh`, `sync-elnino.sh`, `ps5-gen-repo`, or `ps5-ctl`.
- **Out of scope:** Upstream `BreadJS/elnino` payloads, PS5 WebKit/kernel behavior, and complete DoH or direct-IP blocking in `WAN_MODE=on` (documented as best-effort; default `WAN_MODE=off` enforces air-gap isolation).

## Reporting

Report suspected security issues in the wrapper script via GitHub **Private Vulnerability Reporting** under the repository's **Security** tab (or open a GitHub issue without including personal passphrases, MAC addresses, or private LAN details).
