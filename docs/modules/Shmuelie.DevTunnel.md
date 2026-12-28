---
title: Shmuelie.DevTunnel
description: Cross-platform PowerShell wrappers for Microsoft devtunnel CLI accounts, tunnels, ports, access control, hosting, and diagnostics.
description: Cross-platform PowerShell wrappers for Microsoft devtunnel CLI accounts, tunnels, ports, access control, hosting, and diagnostics.
---

# Shmuelie.DevTunnel

Microsoft `devtunnel` CLI wrappers for Windows, Linux, and macOS.

**Version:** 0.2.1 ·
[README](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DevTunnel/README.md) ·
[CHANGELOG](https://github.com/shmuelie/powershell-modules/blob/main/modules/Shmuelie.DevTunnel/CHANGELOG.md)

## Install

```powershell
Install-PSResource Shmuelie.DevTunnel
Import-Module Shmuelie.DevTunnel
```

## Overview

Includes account login/status, tunnel lifecycle, foreground hosting/connections,
ports, access rules/tokens, default selection, and diagnostics. Management output
preserves CLI JSON envelopes; foreground commands stream text. State-changing
operations support `-WhatIf` and confirmation. Requires CLI 1.0.2115 or compatible
1.x, installed separately; import does not execute it or authenticate.
Anonymous access is always explicit. See the README for cancellation and
temporary-tunnel expiration behavior.

## Predictor

Built artifacts also include a bundled `DevTunnel` PSReadLine predictor that
suggests tunnel IDs for tunnel management commands in `-TunnelId`/`-Id` slots
with case-insensitive substring matching. Predictor refresh is lazy (background
`devtunnel list --json`, 120-second TTL, five-second timeout) and fail-closed;
import never starts CLI discovery or idle subscriptions. See the
[Command Predictor reference](Shmuelie.DevTunnel-predictors.md) for full slot,
caching, and lifecycle details.
