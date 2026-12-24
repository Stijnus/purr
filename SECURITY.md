# Security Policy

## Supported Versions

Security fixes are released for the latest stable version of Purr on `main`.

| Version | Supported |
| ------- | --------- |
| Latest release (`1.11.x`) | Yes |
| Older releases | Please update to the latest release |

## Reporting a Vulnerability

Please **do not** report security vulnerabilities through public GitHub issues or pull requests.

Instead, report them privately using GitHub's Private Vulnerability Reporting:

- https://github.com/Stijnus/purr/security/advisories/new

Please include as much of the following as you can:

- Purr version and macOS version (and Apple silicon model if relevant)
- Steps to reproduce or a minimal proof of concept
- Expected vs. actual behavior and potential security impact
- Any relevant logs or screenshots (with personal paths or API keys removed)

You can expect an acknowledgement within a few days and updates as the issue is investigated and patched.

## Areas of Particular Interest

Because Purr operates on local files and optional external update/AI endpoints, reports in the following areas are especially valuable:

- **File safety & deletion boundaries**: symlink traversal, escaping approved roots, bypassing Trash or confirmation prompts, or deleting protected system/app data.
- **Self-updater integrity**: bypassing Ed25519 signature verification on `feed.json`, SHA-256 verification, bundle identity checks, or strict code-signature verification.
- **BYOK AI Assistant & credential handling**: leaking macOS Keychain API keys across hosts or redirects, writing keys to preferences/logs/exports, or failing to exclude sensitive filenames from cloud AI requests.
- **Release & supply-chain safety**: workflow permission issues or signing/packaging flaws.

## Out of Scope

- Purr's Security Check-up module is a read-only viewer of macOS protections; it is not an antivirus or real-time threat detector.
- Vulnerabilities in macOS itself or in third-party apps discovered by App Updater should be reported to Apple or the respective vendor.
