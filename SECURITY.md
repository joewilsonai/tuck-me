# Security Policy

## Local-First Privacy Architecture

- **Zero network access:** Tuck Me never sends clipboard history, screenshots, OCR text, or telemetry off your Mac.
- **Auto-Secret Shield:** Copies matching common secret formats (API keys, JWTs, private keys, Luhn-valid payment cards) or carrying concealed pasteboard markers (`org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, password managers) are visually masked, blocked from pinning, and automatically shredded from SQLite and the pasteboard after 60 seconds.
- **Irreversible Redaction:** Privacy redactions in Markup Studio apply `CoreImage` `CIPixellate` directly to the exported bitmap pixels rather than reversible overlay layers.

## Reporting a Vulnerability

Please report security issues privately via GitHub Security Advisories or by contacting the maintainer directly instead of opening a public issue. Include reproduction steps and macOS version details.
